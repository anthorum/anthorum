"""The plan read beside the code (tool/plan_check.py), without asking an AI."""
import json

import plan_check as p
import release_check
import roadmap

LINE = "- [ ] `G1` AB.{} {}"
TRACKER = "\n".join(["## A part", "", LINE.format(1, "A list with files (files: lib/a.dart)"), LINE.format(2, "Sort the shelf"),
                     LINE.format(3, "Print (2026-12-01: partly built in PR 7; left: the margins)"),
                     LINE.format(4, "Scan (2026-12-01: built in PR 8; left: a try on a phone)")])
COMMITS = [("c3", "2026-12-03", "Books can be sorted", ["lib/shelf.dart"]),
           ("c2", "2026-12-02", "Merge pull request #9 from x\n\nLists\n\nAB.3 too", ["lib/a.dart"]),
           ("c1", "2026-12-01", "Old", ["lib/a.dart"])]


def state(tasks, **near):
    return {t: {"said": p.digest(w), "at": "c1", "near": near.get(t.replace(".", ""), [])} for t, w in tasks.items()}


def since(at):
    return {"c1": {"c2", "c3"}, "c3": set()}.get(at)


def test_only_what_changed_or_has_new_work_near_it_is_read_again():
    tasks = p.open_tasks(TRACKER)
    late, unplaced = p.due(tasks, state(tasks), COMMITS, since)
    assert set(late) == {"AB.1", "AB.3"}  # its file, its id in the text
    assert [c[0] for c in unplaced] == ["c3"]  # shown to a reader with all titles
    late, unplaced = p.due(tasks, state(tasks, AB2=["lib/shelf.dart"]), COMMITS, since)
    assert "AB.2" in late and not unplaced
    was = state(tasks)
    was["AB.4"]["said"] = "else"
    del was["AB.2"]
    was["AB.1"]["at"] = "gone"
    assert {t: w for t, w in p.due(tasks, was, COMMITS, since)[0].items() if t != "AB.3"} == {
        "AB.1": "the commit of the last reading is gone", "AB.2": "never read", "AB.4": "its line changed"}


def test_the_reader_gets_the_work_that_names_touches_or_sounds_like_the_task():
    work = p.work_for(p.open_tasks(TRACKER), COMMITS)
    assert work["AB.1"][0] == "c2 2026-12-02 Lists" and work["AB.3"] == ["c2 2026-12-02 Lists"]


def test_an_answer_without_a_place_or_with_something_private_is_not_taken():
    def one(**more):
        row = {"id": "AB.1", "state": "check", "left": "a try", "near": ["lib/a.dart", "CHANGELOG.md"],
               "proof": ["tool/plan_check.py:1"], **more}
        return p.answers("Here:\n" + json.dumps(row), {"AB.1": ""})
    assert one()["AB.1"] == {"state": "check", "left": "a try", "pr": None, "near": ["lib/a.dart"]}
    assert not one(proof=["lib/nowhere.dart:1"]) and not one(left="") and not one(state="maybe") and not one(id="ZZ.1")
    assert not one(left="ask " + "someone@" + "real-mail.com") and not one(near="lib/a.dart")
    row = {"id": "AB.2", "state": "partly", "left": "Sort the whole shelf", "proof": ["tool/plan_check.py:1"]}
    assert p.answers(json.dumps(row), {"AB.2": "Sort the shelf"})["AB.2"]["state"] == "open"


def test_lines_are_ticked_or_say_what_is_left_and_never_say_less():
    def got(state, left="", pr=None):
        return {"state": state, "left": left, "pr": pr, "near": []}
    new, rows, doubts = p.written(TRACKER, {"AB.1": got("done", pr=9), "AB.2": got("partly", "by year", 999),
                                            "AB.3": got("check", "a real printer", 9), "AB.4": got("open")}, "2026-12-31", {7, 8, 9})
    lines = new.split("\n")[2:]
    assert lines[0].startswith("- [x] ") and "in PR 9" in lines[0]
    assert lines[1].endswith("(2026-12-31: partly built; left: by year)")  # no such pull request
    assert lines[2] == LINE.format(3, "Print (2026-12-31: built in PR 9; left: a real printer)")
    assert lines[3] == TRACKER.split("\n")[5] and doubts == ["AB.4: the line says built, the reader says open"]
    assert len(rows) == 3
    assert roadmap.built(new) == {"AB.2": (False, "by year"), "AB.3": (True, "a real printer"), "AB.4": (True, "a try on a phone")}


def test_both_programs_read_and_the_other_one_reads_a_finished_task_again(monkeypatch, tmp_path):
    asked = []

    def ask(text, first, folder):
        asked.append(first)
        return first, "\n".join(json.dumps({"id": t, "state": "open"}) for t in tasks if f"{t}:" in text)
    monkeypatch.setattr(p, "ask", ask)
    monkeypatch.setattr(p, "BATCH", 2)
    tasks = p.open_tasks(TRACKER)
    found, by = p.read("", tasks, {}, tmp_path, 1)
    assert set(found) == set(tasks) and asked == ["claude", "codex"]
    asked.clear()
    p.read("", {"AB.1": ""}, {}, tmp_path, 1, by)
    assert by["AB.1"] == "claude" and asked == ["codex"]


def test_what_one_program_leaves_out_the_other_one_reads(monkeypatch, tmp_path):
    def ask(text, first, folder):
        return first, json.dumps({"id": "AB.2", "state": "open"}) if first == "codex" else "I could not run a tool."
    monkeypatch.setattr(p, "ask", ask)
    assert p.read("", {"AB.2": ""}, {}, tmp_path, 1)[1] == {"AB.2": "codex"}
    assert p.read("", {"AB.9": ""}, {}, tmp_path, 1) == ({}, {})  # nobody: it stays due


def test_other_words_for_what_is_left_change_a_line_only_after_new_work():
    found = {"AB.3": {"state": "partly", "left": "margins and colours", "pr": None, "near": []}}
    assert p.written(TRACKER, found, "2026-12-31", set())[0] == TRACKER
    assert "left: margins and colours)" in p.written(TRACKER, found, "2026-12-31", set(), {"AB.3"})[0]


def test_a_release_waits_for_a_round_since_the_last_version(monkeypatch, tmp_path):
    git = release_check.git
    old, new = git("rev-parse", "HEAD").strip(), "0" * 40
    (tmp_path / "docs/roadmap").mkdir(parents=True)
    monkeypatch.setattr(release_check, "ROOT", tmp_path)
    assert release_check.plan(old)[0][0] == "plan"  # never read
    (tmp_path / release_check.PLAN).write_text(json.dumps({"round": new}))
    codes = iter([1, 0, 128])  # after the version, at or before it, unknown here
    monkeypatch.setattr(release_check.subprocess, "run", lambda *a, **k: type("R", (), {"returncode": next(codes)}))
    assert not release_check.plan(old) and release_check.plan(old) and release_check.plan(old)
