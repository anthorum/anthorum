#!/usr/bin/env python3
"""Keep the roadmap board and the tracker the same list.

The owner's vault board "Anthorum roadmap board" is the one list of planned
work. docs/plans/activity-plan.md holds the technical detail of the same items
under the same ids, and docs/roadmap/anthorum-roadmap-board.typ is the public
copy of the board (the website reads it).

    python3 tool/roadmap.py sync                 # repo only
    python3 tool/roadmap.py sync BOARD_NOTE.typ  # with the vault note, rewritten in place
    python3 tool/roadmap.py check                # CI: is there anything left to sync?

The board decides the title, goal, column, dates and order. An item closed on
either side is closed on both, and an open tracker item that the board lacks is
added to it. A board task without a tracker id stays in the vault: it is listed
so somebody gives it one, unless it is tagged `private`.

What the owner raises without asking for it now is an idea: tag `idea`, first
column of the board. A planning session gives it a goal tag, links it to a
feature or cancels it; until then nobody works on it.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TRACKER = ROOT / "docs/plans/activity-plan.md"
COPY = ROOT / "docs/roadmap/anthorum-roadmap-board.typ"

ITEM = re.compile(r"^(\s*- \[)([ x])(\] )(?:`(G\d+|later|idea)` )?(\S+)(.*)$")
TASK = re.compile(r"#tylog\.task\((?:.*?)\n\)\n?", re.S)
HEADING = re.compile(r"^== (?:(G\d+)\b|(Later|Ideas)\b)?.*$", re.M)
MILESTONES = {"campus", "msc"}
PARKED = {"later": "later", "idea": "ideas"}  # tag -> heading
IDEAS = "ideas"  # the board column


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
    words = re.split(r"(?<=\w)[.;] |: ", words)[0]
    return words if len(words) <= 110 else words[:107].rsplit(" ", 1)[0] + "..."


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


def main(argv):
    if not argv or argv[0] not in ("sync", "check"):
        sys.exit(__doc__)
    tracker, copy = TRACKER.read_text(encoding="utf-8"), COPY.read_text(encoding="utf-8")
    bad = problems(tracker)
    if bad:
        sys.exit("Fix docs/plans/activity-plan.md first:\n" + "\n".join(bad))
    vault = Path(argv[1]) if len(argv) > 1 else None
    board = vault.read_text(encoding="utf-8") if vault else copy
    new_board, new_tracker, unknown = merge(board, tracker)
    new_copy = public(new_board, new_tracker)
    if argv[0] == "check":
        if (new_copy, new_tracker) != (copy, tracker):
            sys.exit("The roadmap board and the tracker differ. Run: python3 tool/roadmap.py sync")
        return
    if vault and new_board != board:
        vault.write_text(new_board, encoding="utf-8")
    TRACKER.write_text(new_tracker, encoding="utf-8")
    COPY.write_text(new_copy, encoding="utf-8")
    print(f"open tasks: {sum(1 for i in tracker_items(new_tracker).values() if not i[2])}")
    for tid, text in unknown:
        print(f"needs a tracker id: {text} ({tid})")
    for tid, text in unplanned(new_board):
        print(f"left Ideas, needs a goal tag on the board: {text} ({tid})")


if __name__ == "__main__":
    main(sys.argv[1:])
