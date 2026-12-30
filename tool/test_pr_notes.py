"""A pull request that changes the app says so."""
import io
import json
import subprocess
from fnmatch import fnmatchcase
from pathlib import Path

import pytest

import pr_notes

ROOT = Path(__file__).resolve().parents[1]
APP_FILE = "lib/main.dart"
TEST_FILE = "test/main_test.dart"
MCP = "packages/anthorum_core/bin/mcp.dart"


def test_what_counts_as_the_app():
    for path in (APP_FILE, "typst/vault/tylog.typ", "packages/anthorum_engine/src/main.rs",
                 "packages/typst_flutter/rust/src/lib.rs", "android/app/build.gradle.kts"):
        assert pr_notes.is_app(path), path
    for path in ("test/a_test.dart", "packages/anthorum_core/test/a_test.dart", "docs/mcp.md",
                 "design/screens.json", "tool/pr_notes.py", ".github/workflows/ci.yml",
                 "typst/tylog/README.md", "typst/tylog/tests/app_written.typ", "ios/RunnerTests/a.swift"):
        assert not pr_notes.is_app(path), path


def test_an_app_change_needs_a_changelog_line_or_a_reason():
    [message] = pr_notes.problems([APP_FILE, TEST_FILE], False, [""])
    assert "CHANGELOG.md" in message and "No user change: <reason>" in message
    assert not pr_notes.problems([APP_FILE, TEST_FILE], True, [""])
    assert not pr_notes.problems(["tool/brief.py"], False, [""])
    assert not pr_notes.problems([APP_FILE, TEST_FILE], False, ["Text\r\nNo user change: a rename\r\n"])
    for empty in ("No user change:", "No user change:   \r\nmore", "No user change: <reason>",
                  "<!-- No user change: why -->", "there is No user change: here"):
        assert pr_notes.problems([APP_FILE, TEST_FILE], False, [empty]), empty


def test_a_mapped_file_needs_its_guide_or_a_reason():
    [message] = pr_notes.problems([MCP, TEST_FILE], True, [""])
    assert MCP in message and "docs/mcp.md" in message and "Guide unchanged: <reason>" in message
    assert not pr_notes.problems([MCP, TEST_FILE, "docs/mcp.md"], True, [""])
    assert not pr_notes.problems([MCP, TEST_FILE], True, ["", "Fix\n\nGuide unchanged: same behaviour\n"])
    assert pr_notes.problems([MCP, TEST_FILE], True, ["Guide unchanged: "])


def test_changed_code_needs_a_test_or_a_reason():
    [message] = pr_notes.problems([APP_FILE], True, [""])
    assert APP_FILE in message and "No test: <reason>" in message
    assert not pr_notes.problems([APP_FILE], True, ["No test: only a word on a button"])
    assert pr_notes.problems([APP_FILE], True, ["No test: <reason>"])
    for test in (TEST_FILE, "packages/anthorum_core/test/support/a.dart", "integration_test/ci/a_test.dart",
                 "packages/typst_flutter/rust/src/p2p_node/tests.rs", "tool/test_brief.py"):
        assert not pr_notes.problems([APP_FILE, test], True, [""]), test
    for path in ("lib/a.g.dart", "packages/typst_flutter/lib/src/rust/api.dart", "typst/vault/page.typ",
                 "android/app/build.gradle.kts", "assets/a.png", "tool/brief.py"):
        assert not pr_notes.problems([path], True, [""]), path


def test_every_glob_matches_a_file_and_every_guide_exists():
    files = subprocess.run(["git", "ls-files", "-z"], cwd=ROOT, check=True, capture_output=True,
                           encoding="utf-8").stdout.split("\0")
    for guide, globs in pr_notes.GUIDES.items():
        assert (ROOT / guide).is_file(), guide
        for glob in globs:
            assert any(fnmatchcase(f, glob) for f in files), f"{guide}: {glob}"


