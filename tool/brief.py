#!/usr/bin/env python3
"""A short start for a session: what we work on now and what was decided.

    python3 tool/brief.py                 # the plan (Now, Next) and all decisions
    python3 tool/brief.py FAST.12         # one task and the decisions about it
    python3 tool/brief.py "board filter"  # the decisions about these words

    python3 tool/brief.py --remember "what" --why "why" --cite PATH --source "owner, 1 Dec 2026" --said "their words"
                                          # proposes a decision; the owner decides

At most 2,000 characters, and 4,000 more for the list of all decisions. The decisions are the
owner's, read from the vault on the Mac and from the exported copy in a cloud session (`answers.memory`).
They are private: never copy them into this repository, and nothing is read in CI.
"""
import argparse
import datetime
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import textwrap
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import answers  # noqa: E402
import lessons  # noqa: E402
import main_folder  # noqa: E402
import roadmap  # noqa: E402
import vault_files  # noqa: E402

LIMIT = 2000
LIST = 4000  # characters for all decisions; the oldest give way
WEAK = set("a an and are as at by every for from has have in into is it its new no not of on one or that "
           "the this to when where which with all after before must show start".split())
ROOT = Path(__file__).resolve().parent.parent
REPO = "berlogabob/TypstSeq"  # the id the decisions keep since before the move of 24 Dec 2026
FACTS = "notes/records/fact"
DECIDED = "Decided by the owner (private, not for the repository):"
LEARNED = "Learned by earlier work (from commit messages, check before you rely on it):"
NIGHT = "Nightly integration run did not pass"  # the title in nightly.yml
PARTS = "Parts that do not fit together"  # the start of the titles of parts_check.py
WAITING = 20  # proposals that may wait at once, as in fact_store.dart


def plain(text):
    """The words that say something, a plural `s` dropped."""
    return {w.rstrip("s") for w in re.findall(r"[^\W_]{3,}", text.lower())} - WEAK


def listed(value):
    return [value] if isinstance(value, str) else list(value or [])


def content_hash(fact):
    """What the owner decided about, as `contentHash` in agent_facts.dart: an edit after it takes the yes away."""
    cites = [c for c in listed(fact.get("cites")) if c.strip()]
    shas = dict(zip(cites, listed(fact.get("cite_shas"))))
    dates = [fact.get("valid_from") or "", fact.get("valid_until") or ""]
    parts = [fact.get("statement", "").strip(), fact.get("reason", "").strip(), cites,
             [shas.get(c, "") for c in cites], *([dates] if any(dates) else [])]
    return hashlib.sha256(json.dumps(parts, ensure_ascii=False, separators=(",", ":")).encode()).hexdigest()


def rows(folder):
    """The last decision of each record: id -> (decision, hash)."""
    last = {}
    path = folder / "_system/decisions/facts.jsonl"
    for line in path.read_text(encoding="utf-8").splitlines() if path.is_file() else []:
        try:
            row = json.loads(line)
            last[row["fact"]] = row["decision"], row["hash"]
        except (ValueError, KeyError, TypeError):
            continue
    return last


def state(fact, root=ROOT):
    """How the cited files of this repository stand: "", or what to say after the decision."""
    said = ""
    shas = listed(fact.get("cite_shas"))
    for n, cite in enumerate(listed(fact.get("cites"))):
        if not (m := re.match(rf"{REPO}(?:@\w+)?:([^#]+)", cite, re.I)):
            continue
        now = answers.digest(root / m[1])
        if now == "gone":
            return " (its source is gone, check it)"
        if n < len(shas) and shas[n] and shas[n] != now:
            said = " (cited file changed since)"
    return said


