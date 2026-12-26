#!/usr/bin/env python3
"""A short start for a session: what we work on now and what was decided.

    python3 tool/brief.py                 # the goals in progress, what can start
    python3 tool/brief.py FAST.12         # one task and the decisions about it
    python3 tool/brief.py "board filter"  # the decisions about these words

At most 2,000 characters. The decisions come from `tool/explore.sh --recall`;
without them (no Dart, no exported copy) the brief says so in one line.
"""
import re
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import answers  # noqa: E402
import main_folder  # noqa: E402
import roadmap  # noqa: E402

LIMIT = 2000
WEAK = set("a an and are as at by every for from has have in into is it its new no not of on one or that "
           "the this to when where which with all after before must show start".split())
ROOT = Path(__file__).resolve().parent.parent


def goals(board):
    """The goals in progress, one line each."""
    return [f"{t}  {roadmap.field(b, 'text')}" for t, b in roadmap.board_tasks(board).items()
            if re.fullmatch(r"g\d+", t) and roadmap.status_of(b) == "doing"]


def plain(text):
    """The words that say something, a plural `s` dropped."""
    return {w.rstrip("s") for w in re.findall(r"[^\W_]{3,}", text.lower())} - WEAK


def decisions(recalled, words=""):
    """The accepted decisions in a `recall` answer: statement, label and why.

    `recall` is content with one shared word. A brief wants two, when there are two.
    """
    asked = plain(words)
    out = []
    for line in recalled.splitlines():
        if re.match(r"(Decision records in|Notes:|Repo map:|No repo map|Not yet decided|\d+ earlier)", line):
            break
        if m := re.match(r"- \[(\w+)\] (.*?) · fact-\S+$", line):
            note = {"changed": " (cited file changed since)", "missing": " (its source is gone, check it)"}
            out.append(f"- {m[2]}{note.get(m[1], '')}")
        elif out and line.startswith("  why: "):
            out[-1] += f" Why: {line[7:]}"
    return [line for line in out if len(asked & plain(line)) >= min(2, len(asked))]


def recall(words):
    """The `recall` answer for [words], or None when it can't be had."""
    try:
        run = subprocess.run([ROOT / "tool/explore.sh", "--recall", words], capture_output=True,
                             text=True, timeout=120)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return run.stdout if run.returncode == 0 else None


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


def brief(words, board, tracker, ask=recall):
    known = {t.lower() for t in roadmap.board_tasks(board) if t}
    if not words:
        old = main_folder.problem()
        return fit([*([old, ""] if old else []), "Goals in progress:", *goals(board), "", "Can start now:", roadmap.next_tasks(board, limit=5),
                    "", "One task with its decisions: python3 tool/brief.py ID"])
    parts, asked = [], words
    if words.lower() in known or roadmap.sections(tracker, words):
        task = roadmap.show(board, tracker, words)
        # The section's intro can be long; leave room for the decisions.
        parts += [fit([task], 1100), ""]
        words = roadmap.field(roadmap.board_tasks(board).get(words, ""), "text") or task.split("\n")[0]
    answer = ask(words)
    if answer is None:
        parts.append("Decisions can't be read here (tool/explore.sh --recall says why).")
    elif found := decisions(answer, words):
        parts += ["Decided by the owner:", *found]
    if notes := answers.near(asked):
        parts += ["", "Answered before:", *map(answers.show, notes)]
    return fit(parts).strip()


if __name__ == "__main__":
    main_folder.hooks()
    text = brief(" ".join(sys.argv[1:]), roadmap.COPY.read_text(encoding="utf-8"),
                 roadmap.TRACKER.read_text(encoding="utf-8"))
    if text:
        print(text)
