import hashlib
import json
import re
import subprocess
from pathlib import Path

import pytest

import roadmap
import roadmap_sync as sync

HEAD = '#import "/_system/tylog.typ" as tylog\n\n#show: tylog.note.with(\n  id: "b",\n)\n\n= Board\n\nThe plan.\n\n'


def task(tid, text, status="todo", tag="g1", **more):
    extra = "".join(f"  {k}: {v},\n" for k, v in more.items())
    return f'#tylog.task(\n  id: "{tid}",\n  text: "{text}",\n  status: "{status}",\n  tags: ("{tag}",),\n{extra})\n'


GOAL = task("g1", "G1 Sync", "doing", "goal", properties='(open-items: "2", exit: "It works")')
LATER = '(column: "later")'
A, B = task("AA.1", "First", properties=LATER), task("AA.2", "Second", properties=LATER)
PRIVATE = task("task-77", "Call the doctor", tag="private", properties=LATER)
TRACKER = "# Plan\n\n- [ ] `G1` AA.1 First, in detail\n- [ ] `G1` AA.2 Second\n"


def board(*tasks):
    return HEAD + "== Goals\n\n" + GOAL + "\n== G1 Sync works\n\n" + "\n".join(tasks)


COPY = board(A, B)


def field(text, tid, name):
    return sync.fields(sync.blocks(text, "x")[tid]).get(name)


def test_names_in_quotes_are_read():
    block = task("AA.9", "x", properties='(\n    "done-when": "a, b: (c)",\n    "my field": "1",\n  )')
    values = sync.fields(block)
    assert values["properties.done-when"] == '"a, b: (c)"' and values["properties.my field"] == '"1"'
    assert sync.fields(sync.write_block(values)) == values


def test_equal_boards_stay_equal():
    r = sync.compare(COPY, COPY, TRACKER, COPY)
    assert (r.vault, r.copy, r.tracker, r.notes) == (COPY, COPY, TRACKER, [])


def test_the_real_board_is_stable_and_survives_a_rewrite():
    root = Path(__file__).resolve().parents[1]
    copy, tracker = (root / sync.COPY).read_text(), (root / sync.TRACKER).read_text()
    copy = sync.roadmap.count_open(copy)  # a merge can leave the stored counts behind
    r = sync.compare(copy, copy, tracker, copy)
    assert (r.vault, r.copy, r.tracker) == (copy, copy, tracker)
    for tid, block in sync.blocks(copy, "x").items():
        values = sync.fields(block)
        assert sync.fields(sync.write_block(values)) == values, tid
        assert sync.public_fields(values, set(sync.blocks(copy, "x")))[1] == [], tid


def test_changes_on_both_sides_go_both_ways():
    vault = board(A.replace("First", "First, renamed"), B, PRIVATE)
    new = task("AA.3", "From a session", priority='"high"')
    main = board(A, B.replace('  tags', '  due: "2027-01-02",\n  tags'), new)
    tracker = TRACKER + "- [ ] `G1` AA.3 From a session\n"
    r = sync.compare(vault, main, tracker, COPY)
    assert field(r.vault, "AA.2", "due") == '"2027-01-02"'
    assert field(r.vault, "AA.3", "priority") == '"high"'
    assert field(r.copy, "AA.1", "text") == '"First, renamed"'
    assert "task-77" in r.vault and "doctor" not in r.copy + r.tracker


def test_the_same_field_on_both_sides_stops_until_somebody_decides():
    vault, main = board(A.replace("First", "One"), B), board(A.replace("First", "Uno"), B)
    with pytest.raises(sync.Stop, match="AA.1: text"):
        sync.compare(vault, main, TRACKER, COPY)
    assert "Uno" in sync.compare(vault, main, TRACKER, COPY, keep={"AA.1": "repo"}).vault
    assert "One" in sync.compare(vault, main, TRACKER, COPY, keep={"AA.1": "vault"}).copy


