import pytest

import roadmap

TRACKER = """- [x] A.1 done here
- [ ] `G1` A.2 open: with detail
- [ ] `later` A.3 parked
- [ ] `G2` A.4 new item. More words
"""


def board(*tasks):
    return "= Board\n\n== Goals\n\n" + "\n".join(tasks) + "\n== G1 One\n\n== G2 Two\n\n== Later\n"


def task(tid, tag, status="todo"):
    return roadmap.new_task(tid, tag, f"Title {tid}").replace('"todo"', f'"{status}"')


def goal(tid, status):
    return f'#tylog.task(\n  id: "{tid}",\n  text: "Goal",\n  status: "{status}",\n  properties: (open-items: "9"),\n)\n'


def statuses(text):
    return {roadmap.field(m[0], "id"): roadmap.status_of(m[0]) for m in roadmap.TASK.finditer(text)}


def test_repo_board_and_tracker_are_the_same_list():
    roadmap.main(["check"])


def test_check_ignores_a_stale_count_but_not_a_missed_task(tmp_path, monkeypatch):
    copy, notes = tmp_path / "board.typ", tmp_path / "plan.md"
    monkeypatch.setattr(roadmap, "COPY", copy)
    monkeypatch.setattr(roadmap, "TRACKER", notes)
    new, tracker, _ = roadmap.merge(board(goal("g1", "doing"), goal("g2", "todo")), TRACKER)
    synced = roadmap.public(new, tracker)
    notes.write_text(tracker)
    stale = synced.replace('open-items: "1"', 'open-items: "2"')
    assert stale != synced
    copy.write_text(stale)
    roadmap.main(["check"])
    roadmap.main(["sync"])
    assert copy.read_text() == stale, "a pull request does not touch the counts"
    note = tmp_path / "note.typ"
    note.write_text(new)
    roadmap.main(["sync", str(note)])
    assert (copy.read_text(), note.read_text()) == (synced, new)
    notes.write_text(tracker.replace("- [ ]", "- [x]", 1))
    with pytest.raises(SystemExit):
        roadmap.main(["check"])


def test_closed_on_either_side_closes_both():
    new, tracker, _ = roadmap.merge(board(task("A.1", "g1"), task("A.2", "g1", "cancelled")), TRACKER)
    assert statuses(new)["A.1"] == "done"
    assert statuses(new)["A.2"] == "cancelled"
    assert "- [x] `G1` A.2 open: with detail" in tracker


def test_new_tracker_item_lands_under_its_goal_and_is_counted():
    new, tracker, _ = roadmap.merge(board(goal("g1", "doing"), goal("g2", "todo")), TRACKER)
    assert tracker == TRACKER
    assert new.index("== G1") < new.index('"A.2"') < new.index("== G2") < new.index('"A.4"') < new.index("== Later")
    assert 'text: "new item"' in new and 'text: "open: with detail"' in new
    assert all(roadmap.list_of(roadmap.board_tasks(new)[t]) == "later" for t in ("A.2", "A.3", "A.4"))
    assert new.count('open-items: "1"') == 2
    assert roadmap.merge(new, tracker)[:2] == (new, tracker)


def test_a_title_with_a_colon_stays_whole():
    tracker = ("- [ ] `G1` A.5 Nobody loses this: the app shell (audit); done-when: x\n"
               "- [ ] `G1` A.6 Nobody loses this: the tools\n- [ ] `G1` A.7 Alone: kept as the owner sees it\n")
    old = board(goal("g1", "doing"), task("A.5", "g1").replace("Title A.5", "Nobody loses this"),
                task("A.6", "g1").replace("Title A.6", "Nobody loses this"), task("A.7", "g1").replace("Title A.7", "Alone"))
    new, same, _ = roadmap.merge(old, tracker)
    assert 'text: "Nobody loses this: the app shell (audit)"' in new and 'text: "Nobody loses this: the tools"' in new
    assert 'text: "Alone"' in new
    assert roadmap.merge(new, same)[:2] == (new, same)
    fresh, _, _ = roadmap.merge(board(goal("g1", "doing")), tracker)
    assert 'text: "Nobody loses this: the tools"' in fresh and 'text: "Alone: kept as the owner sees it"' in fresh


def test_the_board_decides_the_goal():
    _, tracker, _ = roadmap.merge(board(task("A.3", "g2")), TRACKER)
    assert "- [ ] `G2` A.3 parked" in tracker


def test_tasks_without_an_id_are_reported_and_stay_private():
    secret = task("pv-1", "g1").replace('("g1",)', '("g1", "private")')
    new, tracker, unknown = roadmap.merge(board(task("20261222-idea", "g1"), secret), TRACKER)
    assert unknown == [("20261222-idea", "Title 20261222-idea")]
    copy = roadmap.public(new, tracker)
    assert "20261222-idea" in new and "20261222-idea" not in copy
    assert "pv-1" in new and "pv-1" not in copy


