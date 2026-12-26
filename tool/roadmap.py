#!/usr/bin/env python3
"""Keep the roadmap board and the tracker the same list.

The owner's vault board "Anthorum roadmap board" is the one list of planned
work. docs/plans/activity-plan.md holds the technical detail of the same items
under the same ids, and docs/roadmap/anthorum-roadmap-board.typ is the public
copy of the board (the website reads it).

    python3 tool/roadmap.py sync                 # repo only
    python3 tool/roadmap.py sync BOARD_NOTE.typ  # with the vault note, rewritten in place
    python3 tool/roadmap.py check                # CI: is there anything left to sync?
    python3 tool/roadmap.py next [GOAL] [-n 10] [BOARD_NOTE.typ]  # what can start now
    python3 tool/roadmap.py show ID [BOARD_NOTE.typ]              # one task and its section
    python3 tool/roadmap.py merged                # open tasks whose id is on merged work

`next`, `show` and `merged` only read. Use them instead of reading the tracker whole.

The board decides the title, goal, column, dates and order. An item closed on
either side is closed on both, and an open tracker item that the board lacks is
added to it. A board task without a tracker id stays in the vault: it is listed
so somebody gives it one, unless it is tagged `private`.

What the owner raises without asking for it now is an idea: tag `idea`, first
column of the board. A planning session gives it a goal tag, links it to a
feature or cancels it; until then nobody works on it.

`merged` names, it does not tick: a merged change can be one part of a task, or
wait for a check on a device. Read `show ID`, then close the task or say in its
line what is left.
"""
import argparse
import re
import subprocess
import sys
from pathlib import Path

import helper_name
import vault_files

ROOT = Path(__file__).resolve().parents[1]
TRACKER = ROOT / "docs/plans/activity-plan.md"
COPY = ROOT / "docs/roadmap/anthorum-roadmap-board.typ"

ITEM = re.compile(r"^(\s*- \[)([ x])(\] )(?:`(G\d+|later|idea)` )?(\S+)(.*)$")
TASK = re.compile(r"#(?:tylog|anthorum)\.task\((?:.*?)\n\)\n?", re.S)
HEADING = re.compile(r"^== (?:(G\d+)\b|(Later|Ideas)\b)?.*$", re.M)
MILESTONES = {"campus", "msc"}
PARKED = {"later": "later", "idea": "ideas"}  # tag -> heading
IDEAS = "ideas"  # the board column
PRIORITIES = ["urgent", "high", "normal", "low"]
ENDED = ("done", "cancelled")


def is_id(token):
    return re.fullmatch(r"[A-Z][\w-]*([.-][\w-]+)+", token) is not None


def is_goal(tid):
    return tid in MILESTONES or re.fullmatch(r"g\d+", tid) is not None


def quote(text):
    return text.replace("\\", "\\\\").replace('"', '\\"')


def field(block, name):
    m = re.search(rf'^  {name}: "((?:[^"\\]|\\.)*)"', block, re.M)
    return re.sub(r"\\(.)", r"\1", m.group(1)) if m else None


def tags(block):
    m = re.search(r"^  tags: \((.*?)\)", block, re.M | re.S)
    return re.findall(r'"([^"]*)"', m.group(1)) if m else []


def goal_of(block):
    return next((t for t in tags(block) if re.fullmatch(r"g\d+|later|idea", t)), None)


def status_of(block):
    return field(block, "status") or "todo"


def with_status(block, status):
    line = f'  status: "{status}",\n'
    if re.search(r"^  status: .*\n", block, re.M):
        return re.sub(r"^  status: .*\n", line, block, count=1, flags=re.M)
    return block.replace("\n)", "\n" + line + ")", 1)


def column_of(block):
    m = re.search(r'\bcolumn: "([^"]*)"', block)
    return m[1] if m else None


def planned(block, doing):
    """An idea that got a goal leaves the Ideas column."""
    if column_of(block) != IDEAS or goal_of(block) in (None, "idea"):
        return block
    if goal_of(block) in doing:
        block = re.sub(r'^  properties: \(column: "ideas",?\),\n', "", block, flags=re.M)
        return re.sub(r'column: "ideas",? ?', "", block)
    return block.replace('column: "ideas"', 'column: "backlog"')