def test_two_fields_of_one_task_are_no_conflict():
    vault = board(A.replace("First", "One"), B)
    main = board(A.replace("  tags", '  due: "2027-01-02",\n  tags'), B)
    r = sync.compare(vault, main, TRACKER, COPY)
    assert field(r.vault, "AA.1", "text") == '"One"' and field(r.vault, "AA.1", "due") == '"2027-01-02"'


def test_our_own_pull_request_on_main_is_no_change_by_others():
    vault, main = board(A.replace("First", "Later still"), B), board(A.replace("First", "Later"), B)
    r = sync.compare(vault, main, TRACKER, COPY, proposed=main)
    assert field(r.copy, "AA.1", "text") == '"Later still"'


def test_closed_on_either_side_is_closed_on_both():
    closed = TRACKER.replace("- [ ] `G1` AA.1", "- [x] `G1` AA.1")
    main = board(A.replace('"todo"', '"done"'), B)
    assert field(sync.compare(board(A.replace('"todo"', '"doing"'), B), main, closed, COPY).vault, "AA.1", "status") == '"done"'
    r = sync.compare(main, COPY, TRACKER, COPY)
    assert "- [x] `G1` AA.1" in r.tracker and field(r.copy, "AA.1", "status") == '"done"'


def test_a_task_opened_again_in_the_vault_opens_in_the_tracker():
    closed, done = TRACKER.replace("- [ ] `G1` AA.1", "- [x] `G1` AA.1"), board(A.replace('"todo"', '"done"'), B)
    r = sync.compare(COPY, done, closed, done)
    assert "- [ ] `G1` AA.1" in r.tracker and field(r.copy, "AA.1", "status") == '"todo"'
    # Without a last sync nobody knows who is right: closed wins, as by hand.
    assert field(sync.compare(COPY, done, closed).vault, "AA.1", "status") == '"done"'


def test_private_things_stay_in_the_vault():
    vault = board(
        A.replace("  tags", '  dependencies: ("AA.2", "task-77"),\n  tags'),
        B.replace('column: "later"', 'column: "later", parent: "task-77", doctor: "Dr. Silva"'),
        PRIVATE, task("task-88", "Not in the tracker yet"),
    ).replace("The plan.\n", "The plan.\n\nAsk my sister about money.\n")
    r = sync.compare(vault, COPY, TRACKER, COPY)
    for word in ("task-77", "task-88", "Silva", "sister", "doctor", "Not in"):
        assert word not in r.copy + r.tracker and word in r.vault, word
    assert sync.items(field(r.copy, "AA.1", "dependencies")) == ['"AA.2"']
    assert any("task-88" in n for n in r.notes) and any("around the tasks" in n for n in r.notes)
    # The held parts are no change of ours the next time either.
    again = sync.compare(r.vault, r.copy, r.tracker, r.copy)
    assert (again.vault, again.copy) == (r.vault, r.copy)


def test_a_change_on_main_keeps_the_private_parts_of_the_task():
    mine = board(A.replace("  tags", '  dependencies: ("task-77",),\n  tags'), B, PRIVATE)
    main = board(A.replace("  tags", '  dependencies: ("AA.2",),\n  tags'), B)
    r = sync.compare(mine, main, TRACKER, COPY)
    assert sync.items(field(r.vault, "AA.1", "dependencies")) == ['"AA.2"', '"task-77"']
    assert "task-77" not in r.copy


def test_a_public_task_made_private_stops():
    with pytest.raises(sync.Stop, match="already public"):
        sync.compare(board(A.replace('("g1",)', '("g1", "private")'), B), COPY, TRACKER, COPY)


def test_the_lists_go_both_ways_and_an_eleventh_next_only_gets_a_hint():
    old = COPY.replace('column: "later"', 'column: "backlog"')
    main = board(A.replace('"later"', '"next"'), B)
    r = sync.compare(old, main, TRACKER, old)
    assert (field(r.vault, "AA.1", "properties.column"), field(r.vault, "AA.2", "properties.column")) == ('"next"', '"later"')
    r = sync.compare(board(A, B.replace('"later"', '"now"')), COPY, TRACKER, COPY)
    assert field(r.copy, "AA.2", "properties.column") == '"now"'
    many = [task(f"BB.{n}", f"Task {n}", properties='(column: "next")') for n in range(11)]
    tracker = TRACKER + "".join(f"- [ ] `G1` BB.{n} Task {n}\n" for n in range(11))
    ten = board(A, B, *many).replace('"next"', '"later"', 1)
    r = sync.compare(board(A, B, *many), ten, tracker, ten)
    assert field(r.copy, "BB.0", "properties.column") == '"next"'
    assert "Next has 11, at most 10: move 1 to Later" in r.notes