def test_tracker_problems_are_named():
    bad = roadmap.problems("- [ ] `G1` A.1 x\n- [ ] `G1` A.1 y\n- [ ] A.2 z\n- [ ] `G1` no id\n")
    assert len(bad) == 3


def test_an_open_task_is_always_in_one_list():
    text = board(
        goal("g1", "todo"), task("A.2", "g1").replace('"later"', '"backlog"'),
        task("A.3", "later").replace('  properties: (column: "later"),\n', '  properties: (\n    "done-when": "x",\n  ),\n'),
        task("A.4", "g2").replace('(column: "later")', "(:)"), task("pv-1", "private").replace('"later"', '"ideas"'),
        task("20261222-new", "g1").replace('  properties: (column: "later"),\n', ""),
    )
    new, tracker, _ = roadmap.merge(text, TRACKER)
    blocks = roadmap.board_tasks(new)
    assert {t: roadmap.column_of(blocks[t]) for t in blocks} == {
        "g1": "later", "A.2": "later", "A.3": "later", "A.4": "later", "pv-1": "later", "20261222-new": None}
    assert roadmap.prop(blocks["A.3"], '"done-when"') == "x"
    assert roadmap.merge(new, tracker)[:2] == (new, tracker)
    assert roadmap.in_lists(new) == {"now": [], "next": [], "later": ["A.2", "A.3", "A.4", "20261222-new"]}


def test_an_idea_waits_in_later_and_keeps_its_tag():
    tracker = "- [ ] `idea` ID.1 think about it: details\n"
    empty = "= Board\n\n== Ideas\n\n== Goals\n" + goal("g1", "todo") + "\n== G1 One\n\n== Later\n"
    new, same, _ = roadmap.merge(empty, tracker)
    assert same == tracker
    assert new.index("== Ideas") < new.index('"ID.1"') < new.index("== Goals")
    assert roadmap.in_lists(new)["later"] == ["ID.1"]
    planned, tracker, _ = roadmap.merge(new.replace('("idea",)', '("g1",)'), tracker)
    assert "- [ ] `G1` ID.1 think about it: details" in tracker


def work(tid, goal="g1", status="todo", deps=None, start=None, due=None, extra=(), more=""):
    """A board task with what `next` and `show` read."""
    lines = [f'id: "{tid}"', f'text: "Title {tid}"', f'status: "{status}"']
    lines += [f'{name}: "{value}"' for name, value in (("scheduled", start), ("due", due)) if value]
    if deps is not None:
        lines.append(f"dependencies: ({deps})")
    lines.append("tags: (" + "".join(f'"{t}",' for t in (goal, *extra)) + ")")
    if more:
        lines.append(f"properties: ({more})")
    return "#tylog.task(\n" + "".join(f"  {line},\n" for line in lines) + ")\n"


def test_next_prints_the_lists_and_only_counts_later():
    text = board(
        goal("g1", "todo"), work("A.1", more='column: "now"'), work("A.2", status="doing"),
        work("A.3", status="done", more='column: "next"'),
        work("B.1", deps='"A.1", "A.3", "gone-9"', due="2027-01-05", more='column: "next"'),
        work("C.1", goal="later"), work("C.2", goal="idea", more='column: "later"'),
        work("C.3", extra=("private",), more='column: "next"'),
    )
    assert roadmap.plan(text) == (
        "Now (2)\n  A.1  Title A.1\n  A.2  Title A.2\nNext (1)\n  B.1  ..2027-01-05  Title B.1  (after A.1)\n"
        "Later (2): python3 tool/roadmap.py later")
    assert roadmap.status_table(text).split("\n")[2:] == [
        "| **Now** | 2 | Title A.1; Title A.2 |", "| **Next** | 1 | Title B.1 |", "| **Later** | 2 | Everything else |"]
    assert roadmap.later(text) == "Parked (1)\n  C.1  Title C.1\n\nIdeas (1)\n  C.2  Title C.2"
    assert roadmap.later(text, "idea") == "Ideas (1)\n  C.2  Title C.2"
    with pytest.raises(SystemExit, match="Nothing in Later for G7"):
        roadmap.later(text, "G7")


