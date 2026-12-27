import subprocess

import pytest

import main_folder


def git(cwd, *words):
    subprocess.run(["git", "-c", "user.name=T", "-c", "user.email=t@example.com", *words], cwd=cwd, check=True,
                   capture_output=True)


@pytest.fixture
def desk(tmp_path, monkeypatch):
    """A main checkout one commit behind GitHub, and a work tree of the newest main."""
    for name in ("CLAUDE_CODE_REMOTE", "CI"):
        monkeypatch.delenv(name, raising=False)
    git(tmp_path, "init", "-q", "--bare", "-b", "main", "remote.git")
    main = tmp_path / "main"
    git(tmp_path, "clone", "-q", "remote.git", "main")
    (main / ".claude").mkdir()
    settings = main / ".claude/settings.json"
    for text in ("old", "new"):
        settings.write_text(text)
        git(main, "add", "-A")
        git(main, "commit", "-q", "-m", text)
    git(main, "push", "-q", "origin", "HEAD:main")
    git(main, "worktree", "add", "-q", "--detach", str(tmp_path / "tree"))
    git(main, "reset", "-q", "--hard", "HEAD~1")
    git(main, "fetch", "-q", "origin")
    return main, tmp_path / "tree", settings


def test_a_clean_main_follows(desk):
    main, tree, settings = desk
    assert "old hooks" in main_folder.problem(tree)
    assert main_folder.update(tree) and settings.read_text() == "new"
    assert main_folder.problem(tree) == ""


def test_another_branch_or_a_change_is_left_alone(desk):
    main, tree, settings = desk
    settings.write_text("mine")
    assert not main_folder.update(tree) and settings.read_text() == "mine"
    settings.write_text("old")
    git(main, "switch", "-q", "-c", "work")
    assert not main_folder.update(tree)
    assert "is on work" in main_folder.problem(tree)


def test_the_check_before_a_push_is_turned_on_once(desk):
    main, tree, _ = desk
    main_folder.hooks(tree)
    assert main_folder.git(main, "config", "core.hooksPath") == "tool/hooks"
    git(main, "config", "core.hooksPath", "mine")
    main_folder.hooks(tree)
    assert main_folder.git(main, "config", "core.hooksPath") == "mine"