def test_the_board_file_gets_the_lists_once_and_keeps_the_rest(tmp_path, monkeypatch):
    monkeypatch.setattr(sync, "JOB", tmp_path / "job")
    sync.JOB.mkdir()
    note, file = tmp_path / "projects/b.typ", tmp_path / "boards/b.board.json"
    assert sync.show_lists(note) is None
    file.parent.mkdir()
    before = {"id": "b", "layout": "gantt", "mine": 1, "order": {"todo": ["x"]},
              "columns": {"values": ["ideas", "backlog", "todo", "doing", "waiting", "done"], "showCancelled": True}}
    file.write_text(json.dumps(before))
    assert "Now, Next and Later" in sync.show_lists(note)
    after = json.loads(file.read_text())
    assert after == {**before, "columns": {"values": ["todo", "now", "next", "later", "waiting", "done"], "showCancelled": True}}
    assert [json.loads(f.read_text()) for f in (sync.JOB / "backups").iterdir()] == [before]
    assert sync.show_lists(note) is None
    file.write_text("{")
    assert "can't be read" in sync.show_lists(note) and file.read_text() == "{"


def test_new_goals_wait_and_damage_stops():
    r = sync.compare(COPY.replace("== G1", task("g2", "G2 Secret plan", tag="goal") + "\n== G1"), COPY, TRACKER, COPY)
    assert "Secret" not in r.copy and "Secret" in r.vault
    many = [task(f"BB.{n}", f"Task {n}") for n in range(9)]
    tracker = TRACKER + "".join(f"- [ ] `G1` BB.{n} Task {n}\n" for n in range(9))
    with pytest.raises(sync.Stop, match="damaged"):
        sync.compare(COPY, board(A, B, *many), tracker, board(A, B, *many))
    with pytest.raises(sync.Stop, match="twice"):
        sync.compare(board(A, A, B), COPY, TRACKER, COPY)


def test_another_layout_is_no_change():
    lines = B.replace('(column: "later")', '(\n    column: "later",\n    "done-when": "x",\n  )')
    one = B.replace('(column: "later")', '(column: "later", done-when: "x",)')
    main = board(A, lines)
    assert sync.compare(board(A, one), main, TRACKER, main).copy == main
    changed = sync.compare(board(A, one.replace("Second", "2nd")), main, TRACKER, main).copy
    assert "2nd" in changed and "done-when" in changed


def test_a_deleted_task_comes_back():
    r = sync.compare(board(B), COPY, TRACKER, COPY)
    assert "AA.1" in r.vault and any("cancel it" in n for n in r.notes)


def test_checks():
    def c(i, name, status="completed", end="success"):
        return {"id": i, "name": name, "status": status, "conclusion": end}
    assert sync.verdict([]) == "wait"
    assert sync.verdict([c(1, "build")]) == "wait"
    assert sync.verdict([c(1, "test"), c(2, "app", end="skipped")]) == "green"
    assert sync.verdict([c(1, "test", end="failure"), c(2, "test")]) == "green"
    assert sync.verdict([c(1, "test"), c(2, "tools", end="failure")]) == "red"
    assert sync.verdict([c(1, "test"), c(2, "build", "in_progress", None)]) == "wait"


