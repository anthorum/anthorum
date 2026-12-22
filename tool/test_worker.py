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
env > "$FAKES/claude.env"
[ -f "$FAKES/limit" ] && { echo '{"is_error": true, "result": "You have hit your weekly limit"}'; exit 1; }
[ -f "$FAKES/edit" ] && echo x >> done.txt
echo '{"is_error": false, "result": "from claude", "usage": {"input_tokens": 3, "output_tokens": 4}}'
"""
CODEX = """#!/bin/sh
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
                       "GIT_AUTHOR_NAME": "T", "GIT_AUTHOR_EMAIL": "t@example.com", "GIT_COMMITTER_NAME": "T",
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


@pytest.mark.parametrize("words", [["--branch", "main", "--check", "true"], ["--branch", "x"],
                                   ["--branch", "x", "--check", "true", "--to", "local"], ["--model", "opus"]])
def test_refused(desk, monkeypatch, capsys, words):
    with pytest.raises(SystemExit):
        run(monkeypatch, capsys, "Task", *words)
