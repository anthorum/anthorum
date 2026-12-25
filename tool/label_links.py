"""Label ambiguous names for `anthorum eval-links`, a few minutes at a time.

    python3 tool/label_links.py page <ask.jsonl> <page.html>
    python3 tool/label_links.py merge <ask.jsonl> <answers.json> <labelled.jsonl>

`page` writes one local web page from the rows of `eval-links --ask`: the names
whose answer can show whether learning helps, each with its text and with what
the pages are. Lines with the same name and the same
choices are one question; a line that means someone else can be answered by
itself. The questions are shuffled once with a fixed seed, so the answered part
is a fair sample however early you stop. The page keeps its answers in the
browser and saves them as a file; nothing leaves the computer. A page written
to the same path takes over the answers given on the one before.

`merge` writes the answers into a copy of the rows. The rows hold private
text: keep all of these files out of the repository.
"""

import argparse
import hashlib
import json
from pathlib import Path
import random
import sys

BATCH = 20
SHOWN = 8  # choices with a button; the others are found by typing
NONE = "none"


def read_rows(path):
    return [json.loads(line) for line in Path(path).read_text(encoding="utf-8").splitlines()
            if line.strip()]


def row_key(row):
    """What eval-links tells rows apart by."""
    return f"{row['note']}\n{row['surface']}"


def questions(rows):
    groups = {}
    for row in rows:
        if row.get("entity") is None:
            key = (row["surface"].casefold(), row["type"], tuple(sorted(row["candidates"])))
            groups.setdefault(key, []).append(row)
    ordered = [groups[key] for key in sorted(groups)]
    random.Random(42).shuffle(ordered)
    return ordered


def page(rows):
    data = [{"surface": group[0]["surface"], "choices": group[0]["choices"],
             "lines": [{"key": row_key(row), "note": Path(row["note"]).stem, "text": row["context"],
                        "before": row["before"], "after": row["after"]} for row in group]}
            for group in questions(rows)]
    text = json.dumps(data, ensure_ascii=False).replace("<", "\\u003c")
    store = hashlib.sha256(text.encode()).hexdigest()[:12]
    return (PAGE.replace("@BATCH@", str(BATCH)).replace("@SHOWN@", str(SHOWN)).replace("@STORE@", store)
            .replace("@DATA@", text)), data


def merge(rows, answers):
    """Rows with their answers, and how many are labelled."""
    count = 0
    for row in rows:
        answer = answers.get(row_key(row))
        if answer is None:
            continue
        if answer != NONE and answer not in row["candidates"]:
            raise ValueError(f"not one of the choices: {answer}")
        row["entity"] = answer
        count += 1
    return rows, count


