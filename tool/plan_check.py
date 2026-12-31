#!/usr/bin/env python3
# Feature: ci
"""The plan checks itself: which open tasks are in the app already?

    python3 tool/plan_check.py              # on the Mac, before each release: read what is due, write the result
    python3 tool/plan_check.py due          # only say what is due, and why; asks no AI
    python3 tool/plan_check.py FAST.73 ...  # read these tasks, due or not

Claude and Codex on the Mac read every open task beside the code, side by side
(tool/worker.py), each with the merged work that may belong to it. Then a task's
line in docs/plans/activity-plan.md says what is left, or is ticked. A tick
needs two readers: the second is the other program and tries to disprove it.
Nothing is committed: read `git diff`, commit it and open the pull request.

A task is due when nobody read it yet, its line changed, or since then merged
work named it or touched its files: those it lists and those the last reader
named. New work that fits no task this way is shown to one reader together with
the titles of all tasks. What was read, and at which commit, is kept in
docs/roadmap/plan-check.json. `release_check.py --fix` runs this, and
`release_check.py --release` stops a release without a round since the last one.

A reader never lowers what a line says: where it disagrees, that is printed.
"""
import argparse
import datetime
import hashlib
import json
import math
import re
import subprocess
import sys
import time
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import public_files  # noqa: E402
import roadmap  # noqa: E402
import worker  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]
STATE = "docs/roadmap/plan-check.json"
BATCH = 20  # tasks for one reader
JOBS = 6  # readers at once: the Mac has 24 GB
NO_NEWS = ("never read", "its line changed", "asked for")  # reasons to read without new work
RANK = {"open": 0, "partly": 1, "check": 2, "done": 3}
# Files that nearly every change touches say nothing about one task.
SHARED = {"CHANGELOG.md", "pubspec.yaml", "pubspec.lock", "design/features.json", "docs/plans/activity-plan.md",
          "docs/roadmap/anthorum-roadmap-board.typ", STATE}

READ = """Which of these planned tasks are already built? The plan is often behind: work was merged and nobody said so.
For each task look at the code itself, and at its merged work: `git show --stat HASH`, `git log --oneline -i --grep=WORD`,
`git log --oneline -S'some code'`. A commit title proves nothing alone: open the file. Search under other names too before
you say "open". Everything the plan says is below: do not run tool/brief.py or tool/roadmap.py, they need to write files. When one
command is refused, go on with another way to read. Every task gets an answer. The repository is public: write no names of people.

Answer with one JSON object per line and nothing else, one line for every task:
{"id": "AB.1", "state": "partly", "left": "the button on phones", "pr": 123, "near": ["lib/a.dart"], "proof": ["lib/a.dart:40"]}

state: "done" = everything the task asks for is in the code, with its done-when, and no person or device has to look;
"check" = all of it is built, only a try by a person or on a device is left; "partly" = a real part of it is built;
"open" = not built, or only things that were there before the task. A task that is itself only a try, a decision or a job for a
person, with nothing to build, is "open" too until that was done.
left: what is left, under 25 words, without brackets; "" for done and open. Keep the words of the task's own line when
they are still right.
pr: the number of the pull request that built it, or null.
near: one to three files that a change would touch when it builds this task or the rest of it. The most specific ones.
proof: file:line of what is built, [] for open.
"""
DISPROVE = """Another reader says that these planned tasks are completely built. Try to disprove each one: go through every
part of the task's text and its done-when, and open the code. When one part is missing, it is "partly"; when a person or a
device still has to try something that the task asks for, it is "check".

"""
MATCH = """Below are merged changes and the open tasks of a plan. Which changes may have built a task, or a part of it, without
naming it? Compare what they are about; look into a change with `git show --stat HASH` only when you are not sure.
Answer with one JSON object per line and nothing else, only for tasks with such a change: {"id": "AB.1", "commit": "abc1234"}
"""


def digest(words):
    return hashlib.sha1(words.encode()).hexdigest()[:8]


def open_tasks(tracker):
    """id -> the words of its line."""
    return {tid: words for tid, _, closed, words in roadmap.tracker_items(tracker).values() if not closed}


