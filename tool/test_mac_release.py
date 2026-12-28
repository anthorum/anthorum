"""A release takes finished Mac work only when it is whole and ours."""
import re
import time
from pathlib import Path

import pytest

import mac_release

ROOT = Path(__file__).resolve().parents[1]
WORKFLOWS = ROOT / ".github/workflows"


def job(step, conclusion="success", job="success"):
    return {"conclusion": job, "steps": [{"name": step, "conclusion": conclusion}]}


def passed(event, *jobs):
    return mac_release.passed([{"id": 1, "event": event}], lambda _: jobs)


def test_a_test_that_passed_on_this_commit_counts():
    assert passed("push", job("Golden tests")) == {"goldens"}
    assert passed("schedule", job("Integration tests"), job("Golden tests")) == {"goldens", "integration"}


def test_a_skipped_failed_or_running_test_does_not_count():
    assert not passed("push", job("Golden tests", "skipped"))
    assert not passed("push", job("Golden tests", job="failure"))
    assert not passed("push", {"conclusion": None, "steps": None})


def test_a_pull_request_does_not_count():
    # It tests its merge with main, and a stranger can open one.
    assert not passed("pull_request", job("Golden tests"))
    assert not passed("pull_request_target", job("Golden tests"))


def test_only_the_whole_set_of_files_counts(tmp_path):
    for name in mac_release.FILES:
        (tmp_path / name).write_text(name)
    assert not mac_release.whole(tmp_path)
    mac_release.write_sums(tmp_path)
    assert mac_release.whole(tmp_path)
    (tmp_path / mac_release.FILES[0]).write_text("cut")
    assert not mac_release.whole(tmp_path)
    (tmp_path / mac_release.FILES[0]).unlink()
    assert not mac_release.whole(tmp_path)


def test_no_answer_from_github_leaves_the_work_to_its_macs(tmp_path, monkeypatch, capsys):
    def fails(*command, **_):
        raise mac_release.subprocess.CalledProcessError(1, command)
    monkeypatch.setattr(mac_release, "out", fails)
    mac_release.ready("a" * 40, tmp_path)
    assert capsys.readouterr().out == "files=false\ngoldens=false\nintegration=false\n"


def test_the_build_gets_no_login_and_its_own_home(tmp_path, monkeypatch):
    monkeypatch.setenv("GH_TOKEN", "x")
    env = mac_release.own_environment(tmp_path)
    assert "GH_TOKEN" not in env and env["HOME"] == str(tmp_path)
    assert env["ANTHORUM_HOME"].startswith(str(tmp_path)) and env["ANTHORUM_INSTANCE"]


def test_a_full_disk_stops_the_build_and_all_it_started(tmp_path, monkeypatch):
    monkeypatch.setattr(mac_release, "free_gb", lambda: mac_release.STOP_GB - 1)
    mark = tmp_path / "mark"
    with pytest.raises(SystemExit, match="GB free"):
        mac_release.watched(["sh", "-c", f"(sleep 1; touch {mark}) & sleep 30"], every=0.2)
    time.sleep(1.5)
    assert not mark.exists()


def test_a_failed_command_is_a_failure():
    mac_release.watched(["true"])
    with pytest.raises(mac_release.subprocess.CalledProcessError):
        mac_release.watched(["false"])


def test_the_names_fit_the_workflows():
    text = {name: (WORKFLOWS / f"{name}.yml").read_text() for name in ("ci", "pictures", "integration", "release")}
    assert f"name: {mac_release.STEPS['goldens']}\n" in text["ci"]
    assert f"name: {mac_release.STEPS['goldens']}\n" in text["pictures"]
    assert f"name: {mac_release.STEPS['integration']}\n" in text["integration"]
    for name in mac_release.FILES:
        assert f"dist/{name}\n" in text["release"]
    assert "= org.anthorum.app\n" in (ROOT / "macos/Runner/Configs/AppInfo.xcconfig").read_text()


def test_no_workflow_asks_for_a_computer_of_ours():
    """The repository is public: such a runner would run a stranger's pull request."""
    for file in WORKFLOWS.glob("*.yml"):
        for runner in re.findall(r"runs-on:\s*(.+)", file.read_text()):
            assert re.match(r"(ubuntu|windows|macos)-", runner), f"{file.name}: {runner}"
