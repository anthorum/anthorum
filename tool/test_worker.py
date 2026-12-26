import importlib.util
import json
import os
import subprocess
import sys
from pathlib import Path

import pytest

spec = importlib.util.spec_from_file_location("worker", Path(__file__).with_name("worker.py"))
worker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(worker)

CLAUDE = """#!/bin/sh
cat > "$FAKES/claude.in"
echo "$@" > "$FAKES/claude.args"
env > "$FAKES/claude.env"
[ -f "$FAKES/limit" ] && { echo '{"is_error": true, "result": "You have hit your 5-hour limit"}'; exit 1; }
[ -f "$FAKES/edit" ] && echo x >> done.txt
echo '{"is_error": false, "result": "from claude", "usage": {"input_tokens": 3, "output_tokens": 4}}'
"""
CODEX = """#!/bin/sh
echo "$@" > "$FAKES/codex.args"
while [ $# -gt 0 ]; do [ "$1" = "-o" ] && out=$2; shift; done
echo 'from codex' > "$out"
echo '{"type": "item.completed", "item": {"type": "error"}}'
echo '{"type": "turn.completed", "usage": {"input_tokens": 10, "output_tokens": 1}}'
"""


def git(cwd, *words):
    return subprocess.run(["git", "-c", "user.name=T", "-c", "user.email=t@example.com", *words], cwd=cwd,
                          check=True, capture_output=True, text=True).stdout.strip()


@pytest.fixture
def desk(tmp_path, monkeypatch):
    """A repository with a remote, and two fake workers on PATH."""
    fakes = tmp_path / "fakes"
    fakes.mkdir()
    for name, text in {"claude": CLAUDE, "codex": CODEX}.items():
        (fakes / name).write_text(text)
        (fakes / name).chmod(0o755)
    git(tmp_path, "init", "-q", "--bare", "-b", "main", "remote.git")
    repo = tmp_path / "repo"
    git(tmp_path, "clone", "-q", "remote.git", "repo")
    git(repo, "commit", "-q", "--allow-empty", "-m", "start")
    git(repo, "push", "-q", "origin", "HEAD:main")
    for key, value in {"PATH": f"{fakes}:{os.environ['PATH']}", "FAKES": str(fakes), "CLAUDE_CODE_SESSION": "x",
                       "ANTHORUM_MEMORY": str(tmp_path / "memory"), "GIT_AUTHOR_NAME": "T", "GIT_AUTHOR_EMAIL": "t@example.com", "GIT_COMMITTER_NAME": "T",
                       "GIT_COMMITTER_EMAIL": "t@example.com"}.items():
        monkeypatch.setenv(key, value)
    monkeypatch.setattr(worker, "ROOT", repo)
    monkeypatch.setattr(worker, "HOME", tmp_path / "home")
    return fakes


def run(monkeypatch, capsys, *words):
    monkeypatch.setattr(sys, "argv", ["worker.py", *words])
    code = worker.main()
    return code, capsys.readouterr().out


def test_a_question_goes_to_claude_without_our_login(desk, monkeypatch, capsys):
    code, out = run(monkeypatch, capsys, "Which file?", "--files", "a.dart")
    assert code == 0 and "claude: done" in out and "7 tokens" in out and "from claude" in out
    assert "a.dart" in (desk / "claude.in").read_text() and "Read only" in (desk / "claude.in").read_text()
    env = (desk / "claude.env").read_text()
    assert "CLAUDE_CODE_SESSION" not in env and ".claude-personal" in env


def test_at_a_limit_codex_takes_over_and_claude_rests(desk, monkeypatch, capsys):
    (desk / "limit").touch()
    assert "codex: done" in run(monkeypatch, capsys, "One")[1]
    assert worker.order("auto", worker.time.time(), json.loads((worker.HOME / "limits.json").read_text())) == ["codex"]


def test_work_is_checked_then_pushed_to_the_branch(desk, monkeypatch, capsys):
    (desk / "edit").touch()
    code, out = run(monkeypatch, capsys, "Add it", "--branch", "claude/x", "--check", "test -f done.txt")
    assert code == 0 and "Check passed" in out and "done.txt" in out
    assert git(worker.ROOT, "ls-remote", "origin", "claude/x")
    assert not list((worker.HOME / "trees").iterdir())


def test_a_failed_check_is_tried_twice_and_never_pushed(desk, monkeypatch, capsys):
    (desk / "edit").touch()
    code, out = run(monkeypatch, capsys, "Add it", "--branch", "claude/x", "--check", "echo broken; false")
    assert code == 1 and "Check FAILED" in out and "not pushed" in out
    assert "broken" in (desk / "claude.in").read_text()
    assert not git(worker.ROOT, "ls-remote", "origin", "claude/x")


def test_the_same_question_is_answered_from_the_vault_until_a_cited_file_changes(desk, tmp_path, monkeypatch, capsys):
    (tmp_path / "memory/notes/records").mkdir(parents=True)
    (worker.ROOT / "a.dart").write_text("one")
    (desk / "claude").write_text(CLAUDE.replace("from claude", "a.dart:1 writes it"))
    assert "Kept in the vault" in run(monkeypatch, capsys, "Which file writes it?")[1]
    (desk / "claude.in").unlink()
    code, out = run(monkeypatch, capsys, "which file writes it")
    assert code == 0 and "0 tokens" in out and "a.dart:1 writes it" in out and not (desk / "claude.in").exists()
    assert "claude: done" in run(monkeypatch, capsys, "Which file writes it?", "--fresh")[1]
    (desk / "claude").write_text(CLAUDE.replace("from claude", "a.dart:1").replace(
        "\necho '{\"is_error\": false", """\necho '{"content": [{"name": "mcp__anthorum__list_tasks"}]}'
echo '{"is_error": false"""))
    assert "Kept" not in run(monkeypatch, capsys, "Which tasks are open?")[1], "tasks change without a file changing"
    (worker.ROOT / "a.dart").write_text("two")
    assert "claude: done" in run(monkeypatch, capsys, "Which file writes it?")[1]


