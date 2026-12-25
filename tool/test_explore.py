import os
import shutil
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import pytest

EXPLORE = Path(__file__).with_name("explore.sh")

# Stands in for the anthorum command: `repo-map` writes its file slowly in two steps, everything else
# fails unless it can read a whole map and all the decisions, and takes long enough to overlap.
CLI = """#!/bin/bash
if [ "$1" = repo-map ]; then
  while [ "$1" != --out ]; do shift; done
  printf half >"$2"; sleep 0.2; printf ' whole' >>"$2"
  exit
fi
for try in 1 2 3; do
  [ "$(cat "$2"/_system/derived/repo-map@1/*.json)" = 'half whole' ] || { echo "broken map" >&2; exit 1; }
  [ "$(cat "$2"/notes/records/fact/*.typ | wc -l)" -eq 400 ] || { echo "decisions missing" >&2; exit 1; }
  [ -s "$2/_system/decisions/facts.jsonl" ] && [ -s "$2/.anthorum/settings.json" ] || exit 1
  sleep 0.05
done
echo "answer $3"
"""


@pytest.fixture
def checkout(tmp_path, monkeypatch):
    root, memory = tmp_path / "checkout", tmp_path / "memory"
    (root / "tool").mkdir(parents=True)
    shutil.copy(EXPLORE, root / "tool")
    (root / "a.dart").write_text("void a() {}\n")
    for words in (["init", "-q"], ["add", "."], ["-c", "user.name=t", "-c", "user.email=t@example.org", "commit", "-qm", "x"]):
        subprocess.run(["git", *words], cwd=root, check=True)
    records = memory / "notes/records/fact"
    records.mkdir(parents=True)
    for n in range(400):
        (records / f"fact-{n}.typ").write_text(f"made-up record {n}\n")
    (memory / "_system/decisions").mkdir(parents=True)
    (memory / "_system/decisions/facts.jsonl").write_text("{}\n")
    cli = tmp_path / "cli"
    cli.write_text(CLI)
    cli.chmod(0o755)
    monkeypatch.setenv("ANTHORUM_CLI", str(cli))
    monkeypatch.setenv("ANTHORUM_MEMORY", str(memory))
    return root


def explore(root, *args):
    return subprocess.run(["bash", str(root / "tool/explore.sh"), *args], capture_output=True, text=True,
                          env={**os.environ})


def test_24_calls_at_the_same_time_all_answer(checkout):
    calls = [["--tests", "a.dart"] if n % 8 == 0 else ["--recall", "x"] if n % 8 == 1 else ["a.dart"]
             for n in range(24)]
    with ThreadPoolExecutor(24) as pool:
        runs = list(pool.map(lambda args: explore(checkout, *args), calls))
    assert [(r.returncode, r.stderr) for r in runs] == [(0, "")] * 24
    # Nothing is left behind but the map and its stamp.
    assert sorted(p.name for p in (checkout / ".anthorum-explore").iterdir()) == ["stamp", "vault"]


def test_the_exit_code_of_the_command_comes_through(checkout):
    explore(checkout, "a.dart")
    next((checkout / ".anthorum-explore/vault/_system").rglob("*.json")).write_text("cut off")
    run = explore(checkout, "a.dart")
    assert run.returncode == 1 and "broken map" in run.stderr


def test_dead_takes_several_paths_and_then_options(checkout, monkeypatch, tmp_path):
    cli = tmp_path / "says"
    cli.write_text('#!/bin/bash\nshift 2\necho "$@"\n')
    cli.chmod(0o755)
    monkeypatch.setenv("ANTHORUM_CLI", str(cli))
    assert explore(checkout, "--dead").stdout == "\n"
    assert explore(checkout, "--dead", "--limit", "5").stdout == "--limit 5\n"
    assert explore(checkout, "--dead", "lib", "a.dart", "--limit", "5").stdout == \
        "--under lib --under a.dart --limit 5\n"
