#!/usr/bin/env python3
# Feature: ci
"""Keeps the Mac's workers (transcribe, enrich) at the version of the installed app.

`roadmap_sync.py` calls it on every pass. It compares the installed workers with
those of the app's own version tag and says so in the job's log when they differ.
It installs them (tool/install_worker.sh of that tag) only when the owner
switched that on, by a file in the job's folder:

    touch "$HOME/Library/Application Support/org.anthorum.app/jobs/roadmap-sync/update-workers"

One version is installed once, and never while a worker runs.
"""
import os
import plistlib
import re
import shutil
import subprocess
from pathlib import Path

APP = Path("/Applications/Anthorum.app")
DEST = Path.home() / "Library/Application Support/org.anthorum.app/workers"
SWITCH = "update-workers"
DONE = "workers-version"
JOBS = ("transcribe", "enrich")


def app_tag(app):
    """The version tag of the installed app, such as v0.53.0+240."""
    with open(app / "Contents/Info.plist", "rb") as f:
        info = plistlib.load(f)
    return f"v{info['CFBundleShortVersionString']}+{info['CFBundleVersion']}"


def modules(script):
    """The files that install_worker.sh copies."""
    return [f"{name}.py" for name in re.search(r'^MODULES="([^"]+)"', script, re.M)[1].split()]


def differing(source, dest, newer=None):
    """The installed files that are not those of source. One that equals its twin in newer (main) is a repair
    installed after the release: it is not old."""
    names = modules((source / "install_worker.sh").read_text(encoding="utf-8"))

    def fits(name):
        mine = (dest / name).read_bytes() if (dest / name).exists() else None
        return any(f.exists() and f.read_bytes() == mine for f in (source / name, (newer or source) / name))

    return [n for n in names if not fits(n)]


def working():
    """Does a worker run right now?"""
    for job in JOBS:
        said = subprocess.run(["launchctl", "print", f"gui/{os.getuid()}/org.anthorum.{job}"],
                              capture_output=True, text=True, timeout=30).stdout
        if re.search(r"^\s*state = running", said, re.M):
            return True
    return False


def one_pass(job, run, app=APP, dest=DEST, busy=working):
    """One look; returns a line for the log, or None when there is nothing to say."""
    if not dest.is_dir() or not (app / "Contents/Info.plist").exists():
        return None
    tag, done = app_tag(app), job / DONE
    if done.exists() and done.read_text().strip() == tag:
        return None
    repo, copy = job / "repo", job / "workers-source"
    try:
        run("git", "fetch", "-q", "--depth", "1", "origin", f"refs/tags/{tag}", cwd=repo)
    except RuntimeError:
        return f"workers: the installed app {tag} is no release, nothing compared"
    try:
        copy.mkdir(exist_ok=True)
        run("git", "archive", "-o", str(copy / "tool.tar"), "FETCH_HEAD", "tool", cwd=repo)
        run("tar", "-xf", str(copy / "tool.tar"), "-C", str(copy))
        old = differing(copy / "tool", dest, repo / "tool")
        if old:
            what = f"workers: {len(old)} files are not those of the app {tag}"
            if not (job / SWITCH).exists():
                return f"{what}; tool/install_worker.sh updates them"
            if busy():
                return f"{what}; updated when no worker runs"
            run("bash", str(copy / "tool/install_worker.sh"))
            left = differing(copy / "tool", dest)
            if left:
                return f"workers: update failed for {', '.join(left)}"
        done.write_text(tag)
        return f"workers: updated to {tag}" if old else None
    finally:
        shutil.rmtree(copy, ignore_errors=True)