@pytest.fixture
def mac(tmp_path, monkeypatch):
    """A job folder, a vault note and a stand-in for GitHub with a real git remote."""
    remote, work = tmp_path / "remote.git", tmp_path / "work"

    def git(*words, cwd=work):
        return subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@t", *words], cwd=cwd, check=True,
                              capture_output=True, text=True).stdout.strip()
    git("init", "-q", "--bare", "-b", "main", str(remote), cwd=tmp_path)
    git("clone", "-q", str(remote), str(work), cwd=tmp_path)
    git("checkout", "-q", "-b", "main")
    for path, text in ((sync.COPY, COPY), (sync.TRACKER, TRACKER),
                       ("tool/roadmap.py", Path(roadmap.__file__).read_text()),
                       ("tool/helper_name.py", Path(roadmap.__file__).with_name("helper_name.py").read_text()),
                       ("tool/vault_files.py", Path(roadmap.__file__).with_name("vault_files.py").read_text())):
        (work / path).parent.mkdir(parents=True, exist_ok=True)
        (work / path).write_text(text)
    git("add", "-A"), git("commit", "-qm", "start"), git("push", "-q", "origin", "main")
    job = tmp_path / "job"
    git("clone", "-q", str(remote), str(job / "repo"), cwd=tmp_path)
    for key, value in (("user.name", "t"), ("user.email", "t@t")):
        git("config", key, value, cwd=job / "repo")
    note = tmp_path / "vault.typ"
    note.write_text(COPY)
    hub = {"pulls": [], "checks": "in_progress", "closed": []}

    def api(path, *words):
        if path.startswith("pulls?"):
            return hub["pulls"]
        if path == "pulls":
            hub["pulls"] = [{"number": 5, "head": {"sha": git("rev-parse", sync.BRANCH, cwd=remote)}}]
            return hub["pulls"][0]
        elif path.endswith("/merge"):
            git("fetch", "-q", "origin", sync.BRANCH), git("reset", "-q", "--hard", "FETCH_HEAD")
            git("push", "-q", "origin", "HEAD:main")
            hub["pulls"] = []
        elif "check-runs" in path:
            end = "success" if hub["checks"] == "completed" else None
            return {"check_runs": [{"id": 1, "name": "test", "status": hub["checks"], "conclusion": end}]}
        elif path == "pulls/5":
            hub["pulls"] = []
    monkeypatch.setattr(sync, "JOB", job)
    monkeypatch.setattr(sync, "QUIET", -1)
    monkeypatch.setattr(sync, "api", api)
    monkeypatch.setattr(sync, "merge_when_green", lambda n: hub.setdefault("auto", []).append(n))
    monkeypatch.setattr(sync, "tell", lambda m: hub["closed"].append(m))
    return note, hub, git, remote


def test_a_whole_round(mac):
    note, hub, git, remote = mac

    def step():
        return sync.one_pass(note, {}, False)[0]
    assert step() == "equal"
    note.write_text(board(A.replace("First", "New name"), B, PRIVATE))
    assert step() == "pull request sent: AA.1"
    assert "doctor" not in git("log", "-p", "--all", cwd=remote)
    assert hub["auto"] == [5]
    assert "waits" in step()
    note.write_text(note.read_text().replace("New name", "Newer name"))
    hub["checks"] = "completed"
    assert step() == "merged pull request 5"
    hub["checks"] = "in_progress"
    assert step() == "pull request sent: AA.1"  # the edit made meanwhile
    hub["checks"] = "completed"
    assert "merged" in step()
    assert step() == "equal"
    assert not (sync.JOB / "proposed.typ").exists()
    # A session closes a task on main: the note follows, with a backup.
    text = git("show", f"main:{sync.COPY}", cwd=remote)
    git("pull", "-q", "origin", "main")
    work = Path(git("rev-parse", "--show-toplevel"))
    (work / sync.COPY).write_text(re.sub(r'(id: "AA.2".*?)"todo"', r'\1"done"', text, count=1, flags=re.S)
                                  .replace('open-items: "2"', 'open-items: "1"') + "\n")
    (work / sync.TRACKER).write_text((work / sync.TRACKER).read_text().replace("- [ ] `G1` AA.2", "- [x] `G1` AA.2"))
    git("commit", "-qam", "done"), git("push", "-q", "origin", "main")
    assert step() == "vault note updated: AA.2"
    assert field(note.read_text(), "AA.2", "status") == '"done"' and "doctor" in note.read_text()
    assert len(list((sync.JOB / "backups").iterdir())) == 1
    assert step() == "equal"