def test_move_changes_one_task_and_next_holds_ten(tmp_path, monkeypatch, capsys):
    text = board(work("A.1", status="doing", more='files: ("x.py",)'), work("A.2", status="done"), goal("g1", "todo"))
    moved = roadmap.move(text, "a.1", "next")
    block = roadmap.board_tasks(moved)["A.1"]
    assert roadmap.list_of(block) == "next" and roadmap.prop(block, "files") == "x.py"
    for tid, to in (("A.2", "now"), ("g1", "now"), ("Z.1", "now"), ("A.1", "soon")):
        with pytest.raises(SystemExit):
            roadmap.move(text, tid, to)

    copy, notes = tmp_path / "board.typ", tmp_path / "plan.md"
    monkeypatch.setattr(roadmap, "COPY", copy)
    monkeypatch.setattr(roadmap, "TRACKER", notes)
    notes.write_text("".join(f"- [ ] `G1` A.{n} task\n" for n in range(11)))
    ten = board(*(work(f"A.{n}", more=f'column: "{"next" if n < 10 else "later"}"') for n in range(11)))
    copy.write_text(roadmap.public(ten, notes.read_text()))
    roadmap.main(["check"])
    before = copy.read_text()
    with pytest.raises(SystemExit, match="Next has 11, at most 10"):
        roadmap.main(["move", "A.10", "next"])
    assert copy.read_text() == before
    copy.write_text(roadmap.move(before, "A.10", "next"))
    eleven = copy.read_text()
    roadmap.main(["check"])
    hint = "Next has 11, at most 10: move 1 to Later"
    assert capsys.readouterr().out == hint + "\n"
    assert hint in roadmap.plan(eleven) and roadmap.status_table(eleven).endswith("\n\n" + hint)
    # A session's change fails; the owner's board and a change that adds nothing do not.
    assert roadmap.over_limit(before, eleven, "claude/x") == hint
    assert roadmap.over_limit(before, eleven, "roadmap/vault-sync") is None
    assert roadmap.over_limit(eleven, eleven, "claude/x") is None
    roadmap.main(["move", "A.3", "later"])
    capsys.readouterr()
    copy.write_text(before)
    roadmap.main(["move", "A.10", "now"])
    roadmap.main(["check"])
    assert capsys.readouterr().out.startswith("Now (1)\n  A.10")


NOTES = """## Old

- [x] B.9 elsewhere

## Work (W) (2026-12-22)

Intro first.

Intro second.

- [ ] `G1` A.1 neighbour
- [ ] `G1` A.2 the item
  its sub-line

  - [ ] `G1` A.2.1 sub-item

- [ ] `G1` A.3 other neighbour

## Next
"""


def test_show_prints_one_task_with_its_section_only():
    text = board(goal("g1", "todo"), work("A.1"), work("A.2", deps='"A.1", "gone-9"', due="2027-01-05",
                                               more='done-when: "a \\"b\\" passes", files: ("x.py", "y.py")'))
    out = roadmap.show(text, NOTES, "a.2")
    for line in ("A.2  Title A.2", "status: todo", "goal: g1", "dates: ..2027-01-05",
                 "dependencies: A.1 (todo), gone-9 (unknown)", 'done-when: a "b" passes', "files: x.py, y.py",
                 "## Work (W) (2026-12-22)", "Intro first.", "Intro second.", "  its sub-line", "A.2.1 sub-item"):
        assert line in out
    assert "neighbour" not in out and "## Next" not in out and "## Old" not in out
    bare = roadmap.show(text, NOTES, "A.1")
    assert "done-when" not in bare and "files" not in bare and "dependencies: -" in bare
    assert "Not on the board." in roadmap.show(text, NOTES, "B.9")
    assert "Not in the tracker." in roadmap.show(text, "", "A.1")
    with pytest.raises(SystemExit, match="Unknown task id: Z.9"):
        roadmap.show(text, NOTES, "Z.9")


def test_next_and_show_read_a_board_note_and_write_nothing(tmp_path, capsys):
    note = tmp_path / "note.typ"
    note.write_text(board(work("Z.1", more='column: "now"'), work("Z.2")), encoding="utf-8")
    before = [p.read_bytes() for p in (roadmap.TRACKER, roadmap.COPY, note)]
    roadmap.main(["next", str(note)])
    assert capsys.readouterr().out == "Now (1)\n  Z.1  Title Z.1\nNext (0)\nLater (1): python3 tool/roadmap.py later\n"
    roadmap.main(["show", "z.2", str(note)])
    assert "Z.2  Title Z.2" in capsys.readouterr().out
    assert [p.read_bytes() for p in (roadmap.TRACKER, roadmap.COPY, note)] == before


def commit(message, *files, date="2026-12-10"):
    return ("abc1234", date, message, list(files))


def test_merged_names_open_tasks_and_closes_nothing():
    titled, mentioned = roadmap.merged(TRACKER, [
        commit("Second part (A.2)", "lib/a.dart", date="2026-12-11"),
        commit("Two things (A.1, A.2)\n\nLeft for later: A.4", "lib/a.dart", "docs/plan.md"),
        commit("Merge pull request #7 from x/y\n\nParked thing (A.3)", "tool/a.py"),
    ])
    assert {tid: len(at) for tid, at in titled.items()} == {"A.2": 2, "A.3": 1}  # A.1 is closed
    assert titled["A.2"][0][1] == "2026-12-11"
    assert titled["A.3"][0][2] == "Parked thing (A.3)"
    assert list(mentioned) == ["A.4"]