def listed(words):
    return {p for p in roadmap.PATH_IN_TEXT.findall(words)}


def due(tasks, state, commits, since):
    """id -> why it has to be read, and the new work that fits no task. since: commit -> the hashes after it, or None."""
    out, fits = {}, set()
    for tid, words in tasks.items():
        was = state.get(tid)
        if not was:
            out[tid] = "never read"
            continue
        if was["said"] != digest(words):
            out[tid] = "its line changed"
        new = since(was["at"])
        if new is None:
            out[tid] = "the commit of the last reading is gone"
            continue
        near = (listed(words) | set(was["near"])) - SHARED
        for commit, _, message, files in commits:
            if commit in new and (near & set(files) or (any(map(roadmap.is_work, files))
                                                       and tid in roadmap.ID_IN_TEXT.findall(message))):
                fits.add(commit)
                out.setdefault(tid, f"{commit} {roadmap.title_of(message)}")
    oldest = [since(at) for at in {s["at"] for s in state.values()}]
    new = set.intersection(*oldest) if oldest and None not in oldest else set()
    return out, [c for c in commits if c[0] in new - fits and any(map(roadmap.is_work, c[3]))]


def words_of(text):
    return set(re.findall(r"[a-z]{4,}", text.lower()))


def work_for(tasks, commits, most=6):
    """id -> the merged work that may belong to it: names it, touches its files or shares rare words with it."""
    titles, seen = [], set()
    for commit, date, message, files in commits:
        title = roadmap.title_of(message)
        if any(map(roadmap.is_work, files)) and title not in seen:
            seen.add(title)
            titles.append((commit, date, title, words_of(title), set(roadmap.ID_IN_TEXT.findall(message)), set(files)))
    often = Counter(w for t in titles for w in t[3])
    out = {}
    for tid, words in tasks.items():
        mine, files, scored = words_of(words[:400]), listed(words) - SHARED, []
        for commit, date, title, its, ids, touched in titles:
            score = sum(math.log(len(titles) / often[w]) for w in mine & its) if len(mine & its) > 1 else 0
            score += 100 * (tid in ids) + 10 * len(files & touched)
            if score:
                scored.append((score, f"{commit} {date} {title}"))
        out[tid] = [line for _, line in sorted(scored, key=lambda s: -s[0])[:most]]
    return out


def brief(intro, tasks, work):
    return intro + "\n" + "\n\n".join(
        f"{tid}: {words}\n" + ("Merged work that may belong to it:\n  " + "\n  ".join(work[tid]) if work.get(tid)
                               else "No merged work found by its words.") for tid, words in tasks.items())


def answers(text, tasks):
    """id -> a whole and allowed answer. Anything else is left out, so the task stays due."""
    out = {}
    names, home = public_files.private_names(), str(Path.home())
    for row in worker.rows(text):
        tid, state, left = row.get("id"), row.get("state"), row.get("left") or ""
        lists = [row.get(k) or [] for k in ("near", "proof")]
        if tid not in tasks or state not in RANK or not isinstance(left, str) or not all(
                isinstance(x, list) and all(isinstance(p, str) for p in x) for x in lists):
            continue
        left = " ".join(left.split()).strip(" .")
        proof = [p for p in lists[1] if (ROOT / p.split(":")[0]).is_file()]
        if (state in ("check", "partly") and not left) or (state != "open" and not proof):
            continue
        if public_files.faults("answer", left, names) or home in left or len(left) > 300:
            continue
        # "Partly built", and all of the task is left: that tells nobody anything.
        if state == "partly" and (its := words_of(roadmap.short(tasks[tid]))) and len(its & words_of(left)) >= 0.8 * len(its):
            state, left = "open", ""
        near = [p for p in lists[0] if re.fullmatch(r"[\w./+-]+", p) and p not in SHARED][:3]
        out[tid] = {"state": state, "left": left, "pr": row.get("pr"), "near": near}
    return out