def test_a_conflict_writes_nothing_and_is_told_once(mac):
    note, hub, git, remote = mac
    sync.one_pass(note, {}, False)
    work = Path(git("rev-parse", "--show-toplevel"))
    (work / sync.COPY).write_text(COPY.replace("First", "Uno"))
    git("commit", "-qam", "x"), git("push", "-q", "origin", "main")
    mine = COPY.replace("First", "One")
    note.write_text(mine)
    for _ in range(4):
        assert sync.main([str(note)]) == 1
    assert note.read_text() == mine and len(hub["closed"]) == 1 and not hub["pulls"]
    assert sync.main([str(note), "--keep", "AA.1=vault"]) == 0
    assert hub["pulls"]


def test_a_command_that_hangs_ends_the_pass(tmp_path, monkeypatch):
    monkeypatch.setattr(sync, "MOST", 0.2)
    with pytest.raises(RuntimeError, match="no answer"):
        sync.run("sleep", "30", cwd=tmp_path)


def test_the_vault_note_is_marked_as_written_by_a_program(tmp_path, monkeypatch):
    monkeypatch.setattr(sync, "JOB", tmp_path / "job")
    sync.JOB.mkdir()
    vault = tmp_path / "vault"
    (vault / "_system").mkdir(parents=True)
    (vault / "projects").mkdir()
    note = vault / "projects" / "board.typ"
    note.write_text("open: 1\n", encoding="utf-8")
    sync.write_vault(note, "open: 1\n", "open: 2\n")
    assert note.read_text() == "open: 2\n"
    (file,) = (vault / "_system" / "program-writes").iterdir()
    row = json.loads(file.read_text())
    assert file.stem == row["at"][:7]
    assert (row["path"], row["by"]) == ("projects/board.typ", "roadmap-sync")
    assert row["from"] == hashlib.sha256(b"open: 1\n").hexdigest()
    assert row["to"] == hashlib.sha256(note.read_bytes()).hexdigest()


def test_the_trackers_words_about_what_is_left_reach_both_boards():
    said = TRACKER.replace("in detail", "in detail (2026-12-30: built in PR 1; left: a \"try\" on a phone (P30))")
    want = json.dumps('built; left: a "try" on a phone (P30)')
    r = sync.compare(COPY, COPY, said, COPY)
    assert field(r.vault, "AA.1", "properties.left") == field(r.copy, "AA.1", "properties.left") == want
    assert field(r.copy, "AA.1", "properties.column") == '"later"'
    again = sync.compare(r.vault, r.copy, said, r.copy)
    assert (again.vault, again.copy, again.tracker, again.notes) == (r.vault, r.copy, said, [])
    # Other words, then none: main's copy has them already, the vault follows without a conflict.
    other = said.replace("a \"try\"", "a round")
    main = roadmap.public(r.copy, other)
    r2 = sync.compare(r.vault, main, other, r.copy)
    assert "a round" in field(r2.vault, "AA.1", "properties.left") and r2.copy == main
    r3 = sync.compare(r2.vault, roadmap.public(main, TRACKER), TRACKER, main)
    assert field(r3.vault, "AA.1", "properties.left") is None is field(r3.copy, "AA.1", "properties.left")
    # A task that ends has nothing left.
    r4 = sync.compare(r.vault, r.copy, said.replace("- [ ] `G1` AA.1", "- [x] `G1` AA.1"), r.copy)
    assert field(r4.vault, "AA.1", "properties.left") is None is field(r4.copy, "AA.1", "properties.left")


def test_an_agents_own_words_about_what_is_left_stay_in_the_vault():
    mine = COPY.replace(B, roadmap.with_left(B, "ask Mira"))
    r = sync.compare(mine, COPY, TRACKER, COPY)
    assert r.vault == mine and r.copy == COPY and "Mira" not in r.copy + r.tracker


