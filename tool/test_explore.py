import os
import shutil
import subprocess
from pathlib import Path

import pytest

EXPLORE = Path(__file__).with_name("explore.sh")

# Stands in for the anthorum command.
CLI = """#!/bin/bash
[[ "$*" != *fail ]] || { echo "no answer" >&2; exit 7; }
echo "$@"
"""


@pytest.fixture
def checkout(tmp_path, monkeypatch):
    root = tmp_path / "checkout"
    (root / "tool").mkdir(parents=True)
    shutil.copy(EXPLORE, root / "tool")
    (root / "a.dart").write_text("void a() {}\n")
    for words in (["init", "-q"], ["add", "."], ["-c", "user.name=t", "-c", "user.email=t@example.org", "commit", "-qm", "x"]):
        subprocess.run(["git", *words], cwd=root, check=True)
    cli = tmp_path / "cli"
    cli.write_text(CLI)
    cli.chmod(0o755)
    (tmp_path / "tmp").mkdir()
    monkeypatch.setenv("ANTHORUM_CLI", str(cli))
    monkeypatch.setenv("TMPDIR", str(tmp_path / "tmp"))
    return root


def explore(root, *args):
    return subprocess.run(["bash", str(root / "tool/explore.sh"), *args], capture_output=True, text=True,
                          env={**os.environ})


def test_the_exit_code_of_the_command_comes_through(checkout):
    run = explore(checkout, "--dead", "fail")
    assert run.returncode == 7 and "no answer" in run.stderr


@pytest.mark.parametrize("words", [["VaultLock"], ["--recall", "sync"], ["--remember", "x"]])
def test_anything_else_is_sent_to_search(checkout, words):
    run = explore(checkout, *words)
    assert run.returncode == 2 and "git grep" in run.stderr and "tool/brief.py" in run.stderr and not run.stdout


def test_dead_takes_several_paths_and_then_options(checkout, monkeypatch, tmp_path):
    cli = tmp_path / "says"
    cli.write_text('#!/bin/bash\nshift 2\necho "$@"\n')
    cli.chmod(0o755)
    monkeypatch.setenv("ANTHORUM_CLI", str(cli))
    assert explore(checkout, "--dead").stdout == "\n"
    assert explore(checkout, "--dead", "--limit", "5").stdout == "--limit 5\n"
    assert explore(checkout, "--dead", "lib", "a.dart", "--limit", "5").stdout == \
        "--under lib --under a.dart --limit 5\n"
