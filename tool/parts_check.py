#!/usr/bin/env python3
# Feature: agent_tools
"""Every day: do the parts of Anthorum still fit together? (docs/dev/parts-check.md)

    python3 tool/parts_check.py daily             # the Mac's job: one day's reading, once a day
    python3 tool/parts_check.py due               # what it would read now; asks no AI
    python3 tool/parts_check.py read search ...   # read these parts now
    python3 tool/parts_check.py faults            # the faults that are open, also those not on GitHub
    python3 tool/parts_check.py path search sync  # how two features are connected, file by file

A part to read is a feature with all it uses of other features (the imports), or
a folder under `_system/` with every feature that names it. Both come from the
code, as in docs/parts.md. Claude and Codex on the Mac follow each joint from end to end; a fault
counts only when a second reader could not disprove it.

What nobody read yet comes first. Then half of a day's readings go to parts that
changed, and half to those that were read longest ago, so a part without changes
gets its turn too. A part with an open fault is read again as soon as its code
changed: that closes the fault and, with the last one, the issue.
"""
import argparse
import datetime
import fcntl
import hashlib
import json
import re
import subprocess
import sys
import time
from collections import defaultdict, deque
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import cycles  # noqa: E402
import parts_picture  # noqa: E402
import plan_check  # noqa: E402
import public_files  # noqa: E402
import roadmap_sync  # noqa: E402
import vault_files  # noqa: E402
import worker  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]
STATE = roadmap_sync.JOB / "parts.json"
REPO = roadmap_sync.REPO
TITLE = "Parts that do not fit together"  # tool/brief.py looks for it
A_DAY = 24  # parts read in a day
JOBS = 4  # readers at once
TRIES = 4  # a day's starts when nobody answers, an hour apart
SILENT = 3  # days without one reading before an issue says so
EVERYWHERE = {"design_assets", "diagnostics"}  # every screen uses them: no joint of its own
FILES = 50  # files for one reader; a part with more is read in pieces
SLICE = 8  # parts after which the state is saved: a Mac that goes off loses no more
SHOWN = 12  # imports shown of one joint
HARM = ("text lost", "private seen", "wrong result", "stuck", "says something untrue")

READ = """You check how the parts of an app fit together: Anthorum, a local-first journal; a box (vault) is a folder of Typst
pages, used by the app on phones and computers, by a command line, by agents and by jobs in the background. Each part was tested
alone. Look only at the joints named below. Open the code on BOTH sides of each one and follow what is handed over from end to end:
1. Does what one side writes or passes fit what the other side reads: names, kinds, empty, missing, unusual characters, old format?
2. A bad moment: the app is closed or the box is switched halfway, the other side is not ready, offline, the disk refuses.
3. Two writers: the app, a job, an agent or another device change the same file or value at once.
4. One side is off or missing: an extension switched off, an older version of the app, a phone instead of a computer.
5. What the guide or a text on the screen says about the two together: is it what the code does?

Report only a fault that you can show with the code of both sides and that a user would meet: text lost, something private seen,
a wrong result, stuck, or a text that is untrue. Name the steps that lead to it. No style, no "could be cleaner", no missing tests, no
guess. A comment in the code that says why it is so, or a test that holds it, means it is meant. Leave out what the plan names
already (search docs/plans/activity-plan.md). Most parts have no fault: then say so, that is a good answer.
Read only: change nothing, and do not run tool/brief.py. When a command is refused, go on with another way to read.

Answer with one JSON object per line and nothing else. One line for each fault:
{"fault": "what goes wrong, under 40 words", "steps": "how a user gets there, under 40 words", "harm": "text lost", "where": ["lib/a.dart:40", "lib/b.dart:12"], "secret": false}
harm is one of: text lost, private seen, wrong result, stuck, says something untrue. secret is true when somebody else could use
the fault against a user. The answers can become public: no names of people.
%sThe last line, always, when you have followed every joint: {"read": "%s"}
"""
AGAIN = 'One line for each fault of the list "Found before" whose two places you read again: {"again": "P1", "true": false, "why": "..."}\n'
DISPROVE = """Another reader says that two parts of the app Anthorum do not fit together as told below. Try to disprove each fault:
open the places, and look for what the reader missed: a check before it, a lock, a caller that never does this, a test that
holds it, a comment that says it is meant. It is true only when you can follow the steps in the code yourself, and a user would
notice. Read only: change nothing, and do not run tool/brief.py.
Answer with one JSON object per line and nothing else, one for each fault: {"n": 1, "true": false, "why": "under 30 words, with file:line"}
"""


