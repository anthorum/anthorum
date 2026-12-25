"""Label ambiguous names for `anthorum eval-links`, a few minutes at a time.

    python3 tool/label_links.py page <gold.jsonl> <page.html> --vault <vault>
    python3 tool/label_links.py merge <gold.jsonl> <answers.json> <labelled.jsonl>

`page` writes one local web page from the rows of
`eval-links --sample N --ambiguous`. Lines with the same name and the same
choices are one question; a line that means someone else can be answered by
itself. The questions are shuffled once with a fixed seed, so the answered part
is a fair sample however early you stop. Lines without text can't be judged and
are left out. The page keeps its answers in the
browser and saves them as a file; nothing leaves the computer.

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
        if row.get("entity") is None and row.get("context"):
            key = (row["surface"].casefold(), row["type"], tuple(sorted(row["candidates"])))
            groups.setdefault(key, []).append(row)
    ordered = [groups[key] for key in sorted(groups)]
    random.Random(42).shuffle(ordered)
    return ordered


def titles(vault):
    if vault is None:
        return {}
    import enrich_worker  # only a page with titles needs the vault's index
    return {note["id"]: note["title"] for note in enrich_worker.read_index(Path(vault)).get("notes", [])}


def page(rows, names):
    data = [{"surface": group[0]["surface"], "type": group[0]["type"],
             "choices": [{"id": id, "title": names.get(id, id)} for id in group[0]["candidates"]],
             "lines": [{"key": row_key(row), "note": Path(row["note"]).stem,
                        "text": row["context"]} for row in group]}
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
<html lang="en"><meta charset="utf-8"><title>Who is meant?</title>
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
:root { color-scheme: light dark; font: 17px/1.5 system-ui, sans-serif; }
body { max-width: 40rem; margin: 0 auto; padding: 1.5rem 1rem 4rem; }
h1 { font-size: 1.6rem; margin: 1rem 0 0; }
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
let state = JSON.parse(localStorage.getItem(STORE) || '{"at":0,"answers":{}}');
state.own ??= {};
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
function show() {
  if (state.at >= Q.length) return pause();
  const q = Q[state.at];
  app.replaceChildren(
    el("div", "Question " + (state.at + 1) + " of " + Q.length + ", batch " + (Math.floor(state.at / BATCH) + 1)
      + " of " + Math.ceil(Q.length / BATCH), {className: "dim"}),
    el("h1", q.surface), el("div", q.type, {className: "dim"}));
  for (const line of q.lines) {
    const was = state.answers[line.key];
    line.own = Boolean(state.own[line.key]);  // answered by itself on an earlier visit
    const box = el("div", "", {className: "line"});
    box.append(el("div", line.note, {className: "dim"}), el("div", line.text));
    if (q.lines.length > 1) {
      const pick = el("select");
      pick.append(el("option", "same as the others", {value: ""}));
      for (const c of q.choices) pick.append(el("option", c.title, {value: c.id}));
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
  const add = (key, text, act) => {
    const button = el("button", "", {onclick: act});
    button.append(el("kbd", key), text);
    list.append(button);
  };
  const label = (c) => c.title + (c.title === c.id ? "" : " (" + c.id + ")");
  q.choices.slice(0, SHOWN).forEach((c, i) => add(String(i + 1), label(c), () => answer(c.id)));
  add("0", "None of these", () => answer("none"));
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
  nav.append(el("button", "Not sure, skip", {onclick: () => {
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
    make.add_argument("--vault", help="shows page titles instead of ids")
    join = commands.add_parser("merge")
    join.add_argument("gold")
    join.add_argument("answers")
    join.add_argument("out")
    args = parser.parse_args(argv)
    rows = read_rows(args.gold)
    if args.command == "page":
        text, data = page(rows, titles(args.vault))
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
