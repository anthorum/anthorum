#!/usr/bin/env python3
"""Keep the roadmap board and the tracker the same list.

The owner's vault board "Anthorum roadmap board" is the one list of planned
work. docs/plans/activity-plan.md holds the technical detail of the same items
under the same ids, and docs/roadmap/anthorum-roadmap-board.typ is the public
copy of the board (the website reads it).

    python3 tool/roadmap.py sync                 # repo only
    python3 tool/roadmap.py sync BOARD_NOTE.typ  # with the vault note, rewritten in place
    python3 tool/roadmap.py check [--base REF]   # CI: anything left to sync? An eleventh task in Next? Work whose task says nothing?
    python3 tool/roadmap.py next [BOARD_NOTE.typ]                 # the plan: Now, Next, how many in Later
    python3 tool/roadmap.py status [BOARD_NOTE.typ]               # the same as a table for the owner
    python3 tool/roadmap.py later [GOAL] [BOARD_NOTE.typ]         # every task in Later, by goal
    python3 tool/roadmap.py move ID now|next|later                # puts a task in another list
    python3 tool/roadmap.py show ID [BOARD_NOTE.typ]              # one task and its section
    python3 tool/roadmap.py merged                # open tasks whose id is on merged work

`next`, `status`, `later`, `show` and `merged` only read. Use them instead of reading the tracker whole.

The board decides the title, goal, column, dates and order. An item closed on
either side is closed on both, and an open tracker item that the board lacks is
added to it. A board task without a tracker id stays in the vault: it is listed
so somebody gives it one, unless it is tagged `private`.

Every open task is in one of three lists, its `column` on the board. Now is
what is being built, Next holds at most ten tasks, Later is everything else and
is read only when Now is empty. The owner may put an eleventh in Next on the
board: that syncs, with a hint. A pull request of a session may not. A new task starts in Later. A task whose status
is `doing` is in Now. Goals (G1..) are a tag, they choose nothing.

What the owner raises without asking for it now is an idea: tag `idea`, in
Later. Nobody works on it until somebody moves it to Next or Now.

A task that is built, but waits for a check, says so at the end of its line in
the tracker: `(2026-12-30: built in PR 1; left: a try on a phone)`, or `partly
built in PR 1; left: ...`. `next`, `later`, `status` and `show` then say it too,
so nobody builds it twice, and `sync` writes it into the task's own field `left`
on the board, where agents see it with every open task. `check --base` stops a change whose commit titles
name an open task and leave its line as it was. `pr_notes.py` asks the same of
a change that names no task but touches half of the files an open task lists.

`merged` names, it does not tick: a merged change can be one part of a task, or
wait for a check on a device. Read `show ID`, then close the task or say in its
line what is left.
"""
import os
import re
import subprocess
import sys
import textwrap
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
LISTS = ("now", "next", "later")  # the board column of an open task
MOST_NEXT = 10
VAULT_BRANCH = "roadmap/vault-sync"  # the owner's own changes, sent by roadmap_sync.py
PARKED_TITLES = {"later": "Parked", "idea": "Ideas"}
ENDED = ("done", "cancelled")
# The sync carries tasks, not the words around them, so both boards get these from here.
OLD_INTRO = ("Ideas holds what came up and is not planned yet: nobody works on it until a planning session gives it a "
             "goal, links it to a feature or drops it. Add a task here, or move, rename, finish or cancel one, and the "
             "technical plan in the repository follows. On the board, To do holds the goals of now (G1 to G3) and "
             "Backlog holds the rest.")
INTRO = ("Ideas holds what came up and is not planned yet. Add a task here, or move, rename, finish or cancel one, and "
         "the technical plan in the repository follows. On the board every open task is in one of three columns: Now is "
         "what is being built, Next holds at most ten tasks, Later is everything else.")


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


