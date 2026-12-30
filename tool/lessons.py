#!/usr/bin/env python3
"""What each change found and learned, kept in the commit messages.

    python3 tool/lessons.py                       # the newest lessons
    python3 tool/lessons.py "sync conflict"       # the lessons about these words
    python3 tool/lessons.py found "A fault or an idea, in one line"
                                                  # puts it into Later with a new id, prints the line for the commit
    python3 tool/lessons.py --check origin/main   # CI stops without, the pre-push hook reminds

A change to code says two things in one of its commit messages, each at the start of a line:

    Found: ID.64, ID.65        what somebody else should do later: ids of the plan
    Learned: <one sentence>    what the next session would otherwise find out again

`nothing` is an answer to both. In a commit message, not only in the pull request's description:
git keeps it, so `tool/brief.py` can show it to the next session without asking GitHub.
The repository is public: nothing private in either line.
"""
import datetime
import re
import subprocess
import sys
from pathlib import Path

import roadmap
import vault_files

ROOT = Path(__file__).resolve().parent.parent
CODE = re.compile(r"\.(dart|py|sh|ps1|kt|java|swift|rs|c|cc|cpp|h|m|mm|js|mjs|ts|ya?ml)$|^Makefile$")
NOTHING = re.compile(r"(nothing|none|no)\b[ .]*(\(.*\))?[ .]*", re.I)
FIELD = re.compile(r"^(Found|Learned):[ \t]*(.*(?:\n[ \t]+\S.*)*)", re.M)
IDEAS = "## Ideas (ID)"


def said(message):
    """The lines of a commit message: (`Found` or `Learned`, the words). A placeholder says nothing."""
    out = []
    for name, words in FIELD.findall(message.replace("\r\n", "\n")):
        words = " ".join(words.split())
        if words and not re.fullmatch(r"<[^>]*>", words):
            out.append((name, words))
    return out


def answers(messages, name):
    return [words for message in messages for which, words in said(message) if which == name]


def problems(changed, messages, known):
    """What is missing, as messages. `known` are the ids in the plan."""
    if not any(CODE.search(path) for path in changed):
        return []
    out = []
    found = answers(messages, "Found")
    if not found:
        out.append("No commit message says what else this work found.\n"
                   "  A fault or an idea for later: python3 tool/lessons.py found \"one line\", then `Found: ID.n`\n"
                   "  in a commit message. There was none: `Found: nothing`.")
    for words in found:
        if NOTHING.fullmatch(words):
            continue
        ids = roadmap.ID_IN_TEXT.findall(words)
        if not ids:
            out.append(f"`Found: {words[:80]}` names no task.\n"
                       "  Put it into the plan first: python3 tool/lessons.py found \"one line\"")
        elif gone := [tid for tid in ids if tid not in known]:
            out.append(f"`Found:` names {', '.join(gone)}, which is not in {roadmap.TRACKER.relative_to(roadmap.ROOT)}.")
    if not answers(messages, "Learned"):
        out.append("No commit message says what this work learned.\n"
                   "  `Learned: <one sentence that saves the next session time>`, or `Learned: nothing`.")
    return out


def git(*args, cwd=ROOT):
    return subprocess.run(["git", *args], cwd=cwd, check=True, capture_output=True, encoding="utf-8",
                          errors="replace").stdout


def check(base):
    changed = git("diff", "--name-only", "--no-renames", "-z", f"{base}...HEAD").split("\0")
    messages = git("log", "-z", "--format=%B", f"{base}..HEAD").split("\0")
    known = {item[0] for item in roadmap.tracker_items(roadmap.TRACKER.read_text(encoding="utf-8")).values()}
    return problems([path for path in changed if path], messages, known)


def history(cwd=ROOT):
    """(date, commit, lesson) of what main learned, newest first. Empty when git can't say."""
    try:
        log = git("log", "-z", "--extended-regexp", "--grep=^Learned:", "--format=%cs%x1f%h%x1f%B", "HEAD", cwd=cwd)
    except (OSError, subprocess.CalledProcessError):
        return []
    out = []
    for record in filter(None, log.split("\0")):
        date, commit, message = record.split("\x1f", 2)
        out += [(date, commit, words) for words in answers([message], "Learned") if not NOTHING.fullmatch(words)]
    return out


def show(lesson):
    date, commit, words = lesson
    return f"- {words} ({date}, {commit})"


def add_found(tracker, words, today):
    """The tracker with a new idea, and its id."""
    words = " ".join(words.split())
    ids = [int(m[1]) for m in re.finditer(r"\bID\.(\d+)", tracker)]
    tid = f"ID.{max(ids, default=0) + 1}"
    lines = tracker.split("\n")
    start = next(n for n, line in enumerate(lines) if line.startswith(IDEAS))
    end = next((n for n in range(start + 1, len(lines)) if lines[n].startswith("## ")), len(lines))
    while not lines[end - 1].strip():
        end -= 1
    lines.insert(end, f"- [ ] `idea` {tid} {words} (found {today})")
    return "\n".join(lines), tid


def main(argv):
    if len(argv) == 2 and argv[0] == "--check":
        if bad := check(argv[1]):
            sys.exit("\n".join(bad) + "\n  Write it in your next commit, or git commit --amend. A guide: docs/dev/lessons.md")
        return print("Found and learned: in order.")
    if len(argv) == 2 and argv[0] == "found" and argv[1].strip():
        tracker, tid = add_found(roadmap.TRACKER.read_text(encoding="utf-8"), argv[1], datetime.date.today())
        vault_files.write_text(roadmap.TRACKER, tracker)
        roadmap.main(["sync"])
        return print(f"Found: {tid}")
    if argv and (argv[0].startswith("-") or argv[0] == "found"):
        sys.exit(__doc__)
    lessons = history()
    if argv:
        import brief  # only here: brief.py shows lessons too
        hits = brief.about([(show(lesson), "") for lesson in lessons], " ".join(argv))
    else:
        hits = [show(lesson) for lesson in lessons]
    print("\n".join(hits[:20]) or "No lesson about this.")


if __name__ == "__main__":
    main(sys.argv[1:])