def ask(text, first, folder):
    """What the first of the two readers that is not at its limit says, and who it was."""
    folder.mkdir(parents=True)
    (folder / "brief.txt").write_text(text, encoding="utf-8")
    for to in (first, "codex" if first == "claude" else "claude"):
        args = argparse.Namespace(to=to, model=None, check=None, minutes=25, files=[], vault=False)
        name, ok, answer, _ = worker.ask(text, ROOT, False, args, folder)
        if ok:
            return name, answer
        print(f"  {folder.name}: {to} gave no answer: {answer[:150]}", file=sys.stderr)
    return None, ""


def read(intro, tasks, work, folder, jobs, readers=None, last=False):
    """Every task read by somebody: (id -> answer, id -> who read it). readers: id -> who must not read it again."""
    parts = []
    for who in ("claude", "codex"):
        if readers:
            mine = [t for t in tasks if readers[t] != who]
            parts += [(who, mine[i:i + BATCH]) for i in range(0, len(mine), BATCH)]
    if not readers:
        ids = list(tasks)
        parts = [(("claude", "codex")[n % 2], ids[i:i + BATCH]) for n, i in enumerate(range(0, len(ids), BATCH))]
    found, by, asked = {}, {}, {}

    def one(n):
        who, ids = parts[n]
        mine = {t: tasks[t] for t in ids}
        name, answer = ask(brief(intro, mine, work), who, folder / f"{n + 1:02}")
        return name, answers(answer, mine)

    with ThreadPoolExecutor(jobs) as pool:
        for n, (name, got) in enumerate(pool.map(one, range(len(parts))), 1):
            print(f"  {n:02}/{len(parts):02} {name}: {len(got)} of {len(parts[n - 1][1])} answered", flush=True)
            found.update(got)
            by.update(dict.fromkeys(got, name))
            asked.update(dict.fromkeys(parts[n - 1][1], name))
    missed = {t: tasks[t] for t in tasks if t not in found}
    if missed and not readers and not last:  # what one program left out, the other one reads
        more, who = read(intro, missed, work, folder / "again", jobs, asked, last=True)
        found.update(more)
        by.update(who)
    return found, by


def stands(words):
    """What a line says now, as a rank."""
    m = roadmap.BUILT.search(words)
    return RANK["open" if not m else "partly" if m[1] else "check"]


def written(tracker, found, today, prs, news=()):
    """The tracker with the answers in it, what changed, and where a reader says less than the line.
    news: the tasks with new work since their last reading."""
    lines, rows, doubts = tracker.split("\n"), [], []
    for n, (tid, _, closed, words) in roadmap.tracker_items(tracker).items():
        got = found.get(tid)
        if closed or not got:
            continue
        new, old = RANK[got["state"]], stands(words)
        if new < old:
            doubts.append(f"{tid}: the line says {'built' if old == 2 else 'partly built'}, the reader says "
                          f"{got['state']}{': ' + got['left'] if got['left'] else ''}")
        # Other words for the same thing help nobody: only new work changes what is left.
        if new <= old and not (new == old == 1 and tid in news and roadmap.BUILT.search(words)[2] != got["left"]):
            continue
        by = f" in PR {got['pr']}" if got["pr"] in prs else ""
        end = {"done": f"({today}, two readers of the code: built{by})", "check": f"({today}: built{by}; left: {got['left']})",
               "partly": f"({today}: partly built{by}; left: {got['left']})"}[got["state"]]
        line = roadmap.BUILT.sub("", lines[n]).rstrip()
        lines[n] = (line.replace("- [ ]", "- [x]", 1) if new == 3 else line) + " " + end
        rows.append(f"{tid}: {'ticked' if new == 3 else end[1:-1]}")
    return "\n".join(lines), rows, doubts


def git(*words):
    return subprocess.run(["git", *words], cwd=ROOT, check=True, capture_output=True, encoding="utf-8").stdout