def held(folder):
    """The decisions whose passage in a note the owner changed or removed since, as the app holds them back.

    The exported copy has none of them: the export leaves them out."""
    if (folder / "_system/decisions/facts-copied.txt").exists():
        return set()
    program = shutil.which("anthorum") or str(Path.home() / ".local/bin/anthorum")
    try:
        out = subprocess.run([program, "facts", str(folder), "--status", "held"],
                             capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return set(re.findall(r"^(\S+) \[", out.stdout, re.M)) if out.returncode == 0 else None


def decisions(root=ROOT):
    """The accepted decisions that hold today for this repository, newest first: (statement and state, reason).

    None when they can't be read here.
    """
    folder = None if os.environ.get("CI") else answers.memory()
    if not folder or not (folder / FACTS).is_dir():
        return None
    today, found = datetime.date.today().isoformat(), []
    for name, (decision, decided) in rows(folder).items():
        path = folder / FACTS / f"{name}.typ"
        if decision != "accepted" or not path.is_file():
            continue
        fact = answers.read(path)
        repos = {c.split(":")[0].split("@")[0].lower() for c in listed(fact.get("cites")) if not c.startswith("note:")}
        if content_hash(fact) == decided and (not repos or REPO.lower() in repos) \
                and (fact.get("valid_from") or today) <= today < (fact.get("valid_until") or "9999"):
            found.append((fact.get("recorded_at", ""), name, fact))
    on_notes = {name for _, name, fact in found if any(c.startswith("note:") for c in listed(fact.get("cites")))}
    back = held(folder) if on_notes else set()
    lines = []
    for at, name, fact in found:
        if name in (back or ()):
            continue
        unsure = " (could not check its note)" if back is None and name in on_notes else ""
        lines.append((at, f"- {fact['statement']}{state(fact, root)}{unsure}", fact.get("reason", "")))
    return [(said, why) for _, said, why in sorted(lines, reverse=True)]


def behind(folder, today=None):
    """A line when no decision about this repository was accepted for a week: a list that looks whole hides that."""
    if not folder:
        return ""
    decided, dates, waiting = rows(folder), [], 0
    for path in (folder / FACTS).glob("*.typ"):
        fact = answers.read(path)
        if not any(c.lower().startswith(REPO.lower()) for c in listed(fact.get("cites"))):
            continue
        waiting += path.stem not in decided
        if decided.get(path.stem, ("",))[0] == "accepted":
            dates.append(fact.get("recorded_at", "")[:10])
    today = today or datetime.date.today()
    if not dates or (today - datetime.date.fromisoformat(max(dates))).days < 7:
        return ""
    return (f"\n\nThe newest decision above is of {max(dates)}, {waiting} proposed ones wait for the owner. "
            "The owner decided something since? python3 tool/brief.py --remember")


def about(found, words):
    """The decisions that share two words with [words], when there are two; the best match first."""
    asked = plain(words)
    lines = [said + (f" Why: {why}" if why else "") for said, why in found]
    hits = [(len(asked & plain(line)), line) for line in lines]
    return [line for score, line in sorted(hits, key=lambda h: -h[0]) if score and score >= min(2, len(asked))]


def every(found, limit=LIST):
    """All decisions as one list; the ones that do not fit are counted."""
    lines, size = [DECIDED], len(DECIDED)
    for said, _ in found:
        size += len(said) + 1
        if size > limit:
            lines.append(f"{len(found) - len(lines) + 1} older ones: python3 tool/brief.py \"words\"")
            break
        lines.append(said)
    return "\n".join(lines)


def remember(what, why, cites, source, agent, root=ROOT, said=""):
    """Writes a proposal into the exported copy. Returns its id; ValueError says what is missing."""
    folder = answers.memory()
    if not folder:
        raise ValueError("no decisions here")
    if (folder / ".anthorum").exists():
        raise ValueError(f"{folder} is a vault: propose with MCP remember or anthorum facts <vault> propose")
    given = [what, why, source, agent, said, *cites]
    if not (what.strip() and source.strip() and cites) or any(re.search(r"[\x00-\x1f\x7f-\x9f]", g) for g in given):
        raise ValueError("a proposal is one line and needs --source and at least one --cite")
    if gone := [c for c in cites if not (root / c.split("#")[0]).is_file()]:
        raise ValueError(f"not in this repository: {', '.join(gone)}")
    known, decided = {p.stem: answers.read(p) for p in (folder / FACTS).glob("*.typ")}, rows(folder)
    if len(known.keys() - decided.keys()) >= WAITING:
        raise ValueError(f"{WAITING} proposals wait for the owner already")
    if same := [n for n, f in known.items() if plain(f.get("statement", "")) == plain(what)]:
        raise ValueError(f"the same decision already exists: {same[0]}")
    now = datetime.datetime.now(datetime.timezone.utc)
    slug = re.sub(r"[^a-z0-9]+", "-", what.lower()).strip("-")
    name = f"fact-{now:%Y%m%d-%H%M%S}-{slug}"[:80].rstrip("-")
    head = main_folder.git(root, "rev-parse", "HEAD")
    what, why = what.strip(), why.strip()
    properties = {"statement": what, **({"reason": why} if why else {}),
                  **({"said": said.strip()} if said.strip() else {}), "cites": [f"{REPO}@{head}:{c}" for c in cites],
                  "cite_shas": [answers.digest(root / c.split("#")[0]) for c in cites], "source": source.strip(),
                  "agent": agent, "recorded_at": f"{now:%Y-%m-%dT%H:%M:%S.%fZ}", "owner": agent}
    title = what if len(what) <= 120 else what[:119] + "…"
    vault_files.write_text(folder / FACTS / f"{name}.typ", answers.note(name, title, "fact", properties))
    return name


def red_night():
    """What a session must know first: a test failed last night, or the daily reading found parts that do not fit together.
    "" when neither did (GitHub had no free Mac) or nobody can say."""
    if os.environ.get("CI"):
        return ""
    # Anybody can open an issue with such a title: only those of our own job and of members count.
    asked = (f'.[] | select((.user.login == "github-actions[bot]" and .title == "{NIGHT}" and (.body | contains("\\"failure\\""))) or '
             f'((.title | startswith("{PARTS}")) and (.author_association | IN("OWNER", "MEMBER")))) | '
             f'"\\(.title == "{NIGHT}") \\(.comments) \\(.html_url)"')
    try:
        run = subprocess.run(["gh", "api", "repos/anthorum/anthorum/issues?state=open&per_page=100", "--jq", asked],
                             capture_output=True, text=True, timeout=5)
    except (OSError, subprocess.TimeoutExpired):
        return ""
    found = [line.split(" ", 1) for line in run.stdout.splitlines()] if run.returncode == 0 else []
    return (night_line("\n".join(rest for night, rest in found if night == "true"))
            + parts_line([rest for night, rest in found if night == "false"]))


def parts_line(found):
    """The same for the issues of the daily reading (tool/parts_check.py), `<comments> <url>` each."""
    free = [line.split(" ", 1)[1] for line in found if line.startswith("0 ")]
    taken = [line.split(" ", 1)[1] for line in found if not line.startswith("0 ")]
    return ((f"The daily reading of how the parts work together found faults and NOBODY HAS THEM. Before other work: write on the "
             f"issue that you take it, check each fault yourself, then repair it: {' '.join(free)}\n\n" if free else "")
            + (f"Parts that do not fit together, a session has it: {' '.join(taken)}\n\n" if taken else ""))


def night_line(found):
    """The first line of the brief for `<comments> <url>` of the failed night's issue: who has it, or that nobody has (WT.10)."""
    if not found:
        return ""
    comments, url = found.split("\n")[0].split(" ", 1)
    if comments != "0":
        return f"The last nightly run failed and a session wrote that it has it ({comments} on the issue): {url}\n\n"
    return ("The last nightly run failed and NOBODY HAS IT. Only it runs every test, so main may be broken. Before other work: "
            f"write on the issue that you take it, then repair it: {url}\n\n")


def fit(parts, limit=LIMIT):
    """Whole lines up to [limit] characters."""
    out, size = [], 0
    for line in "\n".join(parts).split("\n"):
        if size + len(line) + 1 > limit - 2:
            out.append("…")
            break
        out.append(line)
        size += len(line) + 1
    return "\n".join(out)


def newest(found, most=5):
    """The last few lessons, as one part of the start."""
    if not found:
        return []
    lines = [textwrap.shorten(lessons.show(lesson), 240, placeholder="...") for lesson in found[:most]]
    return ["\n".join([f"{LEARNED} More: python3 tool/lessons.py \"words\"", *lines])]


def brief(words, board, tracker, ask=decisions, learned=lessons.history):
    known = {t.lower() for t in roadmap.board_tasks(board) if t}
    found = ask()
    if not words:
        old = main_folder.problem()
        # A full Next (ten tasks) must not push the Later line out of the limit: each task keeps its first words.
        plan = "\n".join(line if len(line) <= 110 else line[:107] + "..." for line in roadmap.plan(board, tracker).split("\n"))
        start = fit([*([old, ""] if old else []), plan,
                     "", "One task with its decisions: python3 tool/brief.py ID"])
        return "\n\n".join([start, *([every(found)] if found else []), *newest(learned())])
    parts, asked = [], words
    if words.lower() in known or roadmap.sections(tracker, words):
        task = roadmap.show(board, tracker, words)
        # The section's intro can be long; leave room for the decisions.
        parts += [fit([task], 1100), ""]
        words = roadmap.field(roadmap.board_tasks(board).get(words, ""), "text") or task.split("\n")[0]
    if found is None:
        parts.append("The owner's decisions can't be read here: no vault and no exported copy (docs/mcp.md).")
    elif hits := about(found, words):
        parts += [DECIDED, *hits]
    if hits := about([(lessons.show(lesson), "") for lesson in learned()], words)[:5]:
        parts += ["", LEARNED, *hits]
    if notes := answers.near(asked):
        parts += ["", "Answered before:", *map(answers.show, notes)]
    return fit(parts).strip()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("words", nargs="*")
    ap.add_argument("--remember", metavar="WHAT")
    ap.add_argument("--why", default="")
    ap.add_argument("--said", default="", metavar="WORDS", help="the owner's own words, shown on the card")
    ap.add_argument("--cite", action="append", default=[], metavar="PATH[#name]")
    ap.add_argument("--source", default="")
    ap.add_argument("--agent", default=os.environ.get("ANTHORUM_AGENT", "claude-code"))
    args = ap.parse_args()
    if args.remember is not None:
        try:
            print(f"{remember(args.remember, args.why, args.cite, args.source, args.agent, said=args.said)} waits for the owner")
        except ValueError as error:
            sys.exit(f"brief: {error}")
        return
    main_folder.hooks()
    text = brief(" ".join(args.words), roadmap.COPY.read_text(encoding="utf-8"),
                 roadmap.TRACKER.read_text(encoding="utf-8"))
    if not args.words:
        text = red_night() + text + ("" if os.environ.get("CI") else behind(answers.memory()))
    if text:
        print(text)


if __name__ == "__main__":
    main()
