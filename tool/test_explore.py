import os
import shutil
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import pytest

EXPLORE = Path(__file__).with_name("explore.sh")

# Stands in for the anthorum command: `repo-map` writes its file slowly in two steps, everything else
# fails unless it can read a whole map, and takes long enough to overlap.
CLI = """#!/bin/bash
if [ "$1" = repo-map ]; then
  while [ "$1" != --out ]; do shift; done
  printf half >"$2"; sleep 0.2; printf ' whole' >>"$2"
  exit
fi
for try in 1 2 3; do
  [ "$(cat "$2"/_system/derived/repo-map@1/*.json)" = 'half whole' ] || { echo "broken map" >&2; exit 1; }
  sleep 0.05
done
[ "$4" != fail ] || { echo "no answer" >&2; exit 7; }
shift 2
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


def test_24_calls_at_the_same_time_all_answer(checkout, tmp_path):
    with ThreadPoolExecutor(24) as pool:
        runs = list(pool.map(lambda _: explore(checkout, "--tests", "a.dart"), range(24)))
    assert [(r.returncode, r.stdout, r.stderr) for r in runs] == [(0, "--tests a.dart\n", "")] * 24
    assert not list((tmp_path / "tmp").iterdir()), "nothing is left behind"


def test_the_exit_code_of_the_command_comes_through(checkout):
    run = explore(checkout, "--tests", "fail")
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
