"""The daily reading of how the parts work together (tool/parts_check.py), without asking an AI."""
import datetime
import json

import pytest

import brief
import parts_check as p
import roadmap_sync
import work_log

DAY = "2027-01-03"
FEATURES = {k: {"name": k.title(), "group": "core", "where": "More", "files": [f"lib/{k}.dart"]} for k in ("list", "page", "sync")}


@pytest.fixture
def repo(tmp_path, monkeypatch):
    import subprocess
    (tmp_path / "lib").mkdir()
    subprocess.run(["git", "init", "-q", str(tmp_path)], check=True)
    (tmp_path / "lib/list.dart").write_text("import 'page.dart';\nconst a = '_system/seen/x';\n")
    (tmp_path / "lib/page.dart").write_text("const b = 1;\n")
    (tmp_path / "lib/sync.dart").write_text("const a = '_system/seen/x';\n")
    monkeypatch.setattr(p.worker, "HOME", tmp_path / "logs")
    return tmp_path


def state(**more):
    return {"parts": {}, "faults": {}, "days": {}, **more}


def fault(**more):
    return {"fault": "The mark is lost", "steps": "Close the app", "harm": "text lost",
            "where": ["lib/list.dart:1", "lib/sync.dart:1"], "secret": False, **more}


def lines(*rows):
    return "\n".join(map(json.dumps, rows))


def reader(first, second=()):
    """Stands for the workers: part -> rows, and the answers of the second reader in order."""
    second, asked = list(second), []

    def ask(texts, folder, jobs, readers=None):
        asked.append(texts)
        if readers is None:
            return {n: ("claude", lines(*first[n])) if n in first else (None, "") for n in texts}
        assert set(readers.values()) == {"claude"}
        return {n: ("codex", lines(second.pop(0))) for n in texts}
    ask.asked = asked
    return ask


def test_a_part_is_a_feature_with_what_it_uses_or_a_folder_with_all_who_name_it(repo):
    found = p.parts(repo, FEATURES)
    assert set(found) == {"list", "_system/seen"}
    assert "`page`): lib/list.dart -> lib/page.dart" in found["list"]["joints"][0]
    assert found["_system/seen"]["files"] == ["lib/list.dart", "lib/sync.dart"]
    before = p.digests(repo, found)
    (repo / "lib/page.dart").write_text("const b = 2;\n")
    after = p.digests(repo, found)
    assert before["list"] != after["list"] and before["_system/seen"] == after["_system/seen"]


def test_new_parts_first_then_changed_ones_and_the_longest_unread_get_half():
    now = {n: "1" for n in "abcdefgh"}
    was = {n: {"day": f"2027-01-0{i}", "said": "0" if n in "efgh" else "1"} for i, n in enumerate("abcdefgh", 1)}
    assert p.choose(now, state(parts=was), 4) == ["e", "f", "a", "b"]
    assert p.choose(now, state(parts=was, faults={"P1": {"part": "h"}}), 3)[0] == "h"
    assert p.choose({**now, "new": "1", "_system/new": "1"}, state(parts=was), 2) == ["_system/new", "new"]


def test_a_fault_needs_both_sides_and_a_reading_to_the_end(repo):
    end = {"read": "list"}
    assert p.answers("no fault found", "list", repo) is None and p.answers(lines(fault(harm="ugly")), "list", repo) is None
    assert len(p.answers(lines(fault()), "list", repo)[0]) == 1  # Codex forgets the last line
    assert p.answers(lines(fault(), end), "list", repo)[0][0]["harm"] == "text lost"
    for bad in (fault(where=["lib/list.dart:1"]), fault(harm="ugly"), fault(where=["lib/list.dart:1", "../x:1"]), fault(fault=3)):
        assert p.answers(lines(bad, end), "list", repo) == ([], {})
    unsaid = fault()
    del unsaid["secret"]
    assert p.answers(lines(unsaid, end), "list", repo)[0][0]["secret"] is True


def test_only_what_a_second_reader_confirms_counts_and_a_repair_is_read_again(repo, monkeypatch):
    monkeypatch.setattr(p, "answers", lambda text, name, real=p.answers: real(text, name, repo))
    found = p.parts(repo, FEATURES)
    now, s = p.digests(repo, found), state()
    ask = reader({"list": [fault(), fault(fault="Not so"), {"read": "list"}]}, [{"n": 1, "true": True}, {"n": 1, "true": False, "why": "a lock"}])
    assert p.read(["list", "_system/seen"], found, now, s, DAY, repo, ask) == (["list"], ["P1"], [])
    assert s["parts"]["list"]["no"] == ["Not so (a lock)"] and "_system/seen" not in s["parts"]
    told = p.brief("list", found["list"], s)
    assert "P1: The mark is lost" in told and "Not so (a lock)" in told
    # The second reader says that it is still there; then that it is gone.
    again = [{"again": "P1", "true": False}, {"read": "list"}]
    assert p.read(["list"], found, now, s, DAY, repo, reader({"list": again}, [{"n": 1, "true": True}]))[2] == []
    assert p.read(["list"], found, now, s, DAY, repo, reader({"list": again}, [{"n": 1, "true": False}]))[2] == ["P1"]
    assert not s["faults"]
    # Nobody judged it: the part stays due.
    assert p.read(["list"], found, now, state(), DAY, repo, reader({"list": [fault(), {"read": "list"}]}, [{"odd": 1}])) == ([], [], [])