PAGE = """<!doctype html>
<html lang="en"><meta charset="utf-8"><title>Which page is meant?</title>
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
:root { color-scheme: light dark; font: 17px/1.5 system-ui, sans-serif; }
body { max-width: 40rem; margin: 0 auto; padding: 1.5rem 1rem 4rem; }
h1 { font-size: 1.5rem; margin: 1rem 0; }
mark { padding: 0 .2rem; border-radius: .2rem; }
.text { white-space: pre-line; }
.dim { opacity: .65; font-size: .9rem; }
button { font: inherit; padding: .6rem 1rem; border-radius: .6rem; border: 1px solid #8886;
  background: #8881; color: inherit; cursor: pointer; }
.choices button { display: block; width: 100%; text-align: left; margin: .4rem 0; }
.line { border-left: 3px solid #8886; padding: .1rem .7rem; margin: .7rem 0; }
.line select, input { font: inherit; max-width: 100%; }
input { box-sizing: border-box; width: 100%; padding: .6rem 1rem; }
nav { display: flex; gap: .5rem; flex-wrap: wrap; margin-top: 1.5rem; }
kbd { opacity: .6; margin-right: .6rem; }
</style>
<div id="app"></div>
<script>
const Q = @DATA@, BATCH = @BATCH@, SHOWN = @SHOWN@, STORE = "links-@STORE@";
let state = JSON.parse(localStorage.getItem(STORE) || "null") || {at: 0, answers: carried()};
state.own ??= {};
// Answers given on an earlier page at this address, where the same page is still a choice.
function carried() {
  const old = {}, answers = {};
  for (const key of Object.keys(localStorage))
    if (key.startsWith("links-")) Object.assign(old, JSON.parse(localStorage.getItem(key)).answers);
  for (const q of Q) for (const line of q.lines)
    if (old[line.key] === "none" || q.choices.some((c) => c.id === old[line.key])) answers[line.key] = old[line.key];
  return answers;
}
const app = document.getElementById("app");
const el = (tag, text, props) => Object.assign(document.createElement(tag), {textContent: text ?? ""}, props);
const keep = () => localStorage.setItem(STORE, JSON.stringify(state));
const go = (at) => { state.at = at; keep(); show(); };
function answer(id) {
  for (const line of Q[state.at].lines)
    if (!line.own) state.answers[line.key] = id;
  next();
}
function next() {
  const at = state.at + 1;
  state.at = at; keep();
  if (at === Q.length || at % BATCH === 0) pause(); else show();
}
function save() {
  const link = el("a", "", {download: "link-answers.json",
    href: URL.createObjectURL(new Blob([JSON.stringify(state.answers, null, 1)], {type: "application/json"}))});
  link.click();
}
function pause() {
  const done = Object.keys(state.answers).length;
  const all = Q.reduce((n, q) => n + q.lines.length, 0);
  app.replaceChildren(
    el("h1", state.at >= Q.length ? "All done" : "Batch " + Math.ceil(state.at / BATCH) + " done"),
    el("p", done + " of " + all + " lines answered. Save now; you can stop here or go on."));
  const nav = el("nav");
  nav.append(el("button", "Save answers", {onclick: save}));
  if (state.at < Q.length) nav.append(el("button", "Next batch", {onclick: show}));
  nav.append(el("button", "Back", {onclick: () => go(state.at - 1)}));
  app.append(nav);
}
function marked(text, surface) {
  const box = el("div"), at = text.toLowerCase().indexOf(surface.toLowerCase());
  if (at < 0) box.textContent = text;
  else box.append(text.slice(0, at), el("mark", text.slice(at, at + surface.length)), text.slice(at + surface.length));
  return box;
}
function show() {
  if (state.at >= Q.length) return pause();
  const q = Q[state.at];
  const twice = (c) => q.choices.some((other) => other !== c && other.title === c.title);
  const label = (c) => c.title + " (" + c.kind + (twice(c) ? ", " + c.path : "") + ")";
  app.replaceChildren(
    el("div", "Question " + (state.at + 1) + " of " + Q.length + ", batch " + (Math.floor(state.at / BATCH) + 1)
      + " of " + Math.ceil(Q.length / BATCH), {className: "dim"}),
    el("h1", "Which page should \u201c" + q.surface + "\u201d link to?"));
  if (q.lines.length > 1)
    app.append(el("p", "It is in " + q.lines.length + " places. Your answer counts for all of them; "
      + "if one place means something else, choose that under the place."));
  for (const line of q.lines) {
    const was = state.answers[line.key];
    line.own = Boolean(state.own[line.key]);  // answered by itself on an earlier visit
    const box = el("div", "", {className: "line"});
    box.append(el("div", "In \u201c" + line.note + "\u201d", {className: "dim"}));
    if (line.before) box.append(el("div", line.before, {className: "dim text"}));
    box.append(marked(line.text, q.surface));
    if (line.after) box.append(el("div", line.after, {className: "dim text"}));
    if (q.lines.length > 1) {
      const pick = el("select");
      pick.append(el("option", "same as the others", {value: ""}));
      for (const c of q.choices) pick.append(el("option", label(c), {value: c.id}));
      pick.append(el("option", "none of these", {value: "none"}), el("option", "not sure", {value: "?"}));
      if (line.own) pick.value = was ?? "?";
      pick.onchange = () => {
        line.own = pick.value !== "";
        if (line.own) state.own[line.key] = true; else delete state.own[line.key];
        if (pick.value && pick.value !== "?") state.answers[line.key] = pick.value;
        else delete state.answers[line.key];
        keep();
      };
      box.append(pick);
    }
    app.append(box);
  }
  const list = el("div", "", {className: "choices"});
  const add = (key, text, act, about) => {
    const button = el("button", "", {onclick: act});
    button.append(el("kbd", key), text);
    if (about) button.append(el("div", about, {className: "dim"}));
    const given = new Set(q.lines.map((line) => state.answers[line.key]));
    if (given.size === 1 && given.has(act.id)) button.append(el("div", "Your answer", {className: "dim"}));
    list.append(button);
  };
  const choose = (id) => Object.assign(() => answer(id), {id});
  q.choices.slice(0, SHOWN).forEach((c, i) => add(String(i + 1), label(c), choose(c.id),
    c.about === "" ? "No text on this page yet" : c.about));
  add("0", "None of these pages", choose("none"));
  app.append(list);
  if (q.choices.length > SHOWN) {
    const rest = q.choices.slice(SHOWN), found = el("div", "", {className: "choices"});
    const find = el("input", "", {placeholder: "Find one of " + rest.length + " more pages"});
    find.oninput = () => {
      const words = find.value.toLowerCase().trim();
      found.replaceChildren(...(words ? rest.filter((c) => label(c).toLowerCase().includes(words)).slice(0, SHOWN) : [])
        .map((c) => el("button", label(c), {onclick: () => answer(c.id)})));
    };
    app.append(find, found);
  }
  const nav = el("nav");
  if (state.at) nav.append(el("button", "Back", {onclick: () => go(state.at - 1)}));
  nav.append(el("button", "I can\u2019t tell, skip", {onclick: () => {
    for (const line of q.lines) if (!line.own) delete state.answers[line.key];
    next();
  }}), el("button", "Save answers", {onclick: save}));
  app.append(nav);
}
document.addEventListener("keydown", (e) => {
  if (/SELECT|INPUT/.test(e.target.tagName) || e.metaKey || e.ctrlKey || e.altKey) return;
  const buttons = (document.querySelector(".choices")?.children ?? []);
  if (e.key === "0" && buttons.length) buttons[buttons.length - 1].click();
  else if (/^[1-9]$/.test(e.key) && +e.key < buttons.length) buttons[+e.key - 1].click();
});
if (state.at && state.at < Q.length && state.at % BATCH === 0) pause(); else show();
</script></html>
"""


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    commands = parser.add_subparsers(dest="command", required=True)
    make = commands.add_parser("page")
    make.add_argument("gold")
    make.add_argument("out")
    join = commands.add_parser("merge")
    join.add_argument("gold")
    join.add_argument("answers")
    join.add_argument("out")
    args = parser.parse_args(argv)
    rows = read_rows(args.gold)
    if args.command == "page":
        text, data = page(rows)
        Path(args.out).write_text(text, encoding="utf-8")
        lines = sum(len(q["lines"]) for q in data)
        print(f"{lines} lines in {len(data)} questions, {-(-len(data) // BATCH)} batches: {args.out}")
        return 0
    rows, count = merge(rows, json.loads(Path(args.answers).read_text(encoding="utf-8")))
    Path(args.out).write_text("".join(json.dumps(row, ensure_ascii=False) + "\n" for row in rows),
                              encoding="utf-8")
    print(f"{count} of {len(rows)} rows labelled: {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
