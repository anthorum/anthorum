#!/usr/bin/env python3
"""Keeps the main checkout on main, because the Claude app reads the hooks of every session from there.

    python3 tool/main_folder.py            # says when it is behind or on another branch
    python3 tool/main_folder.py --update   # fast-forwards it, only when it is on main without changes

On 24 Dec 2026 it stood on a branch from 17 Dec: sessions in fresh work trees of main got the hooks
of that branch, so no start brief. Another branch may be somebody's work: it is named, never switched.
"""
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def git(folder, *words):
    run = subprocess.run(["git", *words], cwd=folder, capture_output=True, text=True)
    return run.stdout.strip() if run.returncode == 0 else None


def folder(root=ROOT):
    """The checkout that all work trees belong to."""
    first = (git(root, "worktree", "list", "--porcelain") or "").split("\n")[0]
    return Path(first.removeprefix("worktree ")) if first else None


def problem(root=ROOT):
    """One line when new sessions would get old hooks, else an empty text."""
    main = folder(root)
    if not main or os.environ.get("CLAUDE_CODE_REMOTE") or os.environ.get("CI"):
        return ""
    changed = git(main, "diff", "--name-only", "HEAD", "origin/main", "--", ".claude/settings.json")
    if not changed:
        return ""
    branch = git(main, "branch", "--show-current") or "no branch"
    return (f"The main folder {main} is on {branch} with old hooks, and the Claude app starts every session with "
            "those. When nobody works there: git switch main, then git merge --ff-only origin/main.")


def update(root=ROOT):
    """Fast-forwards the main checkout. Returns whether it is on the current main now."""
    main = folder(root)
    if not main or git(main, "branch", "--show-current") != "main" \
            or git(main, "status", "--porcelain", "--untracked-files=no") != "":
        return False
    return git(main, "fetch", "-q", "origin", "main") is not None \
        and git(main, "merge", "-q", "--ff-only", "origin/main") is not None


def hooks(root=ROOT):
    """Turns on tool/hooks (the check before a push), unless this checkout has a hooks folder of its own."""
    if not os.environ.get("CI") and not git(root, "config", "core.hooksPath"):
        git(root, "config", "core.hooksPath", "tool/hooks")


if __name__ == "__main__":
    if "--update" in sys.argv:
        update()
    if line := problem():
        print(line)