def tracker_items(text):
    """Line number -> (id, goal, closed, words) of every item that has an id."""
    items = {}
    for n, line in enumerate(text.split("\n")):
        m = ITEM.match(line)
        if m and is_id(m[5]):
            items[n] = (m[5], (m[4] or "").lower() or None, m[2] == "x", m[6].strip())
    return items


def problems(text):
    """What stops the tracker from being matched with the board."""
    out, seen = [], {}
    for n, line in enumerate(text.split("\n"), 1):
        m = ITEM.match(line)
        if not m or m[2] == "x":
            continue
        if not is_id(m[5]):
            out.append(f"line {n}: open item without an id: {m[5]}{m[6][:60]}")
        elif not m[4]:
            out.append(f"line {n}: {m[5]} has no goal tag (`G1`.., `later` or `idea`)")
        elif m[5] in seen:
            out.append(f"line {n}: {m[5]} is also on line {seen[m[5]]}")
        else:
            seen[m[5]] = n
    return out


def short(words):
    """A first title from the tracker's words; edit it on the board."""
    words = re.sub(r"[`*]", "", words)
    words = re.split(r"(?<=\w)[.;] |; ?(?=done-when|files)", words)[0]
    return words if len(words) <= 110 else words[:107].rsplit(" ", 1)[0] + "..."


def cut_titles(board, opened):
    """Titles that ended at their colon, so that several tasks read the same (FAST.59), whole again."""
    cut = {}
    for block in (m[0] for m in TASK.finditer(board)):
        tid = field(block, "id")
        words = re.sub(r"[`*]", "", opened[tid][1]) if tid in opened else ""
        head = words.split(": ")[0]
        if head != words and field(block, "text") == head:
            cut.setdefault(head, []).append((block, short(words)))
    for head, blocks in cut.items():
        for block, title in blocks if len(blocks) > 1 else ():
            board = board.replace(block, block.replace(f'text: "{quote(head)}"', f'text: "{quote(title)}"', 1), 1)
    return board


def new_task(tid, goal, title, column=None):
    prop = f'  properties: (column: "{column}"),\n' if column else ""
    return (f'#tylog.task(\n  id: "{tid}",\n  text: "{quote(title)}",\n  status: "todo",\n'
            f'  tags: ("{goal}",),\n{prop})\n')


def section_end(board, goal):
    """Offset where a task of `goal` is added: the end of its heading's part."""
    heads = list(HEADING.finditer(board))
    for i, m in enumerate(heads):
        if (m[1] or m[2] or "").lower() == PARKED.get(goal, goal):
            return heads[i + 1].start() if i + 1 < len(heads) else len(board)
    return len(board)


def merge(board, tracker):
    """Returns the board, the tracker and the board tasks that need an id."""
    items = tracker_items(tracker)
    opened = {tid: (goal, words) for tid, goal, closed, words in items.values() if not closed}
    closed = {tid for tid, _, done, _ in items.values() if done} - set(opened)
    lines = tracker.split("\n")

    board = cut_titles(board, opened)
    blocks = {field(m[0], "id"): m[0] for m in TASK.finditer(board)}
    doing = {tid for tid, b in blocks.items() if is_goal(tid) and status_of(b) == "doing"}
    unknown = []
    for tid, block in blocks.items():
        moved = planned(block, doing)
        if moved != block:
            board = board.replace(block, moved, 1)
            block = moved
        ended = status_of(block) in ("done", "cancelled")
        if tid in closed and not ended:
            board = board.replace(block, with_status(block, "done"), 1)
        elif tid in opened:
            goal = goal_of(block)
            for n, (i, g, done, _) in items.items():
                if i != tid or done:
                    continue
                m = ITEM.match(lines[n])
                tag = m[4] if goal in (None, g) else goal.upper() if goal not in PARKED else goal
                box = "x" if ended else " "
                lines[n] = f"{m[1]}{box}{m[3]}`{tag}` {m[5]}{m[6]}"
        elif not (ended or is_goal(tid) or tid in closed or "private" in tags(block)):
            unknown.append((tid, field(block, "text")))

    for tid, (goal, words) in opened.items():
        if tid not in blocks:
            at = section_end(board, goal)
            column = IDEAS if goal == "idea" else None if goal in doing else "backlog"
            block = new_task(tid, goal, short(words), column)
            board = board[:at].rstrip("\n") + "\n\n" + block + ("\n" + board[at:] if board[at:] else "")
    return count_open(board), "\n".join(lines), unknown