# --- the parts, from the code ----------------------------------------------

def parts(root, features):
    """(name -> {"title", "files", "joints"}, feature -> feature -> [(file, file it imports)])."""
    graph = cycles.Graph(cycles.from_disk(root))
    of = {f: parts_picture.owner(features, f) for f in graph.lines}
    uses = defaultdict(lambda: defaultdict(list))
    for a, b in sorted(graph.imports):
        if of[a] and of[b] and of[a] != of[b] and not {of[a], of[b]} & EVERYWHERE:
            uses[of[a]][of[b]].append((a, b))
    folders = defaultdict(lambda: defaultdict(list))
    for key, path, named in parts_picture.places(root, features):
        for folder in named:
            folders[folder][key].append(path)
    out = {}
    for key, others in sorted(uses.items()):
        title = (f"{features[key]['name']} (`{key}`), found at: {features[key].get('where', '')}. Guides: "
                 + (", ".join(features[key].get("guides", [])) or "none"))
        pieces = [[]]
        for to, pairs in others.items():
            if pieces[-1] and len({f for _, some in [*pieces[-1], (to, pairs)] for pair in some for f in pair}) > FILES:
                pieces.append([])
            pieces[-1].append((to, pairs))
        for n, piece in enumerate(pieces, 1):
            joints = [f"- uses {features[to]['name']} (`{to}`): " + ", ".join(f"{a} -> {b}" for a, b in pairs[:SHOWN])
                      + (f" and {len(pairs) - SHOWN} more imports" if len(pairs) > SHOWN else "") for to, pairs in piece]
            out[key if n == 1 else f"{key}/{n}"] = {
                "title": title, "joints": joints, "files": sorted({f for _, pairs in piece for pair in pairs for f in pair})}
    for folder, by in sorted(folders.items()):
        if len(by) > 1:
            out[f"_system/{folder}"] = {
                "title": f"The folder `_system/{folder}` of a box: who writes it, who reads it, and do they agree?",
                "joints": [f"- {features[key]['name']} (`{key}`): {', '.join(files)}" for key, files in sorted(by.items())],
                "files": sorted({f for files in by.values() for f in files})}
    return out, uses


def digests(root, all_parts):
    known = {}

    def one(path):
        if path not in known:
            known[path] = hashlib.sha1((root / path).read_bytes()).hexdigest()
        return known[path]
    return {name: hashlib.sha1("".join(map(one, part["files"])).encode()).hexdigest()[:12] for name, part in all_parts.items()}


