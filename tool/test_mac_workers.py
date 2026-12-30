"""The Mac's workers follow the installed app (tool/mac_workers.py)."""
import plistlib
import subprocess
from pathlib import Path

import pytest

import mac_workers as w

TAG = "v1.2.3+45"


def run(*words, cwd=None):
    done = subprocess.run(words, cwd=cwd, capture_output=True, text=True)
    if done.returncode:
        raise RuntimeError(done.stderr)
    return done.stdout


@pytest.fixture
def mac(tmp_path):
    """An app of 1.2.3+45, its tag in a repository, and older workers."""
    app, dest, job, main = (tmp_path / n for n in ("Anthorum.app", "workers", "job", "main"))
    (app / "Contents").mkdir(parents=True)
    with open(app / "Contents/Info.plist", "wb") as f:
        plistlib.dump({"CFBundleShortVersionString": "1.2.3", "CFBundleVersion": "45"}, f)
    dest.mkdir()
    (dest / "one.py").write_text("old")
    (main / "tool").mkdir(parents=True)
    (main / "tool/one.py").write_text("new")
    (main / "tool/install_worker.sh").write_text(
        f'MODULES="one"\ncp "$(dirname "$0")/one.py" "{dest}/one.py"\n')
    run("git", "init", "-q", cwd=main)
    run("git", "add", ".", cwd=main)
    run("git", "-c", "user.name=a", "-c", "user.email=a@example.org", "-c", "commit.gpgsign=false",
        "commit", "-qm", "x", cwd=main)
    run("git", "tag", TAG, cwd=main)
    job.mkdir()
    run("git", "clone", "-q", str(main), str(job / "repo"))
    return lambda busy=False: w.one_pass(job, run, app, dest, lambda: busy), job, dest


def test_without_the_switch_it_only_says_so(mac):
    look, job, dest = mac
    assert "1 files are not those of the app v1.2.3+45" in look()
    assert (dest / "one.py").read_text() == "old" and not (job / "workers-source").exists()


def test_with_the_switch_it_updates_once_and_not_while_a_worker_runs(mac):
    look, job, dest = mac
    (job / w.SWITCH).touch()
    assert "when no worker runs" in look(busy=True)
    assert (dest / "one.py").read_text() == "old"
    assert look() == f"workers: updated to {TAG}"
    assert (dest / "one.py").read_text() == "new"
    assert look() is None


def test_a_test_build_is_left_alone(mac):
    look, job, _ = mac
    run("git", "tag", "-d", TAG, cwd=job.parent / "main")
    assert "is no release" in look()


def test_a_computer_without_workers_or_app_says_nothing(tmp_path):
    assert w.one_pass(tmp_path, run, tmp_path / "none.app", tmp_path / "none") is None


def test_the_real_list_of_files_exists():
    tool = Path(w.__file__).parent
    names = w.modules((tool / "install_worker.sh").read_text(encoding="utf-8"))
    assert len(names) > 10 and all((tool / n).exists() for n in names)


def test_a_repair_from_main_is_not_taken_back(mac):
    look, job, dest = mac
    (job / w.SWITCH).touch()
    (job / "repo/tool/one.py").write_text("repaired")
    (dest / "one.py").write_text("repaired")
    assert look() is None
    assert (dest / "one.py").read_text() == "repaired"