def unplanned(board):
    """Open ideas that were moved to another column without a goal."""
    return [(field(m[0], "id"), field(m[0], "text")) for m in TASK.finditer(board)
            if goal_of(m[0]) == "idea" and column_of(m[0]) != IDEAS
            and status_of(m[0]) not in ("done", "cancelled")]


def keep_counts(board, old):
    """The board with the `open-items` that `old` has stored."""
    count = r'open-items: "\d*"'
    stored = {field(m[0], "id"): re.search(count, m[0]) for m in TASK.finditer(old)}

    def fix(m):
        was = stored.get(field(m[0], "id"))
        return re.sub(count, was[0], m[0]) if was else m[0]

    return TASK.sub(fix, board)


def count_open(board):
    """The number of open tasks of each goal, in its `open-items` property."""
    n = {}
    for m in TASK.finditer(board):
        if not is_goal(field(m[0], "id")) and status_of(m[0]) not in ("done", "cancelled"):
            n[goal_of(m[0])] = n.get(goal_of(m[0]), 0) + 1

    def fix(m):
        tid = field(m[0], "id")
        if not re.fullmatch(r"g\d+", tid):
            return m[0]
        return re.sub(r'open-items: "\d*"', f'open-items: "{n.get(tid, 0)}"', m[0])

    return TASK.sub(fix, board)


def public(board, tracker):
    """The board without the tasks that the public tracker does not name."""
    known = {i[0] for i in tracker_items(tracker).values()}

    def keep(m):
        tid = field(m[0], "id")
        ok = (is_goal(tid) or tid in known) and "private" not in tags(m[0])
        return m[0] if ok else ""

    text = re.sub(r"\n{3,}", "\n\n", TASK.sub(keep, board)).rstrip("\n") + "\n"
    # A heading that held only such tasks goes too.
    text = re.sub(r"^=== .*\n+(?===|\Z)", "", text, flags=re.M)
    return count_open(text.rstrip("\n") + "\n")


def board_tasks(board):
    return {field(m[0], "id"): m[0] for m in TASK.finditer(board)}


def dependencies(block):
    m = re.search(r"^  dependencies: \((.*?)\)", block, re.M | re.S)
    return re.findall(r'"([^"]*)"', m[1]) if m else []


def dates(block):
    start, due = field(block, "scheduled"), field(block, "due")
    return f"{start or ''}..{due or ''}" if start or due else "-"


def prop(block, name):
    """A string or list value of `properties`, or None."""
    at = block.find("\n  properties:")
    m = at >= 0 and re.search(rf'[(,]\s*{name}:\s*("(?:[^"\\]|\\.)*"|\([^)]*\))', block[at:])
    if not m:
        return None
    return ", ".join(re.sub(r"\\(.)", r"\1", s) for s in re.findall(r'"((?:[^"\\]|\\.)*)"', m[1]))