def test_merged_skips_plans_and_ids_that_only_look_alike():
    assert roadmap.merged(TRACKER, [
        commit("Plan: A.2", "docs/plans/activity-plan.md", "CHANGELOG.md"),
        commit("A.2b and A.2.1 and BA.2", "lib/a.dart"),
    ]) == ({}, {})


BUILT = """
- [ ] `G1` B.1 Tap a PDF (files: a.dart) (2026-12-28: built in PR 802; left: a tap in mail (Gmail), Telegram)
- [ ] `G1` B.2 Two screens (partly built in PR 7; left: the second screen)
- [ ] `G1` B.3 Not started; what is left: everything
- [x] `G1` B.4 Closed (built in PR 1; left: nothing)
"""


def test_a_built_task_says_so_in_every_list():
    assert roadmap.built(BUILT) == {"B.1": (True, "a tap in mail (Gmail), Telegram"), "B.2": (False, "the second screen")}
    board = "== G1\n\n" + "".join(roadmap.new_task(t, "g1", t + " title") for t in ("B.1", "B.2", "B.3"))
    text = roadmap.later(board, None, BUILT)
    ready, rest = text.split("\n\n")
    assert "do not build these again" in ready and "B.1" in ready and "B.2" not in ready
    assert "partly built, left: the second screen" in rest and "B.1" not in rest
    assert "B.1" in roadmap.later(board, "g1", BUILT)
    assert "1 are built and wait for a check" in roadmap.status_table(board, BUILT)
    assert roadmap.waiting_checks(board, BUILT) == ["B.1"]
    assert roadmap.status_table(board, BUILT).split("\n")[2].startswith("| **Built, waits for a check** | 1 | Try these on a device before a new version: B.1 |")
    assert "[BUILT, left: a tap in mail" in roadmap.plan(roadmap.move(board, "B.1", "next"), BUILT)
    assert "only this is left: a tap in mail (Gmail), Telegram" in roadmap.show(board, BUILT, "B.1")


def test_work_on_an_open_task_must_change_its_line():
    work = [commit("Second part (A.2)", "lib/a.dart")]
    assert roadmap.unsaid(TRACKER, TRACKER, work) == ["A.2"]
    line = next(w for w in TRACKER.split("\n") if " A.2 " in w)
    assert roadmap.unsaid(TRACKER, TRACKER.replace(line, line + " (built in PR 1; left: a try)"), work) == []
    assert roadmap.unsaid(TRACKER, TRACKER.replace(line, line.replace("[ ]", "[x]")), work) == []
    assert roadmap.unsaid(TRACKER.replace(line, ""), TRACKER, work) == []  # a new task in this change
    assert roadmap.unsaid(TRACKER, TRACKER, [commit("Plan A.2", "docs/plans/activity-plan.md")]) == []


def test_a_change_to_the_files_of_an_open_task_is_noticed():
    plan = """
- [ ] `G1` C.1 Quick boards (files: `lib/a.dart`, `packages/x/lib/b.dart`, `test/a_test.dart`)
- [ ] `G1` C.2 Many files (files: lib/a.dart, lib/c.dart, lib/d.dart)
- [ ] `G1` C.3 No files
- [ ] `G1` C.4 In the app (files: lib/a.dart) (built in PR 1; left: a try)
- [ ] `G1` C.5 A tool only (files: tool/a.py)
"""
    assert roadmap.beside(plan, plan, ["lib/a.dart", "tool/a.py", "test/a_test.dart"]) == ["C.1"]
    assert roadmap.beside(plan, plan, ["test/a_test.dart"]) == []
    assert roadmap.beside(plan, plan.replace("Quick boards", "Quick boards, half done"), ["lib/a.dart"]) == []
    assert roadmap.beside("", plan, ["lib/a.dart"]) == []  # planned in this change


def test_what_is_left_is_a_field_that_comes_and_goes():
    plain = roadmap.new_task("B.1", "g1", "A title")
    assert roadmap.with_left(plain, None) == plain
    block = roadmap.with_left(plain, 'a "try", then (more)')
    assert roadmap.prop(block, "left") == 'a "try", then (more)' and roadmap.column_of(block) == "later"
    assert roadmap.prop(roadmap.with_left(block, "b"), "left") == "b"
    assert roadmap.with_left(block, None) == plain
    bare = plain.replace('  properties: (column: "later"),\n', "")
    assert roadmap.with_left(roadmap.with_left(bare, "x"), None) == bare
    last = plain.replace('column: "later"', 'column: "later", left: "x"')
    assert roadmap.prop(roadmap.with_left(last, None), "left") is None