def test_it_reads_the_change_from_git(tmp_path, monkeypatch, capsys):
    monkeypatch.chdir(tmp_path)
    monkeypatch.delenv("GITHUB_EVENT_NAME", raising=False)

    def git(*args):
        subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.com",
                        "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null", *args],
                       check=True, capture_output=True)

    def commit(path, text, message):
        file = tmp_path / path
        file.parent.mkdir(exist_ok=True)
        file.write_text(text, encoding="utf-8")
        git("add", "-A")
        git("commit", "-m", message)

    git("init", "-b", "main")
    commit("CHANGELOG.md", "# Changelog\n", "start\n\nNo user change: before the pull request")
    git("checkout", "-b", "work")
    commit(APP_FILE, "void main() {}\n", "change")
    commit(TEST_FILE, "void main() {}\n", "its test")
    assert pr_notes.main(["--base", "main"]) == 1
    commit("CHANGELOG.md", "# Changelog\n\n", "blank line only")
    assert pr_notes.main(["--base", "main"]) == 1
    commit("CHANGELOG.md", "# Changelog\n\n- Something.\n", "note")
    assert pr_notes.main(["--base", "main"]) == 0
    commit("CHANGELOG.md", "# Changelog\n", "take it back")
    commit("x.txt", "x", "why\n\nNo user change: only inside")
    assert pr_notes.main(["--base", "main"]) == 0


@pytest.fixture
def event(tmp_path):
    path = tmp_path / "event.json"
    path.write_text(json.dumps({"pull_request": {"number": 7, "body": "old"}}), encoding="utf-8")
    return {"GITHUB_EVENT_NAME": "pull_request", "GITHUB_EVENT_PATH": str(path),
            "GITHUB_REPOSITORY": "me/app", "GITHUB_TOKEN": "t"}


def test_the_live_description_wins(event, monkeypatch):
    def urlopen(request, timeout):
        assert request.full_url == "https://api.github.com/repos/me/app/pulls/7"
        return io.BytesIO(b'{"body": "new"}')

    monkeypatch.setattr(pr_notes.urllib.request, "urlopen", urlopen)
    assert pr_notes.description(event) == "new"


def test_a_failing_api_falls_back_to_the_event(event, monkeypatch):
    def urlopen(request, timeout):
        raise OSError("down")

    monkeypatch.setattr(pr_notes.urllib.request, "urlopen", urlopen)
    assert pr_notes.description(event) == "old"
    assert pr_notes.description({**event, "GITHUB_EVENT_NAME": "push"}) == ""


def test_a_new_code_file_needs_a_feature():
    features = {"notes": {"files": ["lib/notes/", "lib/note.dart"]}, "tools": {"files": ["tool/count.py"]}}
    new = ["lib/notes/a.dart", "lib/note.dart", "lib/other.dart", "tool/count.py", "tool/test_count.py",
           "test/a_test.dart", "docs/a.md", "design/x.py", "packages/a/lib/b.dart"]
    homeless = pr_notes.without_feature(new, features)
    assert homeless == ["lib/other.dart", "packages/a/lib/b.dart"]
    [message] = pr_notes.problems([], True, [""], homeless)
    assert "lib/other.dart" in message and "tool/screen_lists.dart" in message


def test_screens_without_a_frame_may_only_get_fewer():
    old = {"unframed": {"A": "a.dart"}, "dialogs": {"unframed": {"ask": "a.dart"}}}
    assert pr_notes.unframed(old) == 2
    [message] = pr_notes.problems([], True, [""], frameless=(2, 3))
    assert "3 screens and dialogs without a frame, 2 before" in message
    assert not pr_notes.problems([], True, [""], frameless=(2, 1))


def test_a_change_beside_an_open_task_says_what_became_of_it():
    ok = (["lib/a.dart", "test/a_test.dart"], True)
    assert "WB.16" in pr_notes.problems(*ok, [""], tasks=["WB.16"])[0]
    assert pr_notes.problems(*ok, ["Not this task: WB.16 (only a colour)"], tasks=["WB.16"]) == []
    assert "PV.4" in pr_notes.problems(*ok, ["Not this task: WB.16"], tasks=["WB.16", "PV.4"])[0]
    assert pr_notes.problems(*ok, ["Not this task: WB.16, PV.4"], tasks=["WB.16", "PV.4"]) == []