def with_column(block, column):
    """The task in this column; its other own fields stay."""
    if column_of(block):
        return re.sub(r'\bcolumn: "[^"]*"', f'column: "{column}"', block, count=1)
    block = re.sub(r"^  properties: \(:\),?\n", "", block, flags=re.M)
    if "\n  properties: (" in block:
        return block.replace("\n  properties: (", f'\n  properties: (column: "{column}", ', 1)
    return block.replace("\n)", f'\n  properties: (column: "{column}"),\n)', 1)


def list_of(block):
    """Now, next or later for an open task, None for an ended one."""
    status = status_of(block)
    if status in ENDED:
        return None
    if status == "doing":
        return "now"
    return column_of(block) if column_of(block) in LISTS else "later"


def in_lists(board):
    """List name -> the ids of its open tasks, in the board's order; no goals and nothing private."""
    out = {name: [] for name in LISTS}
    for tid, block in board_tasks(board).items():
        if list_of(block) and not is_goal(tid) and "private" not in tags(block):
            out[list_of(block)].append(tid)
    return out


def too_many(board):
    """What to say when Next is over its limit, else None."""
    ids = in_lists(board)["next"]
    if len(ids) > MOST_NEXT:
        return f"Next has {len(ids)}, at most {MOST_NEXT}: move {len(ids) - MOST_NEXT} to Later"
    return None


def over_limit(base, board, branch=""):
    """The hint when this change, not the owner's board, made Next too long."""
    if branch == VAULT_BRANCH or len(in_lists(board)["next"]) <= len(in_lists(base)["next"]):
        return None
    return too_many(board)


def tracker_items(text):
    """Line number -> (id, goal, closed, words) of every item that has an id."""
    items = {}
    for n, line in enumerate(text.split("\n")):
        m = ITEM.match(line)
        if m and is_id(m[5]):
            items[n] = (m[5], (m[4] or "").lower() or None, m[2] == "x", m[6].strip())
    return items


BUILT = re.compile(r"\((?:\d{4}-\d\d-\d\d: )?(partly )?built\b[^()]*\bleft: (.+)\)\s*$", re.I)


def built(tracker):
    """Open id -> (all of it is built, what is left), from the end of its line: `(DATE: built in PR 1; left: ...)`."""
    found = {}
    for tid, _, closed, words in tracker_items(tracker).values():
        if not closed and (m := BUILT.search(words)):
            found[tid] = (not m[1], m[2])
    return found


def built_note(state):
    """What a list says behind the title of a task that is in the app already."""
    return f"  [{'BUILT' if state[0] else 'partly built'}, left: {textwrap.shorten(state[1], 90, placeholder='...')}]" if state else ""


LEFT = re.compile(r'(?<=[(,])\s*left: "(?:[^"\\]|\\.)*",?')


def with_left(block, words):
    """The task with its own field `left`, which agents see with every open task; without it when `words` is None."""
    at = block.find("\n  properties: (")
    head, own = (block[:at], block[at:]) if at >= 0 else (block, "")
    old = LEFT.search(own)
    if words is None:
        if old:
            own = LEFT.sub("", own, count=1)
            own = re.sub(r"^\n  properties: \(\s*\),?(?=\n)", "", own)
            own = re.sub(r"^(\n  properties: \()\s+(?=\S)", r"\1", own)
        return head + own
    value = f'left: "{quote(words)}"'
    if old:
        return head + own[:old.start()] + re.match(r"\s*", old[0])[0] + value + ("," if old[0].endswith(",") else "") + own[old.end():]
    if own:
        return head + own.replace("\n  properties: (", f"\n  properties: ({value}, ", 1)
    block = re.sub(r"^  properties: \(:\),?\n", "", block, flags=re.M)
    return block.replace("\n)", f"\n  properties: ({value}),\n)", 1)


def left_words(state):
    """What the board says of `built`: the tracker's own words."""
    return f"{'built' if state[0] else 'partly built'}; left: {state[1]}" if state else None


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