def test_a_reader_gets_the_vaults_reading_tools_and_a_writer_only_the_decisions(desk, tmp_path, monkeypatch, capsys):
    (tmp_path / "memory/notes/records").mkdir(parents=True)
    (tmp_path / "memory/.anthorum").mkdir()
    (desk / "anthorum").write_text("#!/bin/sh\n")
    (desk / "anthorum").chmod(0o755)
    run(monkeypatch, capsys, "One")
    asked = (desk / "claude.args").read_text()
    assert "mcp__anthorum__get_note" in asked and "mcpServers" in asked and "edit_note" not in asked
    run(monkeypatch, capsys, "One", "--to", "codex")
    asked = (desk / "codex.args").read_text()
    assert '"get_note"' in asked and 'approval_mode="approve"' in asked and "edit_note" not in asked
    (desk / "edit").touch()
    run(monkeypatch, capsys, "Add it", "--branch", "claude/x", "--check", "true")
    asked = (desk / "claude.args").read_text()
    assert "mcp__anthorum__recall" in asked and "get_note" not in asked


@pytest.mark.parametrize("words", [["--branch", "main", "--check", "true"], ["--branch", "x"],
                                   ["--branch", "x", "--check", "true", "--to", "local"], ["--model", "opus"]])
def test_refused(desk, monkeypatch, capsys, words):
    with pytest.raises(SystemExit):
        run(monkeypatch, capsys, "Task", *words)


def test_a_change_that_may_be_private_stays_on_this_computer(desk, tmp_path, monkeypatch, capsys):
    decision = "The owner decided that the blue teapot stays in the kitchen for ever."
    facts = tmp_path / "memory/notes/records/fact"
    facts.mkdir(parents=True)
    (tmp_path / "memory/_system").mkdir(exist_ok=True)
    (facts / "f1.typ").write_text(f'#show: tylog.note.with(\n  properties: ("statement": "{decision}",),\n)\n')
    (desk / "edit").touch()
    script = (desk / "claude").read_text()
    monkeypatch.setenv("HOME", "/home/someone")
    for number, line in enumerate((decision, "key = ghp_" + "a" * 36, f"see {Path.home()}/x")):
        (desk / "claude").write_text(script.replace("echo x >> done.txt", f"echo '{line}' >> done.txt"))
        branch = f"claude/x{number}"
        code, out = run(monkeypatch, capsys, "Add it", "--branch", branch, "--check", "true")
        assert code == 1 and "NOT PUSHED" in out and "done.txt" in out, out
        assert decision not in out and "ghp_" not in out  # where, not what
        assert not git(worker.ROOT, "ls-remote", "origin", branch)
        assert git(worker.ROOT, "branch", "--list", f"{branch}-unread-*")


def test_a_worker_cannot_push_by_itself(desk, monkeypatch, capsys):
    (desk / "edit").touch()
    script = (desk / "claude").read_text()
    (desk / "claude").write_text(script.replace(
        "echo x >> done.txt", "echo x >> done.txt; git commit -qam y --allow-empty; git push -q origin HEAD:refs/heads/sly"))
    run(monkeypatch, capsys, "Add it", "--branch", "claude/x", "--check", "true")
    assert not git(worker.ROOT, "ls-remote", "origin", "sly")


def test_what_the_worker_committed_itself_is_read_too(desk, monkeypatch, capsys):
    (desk / "edit").touch()
    script = (desk / "claude").read_text()
    key = "ghp_" + "a" * 36
    for number, after in enumerate(("", "; echo y > other.txt")):  # with and without a change left over
        (desk / "claude").write_text(script.replace(
            "echo x >> done.txt", f"echo {key} >> done.txt; git add -A; git commit -qm y{after}"))
        code, out = run(monkeypatch, capsys, "Add it", "--branch", f"claude/y{number}", "--check", "true")
        assert code == 1 and "NOT PUSHED" in out and "done.txt" in out, out
        assert not git(worker.ROOT, "ls-remote", "origin", f"claude/y{number}")
    (desk / "claude").write_text(script.replace("echo x >> done.txt", "echo x >> done.txt; git add -A; git commit -qm y"))
    code, out = run(monkeypatch, capsys, "Add it", "--branch", "claude/y2", "--check", "true", "--title", "Add x")
    assert code == 0 and "Pushed" in out, out
    git(worker.ROOT, "fetch", "-q", "origin", "claude/y2")
    assert git(worker.ROOT, "log", "--format=%s", "origin/main..FETCH_HEAD") == "Add x"


def test_a_check_that_hangs_ends_with_everything_it_started(tmp_path):
    began = worker.time.time()
    ok, said = worker.checked("sleep 60 & echo begun; sleep 60", tmp_path, 0.01)
    assert not ok and "begun" in said and "stopped after" in said and worker.time.time() - began < 20
