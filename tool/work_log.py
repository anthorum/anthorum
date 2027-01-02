#!/usr/bin/env python3
"""One development note a day in the owner's vault: what was merged, found and learned.

    python3 tool/work_log.py 2026-12-30        # print a day's note from this checkout, write nothing

The roadmap job on the Mac (tool/roadmap_sync.py) calls `one_pass` each time. It writes each finished
day once, and catches up on days when the Mac was off. Everything comes from the commit messages on
main (docs/dev/lessons.md), so no session has to remember it and no AI is asked.
"""
import datetime
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

import lessons
import roadmap
import vault_files

REPO = "https://github.com/anthorum/anthorum"
MOST_DAYS = 14  # further back nobody reads it
MOST = 300  # seconds for one command
BOARD_SYNC = "Roadmap: changes from the vault board"
PROJECT_TITLES = ("anthorum", "tylog")


def run(*words, cwd=None):
    done = subprocess.run(words, cwd=cwd, capture_output=True, encoding="utf-8", errors="replace", timeout=MOST)
    if done.returncode:
        raise RuntimeError(f"{' '.join(words[:3])}: {(done.stderr or done.stdout).strip()[-300:]}")
    return done.stdout


def merged(repo, first, last, ref="main"):
    """Day -> its merged work, oldest first: (title, pull request or None, the commit messages).
    Days are local, from `first` to `last`; the job's own board changes are left out."""
    days = {}
    log = run("git", "log", "-z", "--first-parent", "--reverse", "--date=format-local:%Y-%m-%d",
              f"--since={first - datetime.timedelta(days=2)}", "--format=%cd%x1f%P%x1f%H%x1f%B", ref, cwd=repo)
    for record in filter(None, log.split("\0")):
        day, parents, commit, message = record.split("\x1f", 3)
        if not first.isoformat() <= day <= last.isoformat():
            continue
        title, _, rest = message.strip().partition("\n")
        messages = [message]
        if m := re.match(r"Merge pull request #(\d+) ", title):
            number, title = m[1], rest.strip().split("\n")[0] or title
            messages = run("git", "log", "-z", "--no-merges", "--format=%B", f"{parents.split()[0]}..{commit}",
                           cwd=repo).split("\0")
        elif m := re.search(r" \(#(\d+)\)$", title):
            number, title = m[1], title[:m.start()]
        else:
            number = None
        if not title.startswith(BOARD_SYNC):
            days.setdefault(day, []).append((title, number, messages))
    return days


def note(day, work, titles):
    """The arguments of `save_conversation` for a day. `titles` are the plan's: id -> words."""
    lines = [f"Merged ({len(work)}):", *(f"- {title}{f' (PR {number})' if number else ''}" for title, number, _ in work)]
    messages = [message for _, _, some in work for message in some]
    found = dict.fromkeys(tid for words in lessons.answers(messages, "Found") for tid in roadmap.ID_IN_TEXT.findall(words))
    learned = dict.fromkeys(words for words in lessons.answers(messages, "Learned") if not lessons.NOTHING.fullmatch(words))
    if found:
        lines += ["", "Found, now in the plan:", *(f"- {tid} {titles.get(tid, '')}".rstrip() for tid in found)]
    if learned:
        lines += ["", "Learned:", *(f"- {words}" for words in learned)]
    out = {"title": f"Development on {day}", "agent": "roadmap job", "mode": "summary", "date": day,
           "summary": "\n".join(lines), "tags": ["work-log"]}
    if links := [f"{REPO}/pull/{number}" for _, number, _ in work if number]:
        out["prs"] = links
    return out


def project(vault):
    """The id of the project note of the app, or None."""
    found = {}
    for path in sorted((vault / "projects").glob("*.typ")):
        text = vault_files.read_text(path) or ""
        title, tid = (re.search(rf'^  {name}: "([^"]+)"', text, re.M) for name in ("title", "id"))
        if title and tid:
            found.setdefault(title[1].lower(), tid[1])
    return next((found[title] for title in PROJECT_TITLES if title in found), None)


def due(state, today):
    """The first and last finished day that has no note yet, or None. The first time: yesterday."""
    last = today - datetime.timedelta(days=1)
    try:
        first = datetime.date.fromisoformat(state["done"]) + datetime.timedelta(days=1)
    except (KeyError, TypeError, ValueError):
        first = last
    first = max(first, today - datetime.timedelta(days=MOST_DAYS))
    return (first, last) if first <= last else None


def history(job):
    """The job's own copy of main's commit messages, without the files."""
    repo = job / "history.git"
    if not repo.exists():
        part = job / "history.part"
        shutil.rmtree(part, ignore_errors=True)
        run("git", "clone", "-q", "--bare", "--filter=tree:0", "--single-branch", "--branch", "main", f"{REPO}.git", str(part))
        part.rename(repo)
    run("git", "fetch", "-q", "--filter=tree:0", "origin", "+main:main", cwd=repo)
    return repo


def parts_read(job, day):
    """What the daily reading of the parts said that day (tool/parts_check.py), or ""."""
    try:
        return json.loads((job / "parts.json").read_text(encoding="utf-8"))["days"].get(day, "")
    except (OSError, ValueError, KeyError, AttributeError):
        return ""


def tool():
    for path in (os.environ.get("ANTHORUM_BIN"), shutil.which("anthorum"), Path.home() / ".local/bin/anthorum"):
        if path and os.access(path, os.X_OK):
            return str(path)
    raise RuntimeError("the anthorum command is not installed")


def one_pass(vault, job, board, today=None):
    """Writes the notes that are due. Returns what it did, "" when nothing was due."""
    file = job / "work-log.json"
    try:
        state = json.loads(file.read_text(encoding="utf-8")) if file.exists() else {}
    except ValueError:
        state = {}
    span = due(state, today or datetime.date.today())
    if not span:
        return ""
    command, days = tool(), merged(history(job), *span)
    titles = {tid: roadmap.field(block, "text") for tid, block in roadmap.board_tasks(board).items()}
    home, written, day = project(vault), [], span[0]
    while day <= span[1]:
        name = day.isoformat()
        if work := days.get(name):
            said = {**note(name, work, titles), **({"project": home} if home else {})}
            if parts := parts_read(job, name):
                said["summary"] += f"\n\nHow the parts work together: {parts}."
            try:
                run(command, "call", str(vault), "save_conversation", json.dumps(said, ensure_ascii=False))
            except subprocess.TimeoutExpired:
                # It may have been written: a missing note is better than one more each pass.
                vault_files.write_json(file, {"done": name})
                raise RuntimeError(f"no answer while the note of {name} was written; look whether it is there") from None
            written.append(name)
        vault_files.write_json(file, {"done": name})
        day += datetime.timedelta(days=1)
    return f"development note written: {', '.join(written)}" if written else ""


def main(argv):
    if len(argv) != 1 or not re.fullmatch(r"\d{4}-\d\d-\d\d", argv[0]):
        sys.exit(__doc__)
    day = datetime.date.fromisoformat(argv[0])
    work = merged(roadmap.ROOT, day, day, "origin/main").get(argv[0], [])
    blocks = roadmap.board_tasks(roadmap.COPY.read_text(encoding="utf-8"))
    print(note(argv[0], work, {tid: roadmap.field(block, "text") for tid, block in blocks.items()})["summary"])


if __name__ == "__main__":
    main(sys.argv[1:])
