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


def test_closed_on_either_side_closes_both():
    new, tracker, _ = roadmap.merge(board(task("A.1", "g1"), task("A.2", "g1", "cancelled")), TRACKER)
    assert statuses(new)["A.1"] == "done"
    assert statuses(new)["A.2"] == "cancelled"
    assert "- [x] `G1` A.2 open: with detail" in tracker


def test_new_tracker_item_lands_under_its_goal_and_is_counted():
    new, tracker, _ = roadmap.merge(board(goal("g1", "doing"), goal("g2", "todo")), TRACKER)
    assert tracker == TRACKER
    assert new.index("== G1") < new.index('"A.2"') < new.index("== G2") < new.index('"A.4"') < new.index("== Later")
    assert 'text: "new item"' in new and 'text: "open"' in new
    assert new.count('column: "backlog"') == 2  # not A.2: its goal is being worked on
    assert new.count('open-items: "1"') == 2
    assert roadmap.merge(new, tracker)[:2] == (new, tracker)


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