def test_one_issue_for_a_day_closed_by_the_reading_after_the_repair():
    opened, closed, shut = [], [], set()
    s = state(faults={"P1": {**fault(), "part": "list"}, "P2": {**fault(secret=True, fault="The key is open"), "part": "list"}})

    def go():
        p.publish(s, DAY, lambda title, text: opened.append((title, text)) or len(opened), lambda n, why: closed.append(n), lambda n: n in shut)
    go()
    go()
    (title, text), = opened
    assert title == f"{brief.PARTS} ({DAY})" and "The mark is lost" in text and "1 more that should not be public" in text
    assert "The key is open" not in text
    del s["faults"]["P1"]
    go()
    assert not closed
    # Somebody closed it, and today's reading still finds the fault: a new one.
    shut.add(1)
    s["faults"]["P2"]["again"] = DAY
    go()
    assert len(opened) == 2 and s["faults"]["P2"]["issue"] == 2 and s["issues"] == [2]
    s["faults"].clear()
    go()
    assert closed == [2] and not s["issues"]


def test_once_a_day_and_a_standstill_is_said():
    s = state()
    assert p.may_start(s, DAY, 9000)
    s["try"] = {"day": DAY, "at": 9000, "count": 1}
    assert not p.may_start(s, DAY, 9900) and p.may_start(s, DAY, 9000 + 3600)
    s["try"]["count"] = p.TRIES
    assert not p.may_start(s, DAY, 99999) and p.may_start(s, "2027-01-04", 99999)
    assert not p.may_start(state(days={DAY: "x"}), DAY, 9000)
    opened, closed = [], []
    s = state(days={"2027-01-01": "x"})
    for day in (DAY, "2027-01-04", "2027-01-05"):
        p.still(s, day, lambda title, text: opened.append(title) or 7, lambda n, why: closed.append(n))
    assert len(opened) == 1 and not closed
    s["days"]["2027-01-06"] = "x"
    p.still(s, "2027-01-06", None, lambda n, why: closed.append(n))
    assert closed == [7]


def test_a_fault_moves_with_its_files_when_its_part_has_another_name():
    s = state(parts={"old": {"day": DAY, "said": "1"}, "list": {"day": DAY, "said": "1"}},
              faults={"P1": {**fault(), "part": "old"}, "P2": {**fault(where=["lib/gone.dart:1", "lib/gone2.dart:1"]), "part": "old"}})
    p.moved(s, {"list": {"files": ["lib/list.dart"]}})
    assert {fid: f["part"] for fid, f in s["faults"].items()} == {"P1": "list"} and not s["parts"]


def test_the_mac_job_starts_it_in_the_night_and_the_days_note_names_it(tmp_path, monkeypatch):
    started = []
    monkeypatch.setattr(roadmap_sync, "JOB", tmp_path)
    monkeypatch.setattr(p, "STATE", tmp_path / "parts.json")
    monkeypatch.setattr(roadmap_sync, "run", lambda *words, cwd=None: "")
    monkeypatch.setattr(roadmap_sync.Path, "home", lambda: tmp_path)
    monkeypatch.setattr(roadmap_sync.subprocess, "Popen", lambda words, **more: started.append((words, more)))
    (tmp_path / ".nvm/versions/node/v9/bin").mkdir(parents=True)
    (tmp_path / ".nvm/versions/node/v9/bin/codex").write_text("")
    assert roadmap_sync.read_parts(datetime.datetime(2027, 1, 3, 3, 59)) == [] and not started
    assert roadmap_sync.read_parts(datetime.datetime(2027, 1, 3, 4, 1)) == ["the reading of the parts started"]
    assert started[0][0][-1] == "daily" and started[0][1]["start_new_session"]
    assert started[0][1]["env"]["PATH"].startswith(f"{tmp_path}/.nvm/versions/node/v9/bin:{tmp_path}/.local/bin:")
    (tmp_path / "parts.json").write_text(json.dumps({"days": {DAY: "12 of 12 parts read"}}))
    assert roadmap_sync.read_parts(datetime.datetime(2027, 1, 3, 5, 0)) == [] and len(started) == 1
    assert work_log.parts_read(tmp_path, DAY) == "12 of 12 parts read" and work_log.parts_read(tmp_path / "none", DAY) == ""