def after():
    """commit -> the short hashes of main after it, or None when main does not have it."""
    known = {}

    def since(at):
        if at not in known:
            has = subprocess.run(["git", "merge-base", "--is-ancestor", at, "origin/main"], cwd=ROOT, capture_output=True)
            known[at] = set(git("log", "--format=%h", f"{at}..origin/main").split()) if has.returncode == 0 else None
        return known[at]
    return since


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("ids", nargs="*", metavar="due|ID")
    ap.add_argument("--jobs", type=int, default=JOBS)
    args = ap.parse_args(argv)
    tracker = roadmap.TRACKER.read_text(encoding="utf-8")
    kept = json.loads((ROOT / STATE).read_text(encoding="utf-8")) if (ROOT / STATE).is_file() else {"tasks": {}}
    tasks, commits = open_tasks(tracker), list(roadmap.history())
    late, unplaced = due(tasks, kept["tasks"], commits, after())
    if args.ids == ["due"]:
        print(f"{len(late)} of {len(tasks)} open tasks are due, {len(unplaced)} changes fit no task")
        print("\n".join(f"  {tid}: {why}" for tid, why in late.items()))
        return 0
    if unknown := set(args.ids) - set(tasks):
        sys.exit(f"No such open task: {', '.join(sorted(unknown))}")

    folder = worker.HOME / f"plan-{time.strftime('%Y%m%d-%H%M%S')}"
    at, whole = git("rev-parse", "--short=12", git("merge-base", "HEAD", "origin/main").strip()).strip(), True
    work = work_for(tasks, commits)
    if args.ids:
        late = dict.fromkeys(args.ids, "asked for")
    elif unplaced:
        changes = "\n".join(f"{c} {roadmap.title_of(m)}: {', '.join(f[:6])}" for c, _, m, f in unplaced)
        titles = "\n".join(f"{t}: {roadmap.short(w)}" for t, w in tasks.items())
        name, text = ask(f"{MATCH}\nMerged changes:\n{changes}\n\nOpen tasks:\n{titles}", "claude", folder / "match")
        whole = name is not None
        for row in worker.rows(text):
            if row.get("id") in tasks:
                late.setdefault(row["id"], "a reader found new work for it")
                work[row["id"]].insert(0, str(row.get("commit")))
    print(f"{len(late)} of {len(tasks)} open tasks to read", flush=True)
    found, by = read(READ, {t: tasks[t] for t in late}, work, folder, args.jobs)
    ready = {t: tasks[t] for t, got in found.items() if got["state"] == "done"}
    if ready:
        print(f"{len(ready)} look finished: a second reader tries to disprove it", flush=True)
        again, _ = read(DISPROVE + READ, ready, work, folder / "second", args.jobs, by)
        for tid in ready:
            if tid in again:
                found[tid] = min(found[tid], again[tid], key=lambda got: RANK[got["state"]])
            else:
                del found[tid]

    prs = {int(n) for _, _, message, _ in commits for n in re.findall(r"#(\d+)", message.split("\n", 1)[0])}
    new, rows, doubts = written(tracker, found, datetime.date.today().isoformat(), prs,
                                 {t for t, why in late.items() if why not in NO_NEWS})
    roadmap.TRACKER.write_text(new, encoding="utf-8", newline="\n")
    left = open_tasks(new)
    for tid, got in found.items():
        kept["tasks"][tid] = {"said": digest(left.get(tid, "")), "at": at, "near": got["near"]}
    missed = [t for t in late if t not in found]
    if not args.ids and whole and len(missed) <= len(late) / 10:
        kept["round"] = at  # a few that nobody answered stay due and stop nothing
        for tid, was in kept["tasks"].items():
            if tid not in missed:
                was["at"] = at
    tasks_now = {t: was for t, was in sorted(kept["tasks"].items()) if t in left}
    (ROOT / STATE).write_text(
        '{\n"round": ' + json.dumps(kept.get("round")) + ',\n"tasks": {\n'
        + ",\n".join(f"{json.dumps(t)}: {json.dumps(was)}" for t, was in tasks_now.items()) + "\n}\n}\n",
        encoding="utf-8", newline="\n")
    print("\n".join(rows) or "No line changed.")
    if doubts:
        print("A reader says less than the line, look yourself:\n  " + "\n  ".join(doubts))
    if missed:
        print(f"Not answered, still due: {', '.join(missed)}")
    print(f"Logs: {folder}")
    done = subprocess.run([sys.executable, str(ROOT / "tool/roadmap.py"), "sync"], cwd=ROOT).returncode
    return done or (0 if args.ids or kept.get("round") == at else 1)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