def new_task(tid, goal, title, column="later"):
    return (f'#tylog.task(\n  id: "{tid}",\n  text: "{quote(title)}",\n  status: "todo",\n'
            f'  tags: ("{goal}",),\n  properties: (column: "{column}"),\n)\n')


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

    board = cut_titles(board.replace(OLD_INTRO, INTRO), opened)
    blocks = {field(m[0], "id"): m[0] for m in TASK.finditer(board)}
    unknown, done_part = [], built(tracker)
    for tid, block in blocks.items():
        # A task without a tracker id stays where the owner put it, until it gets one.
        known = tid in opened or is_goal(tid) or "private" in tags(block)
        if known and status_of(block) == "todo" and column_of(block) not in LISTS:
            moved = with_column(block, "later")
            board = board.replace(block, moved, 1)
            block = moved
        ended = status_of(block) in ("done", "cancelled")
        # The tracker's words win. Without them an agent's own `left` stays on the vault board.
        if tid in done_part and not ended:
            said = with_left(block, left_words(done_part[tid]))
            board = board.replace(block, said, 1)
            block = said
        elif ended or tid in closed:
            said = with_left(block, None)
            board = board.replace(block, said, 1)
            block = said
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
            block = with_left(new_task(tid, goal, short(words)), left_words(done_part.get(tid)))
            board = board[:at].rstrip("\n") + "\n\n" + block + ("\n" + board[at:] if board[at:] else "")
    return count_open(board), "\n".join(lines), unknown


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
    done_part = built(tracker)

    def keep(m):
        tid = field(m[0], "id")
        if not (is_goal(tid) or tid in known) or "private" in tags(m[0]):
            return ""
        # Only what the public tracker says: an agent's own words stay in the vault.
        return with_left(m[0], left_words(done_part.get(tid)) if status_of(m[0]) not in ENDED else None)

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


def waits_for(blocks, tid):
    return [d for d in dependencies(blocks[tid]) if d in blocks and status_of(blocks[d]) not in ENDED]


def line_of(blocks, tid):
    block, first = blocks[tid], waits_for(blocks, tid)
    when = f"  {dates(block)}" if dates(block) != "-" else ""
    return f"{tid}{when}  {field(block, 'text')}" + (f"  (after {', '.join(first)})" if first else "")


def plan(board, tracker=""):
    """The whole plan on one screen: Now, Next and how much is in Later."""
    blocks, lists, done = board_tasks(board), in_lists(board), built(tracker)
    out = []
    for name in ("now", "next"):
        out += [f"{name.capitalize()} ({len(lists[name])})",
                *(f"  {line_of(blocks, t)}{built_note(done.get(t))}" for t in lists[name])]
    if hint := too_many(board):
        out.append(hint)
    out.append(f"Later ({len(lists['later'])}): python3 tool/roadmap.py later")
    return "\n".join(out)


def brief_title(text, most=50):
    """The first words of a title, for a table cell."""
    text = re.split(r"[,;:(]", text)[0].strip().replace("|", "/")
    return text if len(text) <= most else text[:most].rsplit(" ", 1)[0] + "..."


def waiting_checks(board, tracker=""):
    """The open tasks that are built and only wait for a check, Now first: they go before a new version (WT.11)."""
    lists, state = in_lists(board), built(tracker)
    return [t for name in ("now", "next", "later") for t in lists[name] if state.get(t, (False,))[0]]


def status_table(board, tracker=""):
    """The plan for the owner: three rows."""
    blocks, lists = board_tasks(board), in_lists(board)
    out = ["| List | Tasks | What |", "|---|---|---|"]
    if waiting := waiting_checks(board, tracker):
        out.append(f"| **Built, waits for a check** | {len(waiting)} | Try these on a device before a new version: {', '.join(waiting[:8])}{', ...' if len(waiting) > 8 else ''} |")
    for name in ("now", "next"):
        titles = "; ".join(brief_title(field(blocks[t], "text")) for t in lists[name])
        out.append(f"| **{name.capitalize()}** | {len(lists[name])} | {titles or 'Nothing'} |")
    ready = sum(1 for t in lists["later"] if built(tracker).get(t, (False,))[0])
    out.append(f"| **Later** | {len(lists['later'])} | Everything else{f'; {ready} are built and wait for a check' if ready else ''} |")
    if hint := too_many(board):
        out += ["", hint]
    return "\n".join(out)


