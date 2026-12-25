"""What the persona audit's scripts may touch, and what they count. Everything here is made up."""
import json
import re
import subprocess
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
PERSONA = ROOT / "tool/persona_audit"
sys.path.insert(0, str(PERSONA))
import extensions  # noqa: E402
import local_review  # noqa: E402


def run(script, *words, **env):
    return subprocess.run([sys.executable, str(ROOT / "tool" / script), *map(str, words)], capture_output=True,
                          text=True, env={"PATH": "/usr/bin:/bin", **env})


@pytest.mark.parametrize("more", [[], ["--onto"]])
def test_a_real_vault_is_never_filled_or_emptied(tmp_path, more):
    (tmp_path / "README.md").write_text("mine")
    done = run("persona_audit/make_vault.py", tmp_path, "--scale", "0.01", *more)
    assert done.returncode != 0 and "not a made-up vault" in done.stderr
    assert [f.name for f in tmp_path.iterdir()] == ["README.md"]


def test_only_a_test_copy_is_put_back(tmp_path, monkeypatch):
    source = (PERSONA / "explorer.py").read_text(encoding="utf-8")
    body = re.search(r"^def reset_vault\(\):\n.*?(?=^\S)", source, re.S | re.M)[0]
    seed, vault = tmp_path / "seed", tmp_path / "vault"
    seed.mkdir(), vault.mkdir()
    (seed / "new.typ").write_text("seed")
    (vault / "mine.typ").write_text("mine")
    scope = {"SEED": seed, "DESK": True, "Path": Path, "opt": lambda *_: str(vault), "EXTENSIONS": ["ai"], "sys": sys}
    exec(body, scope)
    with pytest.raises(SystemExit, match="not a test vault"):
        scope["reset_vault"]()
    assert (vault / "mine.typ").exists()
    (vault / ".test-copy").touch()
    for _ in range(2):  # the mark is there again afterwards
        scope["reset_vault"]()
        assert (vault / "new.typ").exists() and not (vault / "mine.typ").exists()


def test_the_testers_know_every_extension_of_the_app():
    assert {"ai", "flashcards", "web"} <= set(extensions.app_extensions())


@pytest.mark.parametrize("address, inside", [
    ("http://localhost:8888/v1", True), ("http://127.0.0.1:1/v1", True), ("http://192.168.1.4/v1", True),
    ("http://ai-computer:8888/v1", True), ("http://100.100.1.2/v1", True), ("claude", False),
    ("https://api.example.org/v1", False), ("http://8.8.8.8/v1", False)])
def test_real_notes_go_only_to_a_reviewer_at_home(address, inside):
    assert local_review.local(address) is inside


def test_what_the_explorer_saw_is_no_noise(tmp_path):
    def findings(folder, screen):
        path = tmp_path / folder / "findings-a.json"
        path.parent.mkdir(parents=True)
        path.write_text(json.dumps([{"screen": screen, "criterion": "X-1", "severity": 3}]))
    findings("r1-f1.0/mama", "mama_01_once")
    findings("r2-f1.0/mama", "mama_01_today")
    (tmp_path / "r1-f1.0/lena").mkdir()
    (tmp_path / "r1-f1.0/lena/findings-a.json").write_text(
        json.dumps([{"screen": "lena_01_today", "criterion": "X-1", "severity": 3}]))
    findings("explore", "tasks")
    assert run("persona_audit/triage.py", tmp_path).returncode == 0
    found = json.loads((tmp_path / "triage.json").read_text())
    assert {i["screen"] for i in found["items"]} == {"tasks", "today"} and found["noise"] == 1


def test_a_run_says_what_was_tested_and_never_an_older_runs_words(tmp_path):
    (tmp_path / "findings-a.json").write_text("[]")
    (tmp_path / "flows-results.json").write_text("[]")
    done = run("app_audit/merge.py", tmp_path, "build", "--app", "Anthorum 9.9", "--device", "a phone")
    assert done.returncode == 0, done.stderr
    head = json.loads((tmp_path / "findings.json").read_text())
    assert (head["app"], head["platform"], head["device"]) == ("Anthorum 9.9", "not given", "a phone")