def choose(now, state, count=A_DAY):
    """The parts to read, in order. now: part -> digest of its code."""
    was = state["parts"]
    changed = [n for n in now if n in was and was[n]["said"] != now[n]]
    with_fault = {f["part"] for f in state["faults"].values()}

    def oldest(names):
        return sorted(names, key=lambda n: (was[n]["day"], n))
    # Two features that share a folder know least of each other: those first.
    first = [n for n in changed if n in with_fault] + sorted((n for n in now if n not in was), key=lambda n: (n[0] != "_", n))
    rest = oldest(n for n in changed if n not in first)
    half = rest[:max(0, count - len(first)) // 2]
    return [*first, *half, *oldest(n for n in now if n in was and n not in first and n not in half)][:count]


def path(uses, start, end):
    """The shortest way between two features, whoever uses whom: [(feature, feature, (file, file it imports))]."""
    ways = defaultdict(dict)
    for a, others in uses.items():
        for b, pairs in others.items():
            ways[a].setdefault(b, pairs[0])
            ways[b].setdefault(a, pairs[0])
    came, todo = {start: None}, deque([start])
    while todo and end not in came:
        at = todo.popleft()
        for to in sorted(ways[at]):
            if to not in came:
                came[to] = at
                todo.append(to)
    steps = []
    while came.get(end):
        steps.insert(0, (came[end], end, ways[came[end]][end]))
        end = came[end]
    return steps


# --- asking ----------------------------------------------------------------

def brief(name, part, state):
    mine = {fid: f for fid, f in state["faults"].items() if f["part"] == name}
    text = [READ % (AGAIN if mine else "", name), f"The part: {part['title']}", "Its joints:", *part["joints"]]
    if mine:
        text += ["", "Found before. Is each still true? Do not report them as new:",
                 *(f"{fid}: {f['fault']} ({', '.join(f['where'])})" for fid, f in mine.items())]
    if no := state["parts"].get(name, {}).get("no"):
        text += ["", "Looked at before and no fault. Leave these out, unless the code there changed since:", *(f"- {n}" for n in no)]
    return "\n".join(text)


def answers(text, name, root=ROOT):
    """(faults, what became of the ones found before), or None when the part was not read to its end."""
    rows = worker.rows(text)
    if not any(row.get("read") == name for row in rows):
        return None
    found, again = [], {}
    for row in rows:
        where = row.get("where")
        if isinstance(row.get("again"), str) and isinstance(row.get("true"), bool):
            again[row["again"]] = row["true"]
        elif isinstance(row.get("fault"), str) and row.get("harm") in HARM and isinstance(where, list):
            there = [w for w in where if isinstance(w, str) and (m := re.fullmatch(r"([\w./+@-]+):\d+(?:-\d+)?", w))
                     and ".." not in w and (root / m[1]).is_file()]
            if len({w.split(":")[0] for w in there}) > 1:  # a joint has two sides
                found.append({"fault": " ".join(row["fault"].split())[:400], "steps": " ".join(str(row.get("steps") or "").split())[:400],
                              "harm": row["harm"], "where": there[:6], "secret": row.get("secret") is not False})
    return found, again


def ask_all(texts, folder, jobs, readers=None):
    """key -> (who answered or None, the answer). readers: key -> who must not be asked first."""
    keys = list(texts)

    def one(n):
        first = ("codex" if readers[keys[n]] == "claude" else "claude") if readers else ("claude", "codex")[n % 2]
        try:
            return plan_check.ask(texts[keys[n]], first, folder / f"{n + 1:02}")
        except (OSError, subprocess.SubprocessError) as error:
            print(f"  {keys[n]}: {error}", file=sys.stderr)
            return None, ""
    with ThreadPoolExecutor(jobs) as pool:
        return dict(zip(keys, pool.map(one, range(len(keys)))))


def read(names, all_parts, now, state, today, folder, ask=ask_all):
    """Reads the parts and writes into `state` what they said: (parts read, new faults, faults that are gone)."""
    said, new, gone, by, done = ask({n: brief(n, all_parts[n], state) for n in names}, folder / "first", JOBS), {}, [], {}, []
    for name, (who, text) in said.items():
        got = answers(text, name) if who else None
        if got is None:
            continue
        done.append(name)
        by[name] = who
        for n, fault in enumerate(got[0]):
            new[f"{name}#{n}"] = {**fault, "part": name}
        for fid, true in got[1].items():
            if state["faults"].get(fid, {}).get("part") == name:
                if true:
                    state["faults"][fid]["again"] = today
                else:
                    gone.append(fid)
    # A second reader, also before a fault counts as repaired.
    texts = {key: f"{DISPROVE}\n1. {f['fault']}\nSteps: {f['steps']}\nPlaces: {', '.join(f['where'])}" for key, f in
             {**new, **{fid: state["faults"][fid] for fid in gone}}.items()}
    second = ask(texts, folder / "second", JOBS, {k: by[k.split("#")[0] if "#" in k else state["faults"][k]["part"]] for k in texts}) if texts else {}
    verdict = {}
    for key, (who, text) in second.items():
        row = next((r for r in worker.rows(text) if isinstance(r.get("true"), bool)), None) if who else None
        verdict[key] = row
        if row is None:  # not judged: the part stays due, so nothing is lost
            part = key.split("#")[0] if "#" in key else state["faults"][key]["part"]
            done = [n for n in done if n != part]
    fresh, closed = [], [fid for fid in gone if verdict[fid] and not verdict[fid]["true"]]
    for name in done:
        was = state["parts"].get(name, {})
        no = was.get("no", []) if was.get("said") == now[name] else []
        for key in (k for k in new if k.split("#")[0] == name):
            if verdict[key]["true"]:
                state["last"] = state.get("last", 0) + 1
                fid = f"P{state['last']}"
                state["faults"][fid] = {**new[key], "day": today}
                fresh.append(fid)
            else:
                no = [*no, f"{new[key]['fault']} ({str(verdict[key].get('why') or '')[:200]})"][-10:]
        state["parts"][name] = {"day": today, "said": now[name], **({"no": no} if no else {})}
    for fid in closed:
        state["faults"].pop(fid)
    return done, fresh, closed


# --- GitHub ----------------------------------------------------------------

def open_issue(title, body):
    return roadmap_sync.api("issues", "-f", f"title={title}", "-f", f"body={body}")["number"]


def close_issue(number, why):
    roadmap_sync.api(f"issues/{number}/comments", "-f", f"body={why}")
    roadmap_sync.api(f"issues/{number}", "-X", "PATCH", "-f", "state=closed")


def body(faults, names, home):
    """The public words. What is a secret, or may hold a name, is only counted."""
    lines, hidden = [], 0
    for fid, f in faults.items():
        words = f"{f['fault']} {f['steps']}"
        if f["secret"] or f["harm"] == "private seen" or public_files.faults("issue", words, names) or home in words or worker.SECRET.search(words):
            hidden += 1
            continue
        # As code, so that no word becomes a link, a mention or a command.
        lines.append(f"- **{fid}**, {f['harm']}, in `{f['part']}`: `{f['fault'].replace('`', chr(39))}`\n  Steps: `{f['steps'].replace('`', chr(39)) or '-'}`\n"
                     f"  Places: {', '.join(f'`{w}`' for w in f['where'])}")
    if hidden:
        lines.append(f"- {hidden} more that should not be public: on the owner's Mac, `python3 tool/parts_check.py faults`.")
    return ("The daily reading of how the parts work together found this, and a second reader could not disprove it "
            "(`docs/dev/parts-check.md`). Write here that you take it, and check each one yourself before you repair it. Is one meant to be so? "
            "Say why in a comment in the code at that place: the next reading sees it.\n\n" + "\n".join(lines)
            + "\n\nThe issue closes by itself when a reading after the repair finds them gone.")


def closed_issue(number):
    return roadmap_sync.api(f"issues/{number}")["state"] == "closed"


def publish(state, today, opened=open_issue, close=close_issue, is_closed=closed_issue):
    """One issue for the new faults of a day; an issue without open faults is closed. Somebody closed it, and a
    reading still finds the fault: it stands in the next one."""
    shut = {number for number in state.get("issues", []) if is_closed(number)}
    for f in state["faults"].values():
        if f.get("issue") in shut and f.get("again") == today:
            del f["issue"]
    waiting = {fid: f for fid, f in state["faults"].items() if not f.get("issue")}
    if waiting:
        number = opened(f"{TITLE} ({today})", body(waiting, public_files.private_names(), str(Path.home())))
        for fid in waiting:
            state["faults"][fid]["issue"] = number
        state.setdefault("issues", []).append(number)
    left = {f.get("issue") for f in state["faults"].values()}
    for number in [n for n in state.get("issues", []) if n not in left]:
        if number not in shut:
            close(number, "A reading of the code after the repair finds all of them gone.")
        state["issues"].remove(number)


# --- a day -----------------------------------------------------------------

def load():
    known = json.loads(STATE.read_text(encoding="utf-8")) if STATE.is_file() else {}
    return {"parts": {}, "faults": {}, "days": {}, **known}


def save(state):
    STATE.parent.mkdir(parents=True, exist_ok=True)
    vault_files.write_json(STATE, state)


def may_start(state, today, at):
    """Once a day; when nobody answered, again after an hour, at most TRIES times."""
    last = state.get("try", {})
    return today not in state["days"] and (last.get("day") != today or (last["count"] < TRIES and at - last["at"] >= worker.PAUSE))


def still(state, today, opened=open_issue, close=close_issue):
    """An issue when no part was read for SILENT days, closed by the next reading."""
    last = max(state["days"], default=None)
    since = state.setdefault("since", today)
    if last == today:
        if number := state.pop("still", None):
            close(number, "The parts are read again.")
    elif not state.get("still") and (datetime.date.fromisoformat(today) - datetime.date.fromisoformat(last or since)).days >= SILENT:
        state["still"] = opened(f"{TITLE}: the daily reading stands still",
                                f"Nobody read how the parts work together since {last or since}. Are Claude and Codex on the owner's Mac "
                                "signed in and below their limits? The log is `~/Library/Logs/Anthorum/parts-check.log` (`docs/dev/parts-check.md`).")


def one_round(names, all_parts, now, state, today):
    folder, done, fresh, closed = worker.HOME / f"parts-{time.strftime('%Y%m%d-%H%M%S')}", [], [], []
    for n in range(0, len(names), SLICE):
        got = read(names[n:n + SLICE], all_parts, now, state, today, folder / str(n // SLICE + 1))
        for all_, some in zip((done, fresh, closed), got):
            all_ += some
        save(state)
        print(f"  {min(n + SLICE, len(names)):02}/{len(names):02} asked, {len(done)} read", flush=True)
        if not got[0]:
            break  # both at their limit, or not signed in
    publish(state, today)
    save(state)
    said = f"{len(done)} of {len(names)} parts read, {len(fresh)} new faults, {len(closed)} gone, {len(state['faults'])} open"
    print(f"{today} {said}. Logs: {folder}")
    return done, said


def moved(state, all_parts):
    """The state for the parts of today. A fault whose part has another name now goes along with its files;
    it is dropped only when the code it was about is gone."""
    state["parts"] = {n: p for n, p in state["parts"].items() if n in all_parts}
    for fid, f in list(state["faults"].items()):
        if f["part"] not in all_parts:
            files = {w.split(":")[0] for w in f["where"]}
            part = max(all_parts, key=lambda n: len(files & set(all_parts[n]["files"])), default=None)
            if part and files & set(all_parts[part]["files"]):
                f["part"] = part
                state["parts"].pop(part, None)  # so that it is read again
            else:
                del state["faults"][fid]


def running():
    """The lock of a reading, or None while another one runs."""
    STATE.parent.mkdir(parents=True, exist_ok=True)
    lock = open(STATE.with_suffix(".lock"), "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        lock.close()
        return None
    return lock


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("what", choices=("daily", "due", "read", "faults", "path"))
    ap.add_argument("names", nargs="*")
    ap.add_argument("--count", type=int, default=A_DAY, help="with daily and due: how many parts")
    args = ap.parse_args(argv)
    features = json.loads((ROOT / parts_picture.FEATURES).read_text(encoding="utf-8"))["features"]
    if args.what == "faults":
        for fid, f in load()["faults"].items():
            print(f"{fid} {f['harm']}, {f['part']}, since {f['day']}{', not public' if f['secret'] else ''}: {f['fault']}\n"
                  f"  {f['steps']}\n  {', '.join(f['where'])}")
        return 0
    all_parts, uses = parts(ROOT, features)
    if args.what == "path":
        if len(args.names) != 2 or set(args.names) - set(features):
            ap.error("path needs two ids of design/features.json")
        steps = path(uses, *args.names)
        for a, b, (file, target) in steps:
            print(f"{features[a]['name']} (`{a}`) - {features[b]['name']} (`{b}`): {file} uses {target}")
        common = [n for n, p in all_parts.items() if n.startswith("_system/") and all(any(f"(`{k}`)" in j for j in p["joints"]) for k in args.names)]
        print(f"Folders both name: {', '.join(common)}" if common else "No folder that both name.")
        return 0 if steps or common else 1
    now = digests(ROOT, all_parts)
    if args.what == "due":
        state = load()
        names = choose(now, state, args.count)
        print(f"{len(names)} of {len(now)} parts: {sum(n not in state['parts'] for n in now)} never read, "
              f"{sum(n in state['parts'] and state['parts'][n]['said'] != now[n] for n in now)} changed since")
        print("\n".join(f"  {n}" for n in names))
        return 0
    if unknown := set(args.names) - set(now):
        ap.error(f"no such part: {', '.join(sorted(unknown))}")
    if not (lock := running()):
        print("another reading is running")
        return 0
    with lock:
        state, today = load(), datetime.date.today().isoformat()
        moved(state, all_parts)
        if args.what == "read":
            done, _ = one_round(args.names, all_parts, now, state, today)
            return 0 if len(done) == len(args.names) else 1
        if not may_start(state, today, time.time()):
            return 0
        last = state.get("try", {})
        state["try"] = {"day": today, "at": time.time(), "count": last["count"] + 1 if last.get("day") == today else 1}
        save(state)
        names = choose(now, state, args.count)
        done, said = one_round(names, all_parts, now, state, today)
        # Less than half: the next start goes on with the rest, until the day has no more.
        if 2 * len(done) >= len(names) or (done and state["try"]["count"] == TRIES):
            state["days"] = dict(sorted({**state["days"], today: said}.items())[-30:])
        still(state, today)
        save(state)
        return 0 if done else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