@pytest.fixture
def decisions(tmp_path, monkeypatch):
    """A vault, a stand-in for the program and for GitHub, and a checkout with a real git remote."""
    monkeypatch.setattr(sync, "JOB", tmp_path / "job")
    folder, remote, note = sync.JOB / "decisions", tmp_path / "remote.git", tmp_path / "vault/projects/b.typ"
    (tmp_path / "vault/_system").mkdir(parents=True)
    note.parent.mkdir()
    note.write_text(COPY)
    for key in ("AUTHOR", "COMMITTER"):
        monkeypatch.setenv(f"GIT_{key}_NAME", "t")
        monkeypatch.setenv(f"GIT_{key}_EMAIL", "t@example.org")
    subprocess.run(["git", "init", "-q", "--bare", "-b", "main", str(remote)], check=True)
    subprocess.run(["git", "clone", "-q", str(remote), str(folder)], check=True, capture_output=True)
    hub = {"private": True, "statement": "Retries stay at 3", "broken": False}
    real = sync.run

    def run(*words, cwd=None):
        if words[0].endswith("anthorum"):
            if hub["broken"]:
                raise RuntimeError(f"no export: {hub['statement']}")
            assert words[1:] == ("facts", str(tmp_path / "vault"), "export", str(folder), "--repo", sync.DECIDED)
            folder.mkdir(parents=True, exist_ok=True)
            (folder / "fact.typ").write_text(hub["statement"])
            return "fact-1\n1 decisions copied"
        if words[0] == "gh":
            assert words == ("gh", "api", "repos/example/decisions")
            if hub["private"] is None:
                raise RuntimeError("no answer")
            return json.dumps({"private": hub["private"]})
        if "get-url" in words:
            return "https://github.com/example/decisions.git"
        if "push" in words:  # the remote takes the commit itself: a test never pushes
            assert words[-5:] == ("push", "-q", "-u", "origin", "HEAD")
            real("git", "fetch", "-q", str(folder), "+HEAD:refs/heads/main", cwd=remote)
            return real("git", "fetch", "-q", "origin", cwd=folder)
        return real(*words, cwd=cwd)
    monkeypatch.setattr(sync, "run", run)

    def pushed():
        return subprocess.run(["git", "log", "--all", "--format=%s"], cwd=remote, capture_output=True,
                              text=True, check=True).stdout.splitlines()
    return note, folder, hub, pushed


def test_decisions_are_exported_and_pushed_to_a_private_repository(decisions):
    note, folder, hub, pushed = decisions
    assert sync.export_decisions(note) == ["1 decisions copied; pushed"]
    assert sync.export_decisions(note) == ["1 decisions copied"] and len(pushed()) == 1
    hub["statement"] = "Retries stay at 4"
    assert sync.export_decisions(note) == ["1 decisions copied; pushed"] and len(pushed()) == 2


@pytest.mark.parametrize("private", [False, None, "true"])
def test_nothing_is_pushed_unless_github_says_private(decisions, private):
    note, folder, hub, pushed = decisions
    hub["private"] = private
    (said,) = sync.export_decisions(note)
    assert "not pushed" in said and (folder / "fact.typ").exists() and pushed() == []


def test_without_a_checkout_the_decisions_are_only_exported(decisions):
    note, folder, hub, pushed = decisions
    sync.shutil.rmtree(folder)
    assert sync.export_decisions(note) == ["1 decisions copied"] and (folder / "fact.typ").exists()


def test_a_failed_export_is_one_line_and_the_pass_goes_on(decisions, monkeypatch, capsys):
    note, folder, hub, pushed = decisions
    hub["broken"] = True
    monkeypatch.setattr(sync, "one_pass", lambda *a: ("equal", []))
    for name in ("development_note", "workers_note", "old_reports"):
        monkeypatch.setattr(sync, name, lambda *a: [])
    assert sync.main([str(note), "--dry-run"]) == 0 and "decisions" not in capsys.readouterr().out
    assert sync.main([str(note)]) == 0
    said = capsys.readouterr().out
    assert said.count("decisions: the export failed") == 1 and "Retries" not in said and pushed() == []