def later(board, goal=None, tracker=""):
    """Every task in Later under its goal, or those of one goal. What is built already stands apart, at the top."""
    blocks, groups, done = board_tasks(board), {}, built(tracker)
    ready = []
    for tid in in_lists(board)["later"]:
        if done.get(tid, (False,))[0] and goal in (None, goal_of(blocks[tid])):
            ready.append(tid)
            continue
        groups.setdefault(goal_of(blocks[tid]) or "no goal", []).append(tid)
    if goal and goal.lower() not in groups and not ready:
        sys.exit(f"Nothing in Later for {goal}. There is: {', '.join(groups) or 'nothing'}")
    out = []
    if ready:
        out += [f"Built already, only a check is left ({len(ready)}): do not build these again",
                *(f"  {line_of(blocks, t)}{built_note(done[t])}" for t in ready), ""]
    for name, ids in groups.items():
        if goal and name != goal.lower():
            continue
        title = field(blocks[name], "text") if name in blocks else PARKED_TITLES.get(name, name)
        out += [f"{title} ({len(ids)})", *(f"  {line_of(blocks, t)}{built_note(done.get(t))}" for t in ids), ""]
    return "\n".join(out).rstrip("\n") or "Nothing in Later."


def move(board, tid, to):
    """The board with one open task in another list."""
    blocks = board_tasks(board)
    key = next((t for t in blocks if t.lower() == tid.lower()), None)
    if key is None or is_goal(key):
        sys.exit(f"No such task on the board: {tid}")
    if to not in LISTS:
        sys.exit(f"No such list: {to}. There is: {', '.join(LISTS)}")
    if list_of(blocks[key]) is None:
        sys.exit(f"{key} is {status_of(blocks[key])}")
    block = blocks[key] if status_of(blocks[key]) == "todo" else with_status(blocks[key], "todo")
    return board.replace(blocks[key], with_column(block, to), 1)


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
                f"list: {list_of(block) or '-'}", f"goal: {goal_of(block) or '-'}", f"dates: {dates(block)}", f"dependencies: {deps or '-'}"]
        out += [f"{name}: {prop(block, name)}" for name in ("done-when", "files") if prop(block, name)]
    if state := built(tracker).get(key or tid):
        out.append(f"{'built' if state[0] else 'partly built'}: only this is left: {state[1]}")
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


def unsaid(old, new, commits):
    """Open tasks that this change's work names in a title, while their line in the tracker stays as it was."""
    before = {tid: words for tid, _, closed, words in tracker_items(old).values() if not closed}
    now = {tid: words for tid, _, closed, words in tracker_items(new).values() if not closed}
    return [tid for tid in merged(new, commits)[0] if before.get(tid) == now[tid]]


PATH_IN_TEXT = re.compile(r"(?<![\w/.-])[\w.-]+(?:/[\w.-]+)+\.\w+")


def beside(old, new, changed):
    """Open tasks that this change may have built without a word: it touches half or more of the files the task
    lists, and the task's line in the tracker stays as it was. A task that says it is built is left out."""
    before = {tid: words for tid, _, closed, words in tracker_items(old).values() if not closed}
    done, out = built(new), []
    for tid, _, closed, words in tracker_items(new).values():
        files = {p for p in PATH_IN_TEXT.findall(words) if is_code(p)}
        if (not closed and before.get(tid) == words and not done.get(tid, (False,))[0]
                and files and 2 * len(files & set(changed)) >= len(files)):
            out.append(tid)
    return out


def is_code(path):
    """Code of the app: not a test, a tool, a plan or a workflow."""
    return path.startswith(("lib/", "packages/", "android/", "ios/", "macos/", "linux/", "windows/")) and not (
        path.endswith(".md") or re.search(r"(^|/)(test|tests|integration_test)/", path))


