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
    assert new.count('column: "backlog"') == 2  # not A.2: its goal is being worked on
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


def test_an_idea_waits_in_its_own_column_until_it_gets_a_goal():
    tracker = "- [ ] `idea` ID.1 think about it: details\n"
    empty = "= Board\n\n== Ideas\n\n== Goals\n" + goal("g1", "todo") + "\n== G1 One\n\n== Later\n"
    new, same, _ = roadmap.merge(empty, tracker)
    assert same == tracker
    assert new.index("== Ideas") < new.index('"ID.1"') < new.index("== Goals")
    assert 'column: "ideas"' in new and roadmap.unplanned(new) == []
    assert roadmap.merge(new, same)[:2] == (new, same)

    # Dragged to another column, but nobody said which goal it serves.
    assert roadmap.unplanned(new.replace('"ideas"', '"backlog"')) == [("ID.1", "think about it: details")]

    # Planned: the board gives it a goal, so it leaves the column.
    planned, tracker, _ = roadmap.merge(new.replace('("idea",)', '("g1",)'), tracker)
    assert "- [ ] `G1` ID.1 think about it: details" in tracker
    assert 'column: "backlog"' in planned and "ideas" not in planned
    current = new.replace('"Goal",\n  status: "todo"', '"Goal",\n  status: "doing"')
    current = current.replace('("idea",)', '("g1",)')
    now, _, _ = roadmap.merge(current, tracker)
    assert "column" not in now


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


def head(tid, status="doing", priority="normal"):
    return goal(tid, status).replace("  properties", f'  priority: "{priority}",\n  properties')


def listed(text):
    return [line.split()[0] for line in text.split("\n")[:-1]]


def test_next_lists_only_what_nothing_is_in_front_of():
    text = board(
        head("g1"), head("g2", "todo"),
        work("A.1", deps=""), work("A.2", status="done"), work("A.3", status="cancelled"),
        work("B.1", deps='"A.2", "A.3", "gone-9"'),
        work("B.2", deps='\n    "A.2",\n    "A.1",\n  '),
        work("B.3", deps='"g2"'), work("B.4", deps='"g9"'),
        work("C.1", goal="later"), work("C.2", goal="idea"), work("C.3", extra=("private",)),
        work("C.4", extra=("later",)), work("D.1", goal="g2"), work("campus"),
    )
    out = roadmap.next_tasks(text)
    assert listed(out) == ["A.1", "B.1", "B.4"]
    assert out.split("\n")[0] == "A.1  g1  -  Title A.1"
    assert out.endswith("0 more can start, 2 blocked by open dependencies")
    ended = text.replace(head("g2", "todo"), head("g2", "done"))
    assert "B.3" in listed(roadmap.next_tasks(ended))


def test_next_takes_the_goals_being_worked_on_unless_one_is_named():
    text = board(head("g1"), head("g2", "todo"), work("A.1"), work("D.1", goal="g2"))
    assert listed(roadmap.next_tasks(text)) == ["A.1"]
    assert listed(roadmap.next_tasks(text, "G2")) == ["D.1"]
    for wrong in ("later", "idea", "g7"):
        with pytest.raises(SystemExit, match="No such goal"):
            roadmap.next_tasks(text, wrong)


def test_next_orders_by_doing_date_goal_priority_and_board():
    text = board(
        head("g1"), head("g2", priority="high"),
        work("A.1"), work("A.2", due="2027-01-05"), work("A.3", start="2027-01-02", due="2027-02-01"),
        work("A.4", status="doing"), work("A.5"), work("D.1", goal="g2"),
    )
    out = roadmap.next_tasks(text)
    assert listed(out) == ["A.4", "A.3", "A.2", "D.1", "A.1", "A.5"]
    assert "2027-01-02..2027-02-01" in out
    short = roadmap.next_tasks(text, limit=2)
    assert listed(short) == ["A.4", "A.3"] and "4 more can start" in short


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
    text = board(head("g1"), work("A.1"), work("A.2", deps='"A.1", "gone-9"', due="2027-01-05",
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
    note.write_text(board(head("g1"), work("Z.1"), work("Z.2")), encoding="utf-8")
    before = [p.read_bytes() for p in (roadmap.TRACKER, roadmap.COPY, note)]
    roadmap.main(["next", "g1", "-n", "1", str(note)])
    assert capsys.readouterr().out == "Z.1  g1  -  Title Z.1\n1 more can start, 0 blocked by open dependencies\n"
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