def next_tasks(board, goal=None, limit=10):
    """The open tasks that nothing is in front of, of one goal or of the goals being worked on."""
    blocks = board_tasks(board)
    at = {tid: n for n, tid in enumerate(blocks)}
    goals = {goal.lower()} if goal else {
        t for t, b in blocks.items() if re.fullmatch(r"g\d+", t) and status_of(b) == "doing"}
    if goal and not all(re.fullmatch(r"g\d+", g) and g in blocks for g in goals):
        sys.exit(f"No such goal on the board: {goal}")

    def waits(block):
        return any(d in blocks and status_of(blocks[d]) not in ENDED for d in dependencies(block))

    def order(tid):
        block, head = blocks[tid], goal_of(blocks[tid])
        date = field(block, "scheduled") or field(block, "due")
        rank = field(blocks.get(head, ""), "priority")
        return (status_of(block) != "doing", not date, date or "",
                PRIORITIES.index(rank if rank in PRIORITIES else "normal"), at.get(head, len(at)), at[tid])

    mine = [t for t, b in blocks.items()
            if not is_goal(t) and goal_of(b) in goals and status_of(b) not in ENDED
            and not {"later", "idea", "private"} & set(tags(b))]
    ready = sorted((t for t in mine if not waits(blocks[t])), key=order)
    out = [f"{t}  {goal_of(blocks[t])}  {dates(blocks[t])}  {field(blocks[t], 'text')}" for t in ready[:limit]]
    out.append(f"{len(ready[limit:])} more can start, {len(mine) - len(ready)} blocked by open dependencies")
    return "\n".join(out)


def sections(tracker, tid):
    """The heading, intro and lines of each tracker item with this id, the open ones first."""
    lines, found = tracker.split("\n"), []
    for n, (i, _, closed, _) in tracker_items(tracker).items():
        if i.lower() != tid.lower():
            continue
        head = next((h for h in range(n, -1, -1) if re.match(r"#{1,6} ", lines[h])), None)
        intro = []
        if head is not None:
            for line in lines[head:n]:
                if ITEM.match(line) or (intro and re.match(r"#{1,6} ", line)):
                    break
                intro.append(line)
        end = n + 1
        while end < len(lines) and (not lines[end].strip() or lines[end][0].isspace()):
            end += 1
        item = "\n".join(lines[n:end]).rstrip()
        found.append((closed, "\n".join(intro).strip() + "\n\n" + item))
    return [text.strip() for _, text in sorted(found, key=lambda f: f[0])]


def show(board, tracker, tid):
    """One task: what the board says and what the tracker says, without its neighbours."""
    blocks = board_tasks(board)
    key = next((t for t in blocks if t and t.lower() == tid.lower()), None)
    detail = sections(tracker, tid)
    if key is None and not detail:
        sys.exit(f"Unknown task id: {tid} (neither on the board nor in the tracker)")
    out = []
    if key is None:
        out.append("Not on the board.")
    else:
        block = blocks[key]
        deps = ", ".join(f"{d} ({status_of(blocks[d]) if d in blocks else 'unknown'})"
                         for d in dependencies(block))
        out += [f"{key}  {field(block, 'text')}", f"status: {status_of(block)}",
                f"goal: {goal_of(block) or '-'}", f"dates: {dates(block)}", f"dependencies: {deps or '-'}"]
        out += [f"{name}: {prop(block, name)}" for name in ("done-when", "files") if prop(block, name)]
    out.append("")
    out.append("\n\n".join(detail) or "Not in the tracker.")
    return "\n".join(out)


ID_IN_TEXT = re.compile(r"(?<![\w.-])[A-Z][\w-]*(?:[.-][\w-]+)+")


def is_work(path):
    """Not a plan, a report, a changelog line or the roadmap itself."""
    return not path.startswith("docs/") and not path.endswith(".md")


def title_of(message):
    """The first line; of a merged pull request, its title."""
    lines = [line for line in message.strip().split("\n") if line.strip()] or [""]
    return lines[1] if lines[0].startswith("Merge pull request") and len(lines) > 1 else lines[0]


def merged(tracker, commits):
    """Open tasks named by merged work: in a title, and only further down in a message.

    `commits` are (hash, date, message, files), the newest first. Returns two
    dicts, id -> [(hash, date, title)].
    """
    opened = {tid for tid, _, closed, _ in tracker_items(tracker).values() if not closed}
    titled, mentioned = {}, {}
    for commit, date, message, files in commits:
        if not any(map(is_work, files)):
            continue
        title = title_of(message)
        in_title = set(ID_IN_TEXT.findall(title))
        for tid in opened & set(ID_IN_TEXT.findall(message)):
            (titled if tid in in_title else mentioned).setdefault(tid, []).append((commit, date, title))
    return titled, {tid: at for tid, at in mentioned.items() if tid not in titled}