def branch_commits(base):
    """The commits of a branch since [base], without the merges."""
    log = subprocess.run(["git", "log", "--no-merges", "--name-only", "--format=%x00%h%x1f%cs%x1f%B%x1f",
                          f"{base}..HEAD"], cwd=ROOT, check=True, capture_output=True, encoding="utf-8",
                         errors="replace").stdout
    for record in log.split("\0")[1:]:
        commit, date, message, files = record.split("\x1f")
        yield commit, date, message, files.split()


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
    """`next`, `status`, `later` and `show`."""
    notes = [w for w in argv[1:] if w.endswith(".typ")]
    words = [w for w in argv[1:] if w not in notes]
    most = 1 if argv[0] in ("later", "show") else 0
    if len(notes) > 1 or len(words) > most or (argv[0] == "show" and not words):
        sys.exit(__doc__)
    board = helper_name.old_names(Path(notes[0] if notes else COPY).read_text(encoding="utf-8"))
    tracker = TRACKER.read_text(encoding="utf-8")
    if argv[0] == "next":
        print(plan(board, tracker))
    elif argv[0] == "status":
        print(status_table(board, tracker))
    elif argv[0] == "later":
        print(later(board, words[0].lower() if words else None, tracker))
    else:
        print(show(board, tracker, words[0]))


def main(argv):
    if argv == ["merged"]:
        return print(merged_report(TRACKER.read_text(encoding="utf-8"), history()))
    if argv and argv[0] in ("next", "status", "later", "show"):
        return read(argv)
    if argv and argv[0] == "move" and len(argv) == 3:
        board = move(COPY.read_text(encoding="utf-8"), argv[1], argv[2].lower())
        if argv[2].lower() == "next" and (full := too_many(board)):
            sys.exit(full)
        vault_files.write_text(COPY, board)
        return print(plan(board))
    if not argv or argv[0] not in ("sync", "check"):
        sys.exit(__doc__)
    base = argv[2] if argv[:2] == ["check", "--base"] and len(argv) == 3 else None
    tracker, copy = TRACKER.read_text(encoding="utf-8"), COPY.read_text(encoding="utf-8")
    bad = problems(tracker)
    if bad:
        sys.exit("Fix docs/plans/activity-plan.md first:\n" + "\n".join(bad))
    vault = Path(argv[1]) if len(argv) > 1 and not base else None
    page = vault.read_text(encoding="utf-8") if vault else copy
    board = helper_name.old_names(page)
    new_board, new_tracker, unknown = merge(board, tracker)
    new_copy = public(new_board, new_tracker)
    if hint := too_many(new_copy):
        print(hint)
    if argv[0] == "check":
        # Not the stored counts: they may be behind, see below.
        if (new_copy, new_tracker) != (count_open(copy), tracker):
            sys.exit("The roadmap board and the tracker differ. Run: python3 tool/roadmap.py sync")
        if base:
            old = subprocess.run(["git", "show", f"{base}:{COPY.relative_to(ROOT).as_posix()}"], cwd=ROOT, check=True,
                                 capture_output=True, encoding="utf-8").stdout
            if over_limit(old, copy, os.environ.get("GITHUB_HEAD_REF", "")):
                sys.exit("This change puts more tasks in Next than it holds. "
                         "Move one: python3 tool/roadmap.py move ID later")
            old = subprocess.run(["git", "show", f"{base}:{TRACKER.relative_to(ROOT).as_posix()}"], cwd=ROOT,
                                 check=True, capture_output=True, encoding="utf-8").stdout
            if silent := unsaid(old, tracker, branch_commits(base)):
                sys.exit(f"This change names {', '.join(silent)} in a commit title, but the plan does not say so. In "
                         "docs/plans/activity-plan.md tick the task, or end its line with what is left:\n"
                         "  (2026-12-30: built in PR 1; left: a try on a phone)\n"
                         "  (2026-12-30: partly built in PR 1; left: the second screen)\n"
                         "Then: python3 tool/roadmap.py sync")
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


if __name__ == "__main__":
    main(sys.argv[1:])