def history():
    """The commits of main, each merge with what it brought in."""
    def git(*args):
        return subprocess.run(["git", *args], cwd=ROOT, check=True, capture_output=True,
                              encoding="utf-8", errors="replace").stdout

    if git("rev-parse", "--is-shallow-repository").strip() == "true":
        sys.exit("This checkout has only the newest commits. First: git fetch --unshallow origin main")
    try:
        git("rev-parse", "--verify", "--quiet", "origin/main")
    except subprocess.CalledProcessError:
        sys.exit("There is no origin/main here. First: git fetch origin main")
    log = git("log", "--diff-merges=first-parent", "--name-only", "--format=%x00%h%x1f%cs%x1f%B%x1f", "origin/main")
    for record in log.split("\0")[1:]:
        commit, date, message, files = record.split("\x1f")
        yield commit, date, message, files.split()


def merged_report(tracker, commits):
    titled, mentioned = merged(tracker, commits)
    out = [f"{len(titled)} open tasks are named in the title of merged work. Done, or what is left?"]
    for tid, at in titled.items():
        commit, date, title = at[0]
        more = f" (+{len(at) - 1} more)" if len(at) > 1 else ""
        out.append(f"{tid}  {date} {commit}{more}  {title}")
    if mentioned:
        out.append(f"{len(mentioned)} more only in the text below a title: {', '.join(mentioned)}")
    return "\n".join(out)


def read(argv):
    """`next` and `show`."""
    parser = argparse.ArgumentParser(prog=f"roadmap.py {argv[0]}")
    parser.add_argument("words", nargs="*")
    if argv[0] == "next":
        parser.add_argument("-n", type=int, default=10)
    args = parser.parse_intermixed_args(argv[1:])
    notes = [w for w in args.words if w.endswith(".typ")]
    words = [w for w in args.words if w not in notes]
    if len(notes) > 1 or len(words) > 1 or (argv[0] == "show" and not words):
        sys.exit(__doc__)
    board = helper_name.old_names(Path(notes[0] if notes else COPY).read_text(encoding="utf-8"))
    if argv[0] == "next":
        print(next_tasks(board, words[0] if words else None, max(args.n, 0)))
    else:
        print(show(board, TRACKER.read_text(encoding="utf-8"), words[0]))


def main(argv):
    if argv == ["merged"]:
        return print(merged_report(TRACKER.read_text(encoding="utf-8"), history()))
    if argv and argv[0] in ("next", "show"):
        return read(argv)
    if not argv or argv[0] not in ("sync", "check"):
        sys.exit(__doc__)
    tracker, copy = TRACKER.read_text(encoding="utf-8"), COPY.read_text(encoding="utf-8")
    bad = problems(tracker)
    if bad:
        sys.exit("Fix docs/plans/activity-plan.md first:\n" + "\n".join(bad))
    vault = Path(argv[1]) if len(argv) > 1 else None
    page = vault.read_text(encoding="utf-8") if vault else copy
    board = helper_name.old_names(page)
    new_board, new_tracker, unknown = merge(board, tracker)
    new_copy = public(new_board, new_tracker)
    if argv[0] == "check":
        # Not the stored counts: they may be behind, see below.
        if (new_copy, new_tracker) != (count_open(copy), tracker):
            sys.exit("The roadmap board and the tracker differ. Run: python3 tool/roadmap.py sync")
        return
    if not vault:
        # A pull request leaves the counts alone: every one that closes a task
        # would change the same line, and conflict with the others. The Mac's
        # sync job (roadmap_sync.py) writes them.
        new_copy = keep_counts(new_copy, copy)
    if vault and new_board != board:
        vault_files.write_text(vault, helper_name.like(page, new_board))
    vault_files.write_text(TRACKER, new_tracker)
    vault_files.write_text(COPY, new_copy)
    print(f"open tasks: {sum(1 for i in tracker_items(new_tracker).values() if not i[2])}")
    for tid, text in unknown:
        print(f"needs a tracker id: {text} ({tid})")
    for tid, text in unplanned(new_board):
        print(f"left Ideas, needs a goal tag on the board: {text} ({tid})")


if __name__ == "__main__":
    main(sys.argv[1:])
