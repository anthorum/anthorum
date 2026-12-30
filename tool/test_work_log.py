"""The roadmap job writes one development note a day."""
import datetime
import json
import os
import subprocess

import pytest

import roadmap_sync
import work_log

TODAY = datetime.date(2026, 12, 30)


@pytest.fixture
def repo(tmp_path, monkeypatch):
    """A main with a merged pull request on the 28th, a squashed one and a board change on the 29th."""
    monkeypatch.setenv("TZ", "UTC")
    folder = tmp_path / "work"
    folder.mkdir()

    def git(*args, day="2026-12-28"):
        env = {**os.environ, "GIT_AUTHOR_DATE": f"{day}T12:00:00Z", "GIT_COMMITTER_DATE": f"{day}T12:00:00Z"}
        subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false",
                        "-c", "core.hooksPath=/dev/null", *args], cwd=folder, check=True, capture_output=True, env=env)
    git("init", "-q", "-b", "main")
    git("commit", "-q", "--allow-empty", "-m", "Start", day="2026-12-20")
    git("checkout", "-q", "-b", "side")
    git("commit", "-q", "--allow-empty", "-m", "Part\n\nFound: ID.64\nLearned: git keeps it")
    git("checkout", "-q", "main")
    git("merge", "-q", "--no-ff", "side", "-m", "Merge pull request #7 from o/side\n\nQuick lists")
    git("commit", "-q", "--allow-empty", "-m", "Small repair (#8)\n\nFound: nothing\nLearned: nothing", day="2026-12-29")
    git("commit", "-q", "--allow-empty", "-m", "Roadmap: changes from the vault board (#9)", day="2026-12-29")
    return folder


def test_a_day_says_what_was_merged_found_and_learned(repo):
    days = work_log.merged(repo, datetime.date(2026, 12, 27), datetime.date(2026, 12, 29))
    assert list(days) == ["2026-12-28", "2026-12-29"]
    note = work_log.note("2026-12-28", days["2026-12-28"], {"ID.64": "Slow list"})
    assert note["summary"] == ("Merged (1):\n- Quick lists (PR 7)\n\nFound, now in the plan:\n- ID.64 Slow list\n\n"
                               "Learned:\n- git keeps it")
    assert note["prs"] == ["https://github.com/anthorum/anthorum/pull/7"]
    assert work_log.note("2026-12-29", days["2026-12-29"], {})["summary"] == "Merged (1):\n- Small repair (PR 8)"


def test_which_days_are_due():
    day = datetime.date
    assert work_log.due({}, TODAY) == (day(2026, 12, 29), day(2026, 12, 29))
    assert work_log.due({"done": "2026-12-29"}, TODAY) is None
    assert work_log.due({"done": "2026-12-26"}, TODAY) == (day(2026, 12, 27), day(2026, 12, 29))
    assert work_log.due({"done": "2026-01-01"}, TODAY)[0] == day(2026, 12, 16)
    assert work_log.due({"done": "damaged"}, TODAY) == (day(2026, 12, 29), day(2026, 12, 29))


@pytest.fixture
def job(repo, tmp_path, monkeypatch):
    """A job folder, a vault and a stand-in for the anthorum command that keeps what it was given."""
    vault, folder, bin_ = tmp_path / "vault", tmp_path / "job", tmp_path / "anthorum"
    (vault / "projects").mkdir(parents=True)
    (vault / "projects/app.typ").write_text('#show: tylog.note.with(\n  id: "p-1",\n  title: "TyLog",\n)\n')
    folder.mkdir()
    (folder / "work-log.json").write_text('{"done": "2026-12-27"}')
    bin_.write_text(f'#!/bin/sh\n[ ! -e "{tmp_path}/broken" ] || exit 1\nprintf \'%s\\n\' "$4" >> "{tmp_path}/given"\n')
    bin_.chmod(0o755)
    monkeypatch.setenv("ANTHORUM_BIN", str(bin_))
    monkeypatch.setattr(work_log, "history", lambda job: repo)

    def given():
        file = tmp_path / "given"
        return [json.loads(line) for line in file.read_text().splitlines()] if file.exists() else []
    return vault, folder, given


def test_each_finished_day_once(job):
    vault, folder, given = job
    assert "2026-12-28, 2026-12-29" in work_log.one_pass(vault, folder, "", TODAY)
    assert [n["date"] for n in given()] == ["2026-12-28", "2026-12-29"] and given()[0]["project"] == "p-1"
    assert work_log.one_pass(vault, folder, "", TODAY) == "" and len(given()) == 2


def test_a_failure_is_tried_again_and_a_silent_command_is_not(job, tmp_path, monkeypatch):
    vault, folder, given = job
    (tmp_path / "broken").touch()
    with pytest.raises(RuntimeError):
        work_log.one_pass(vault, folder, "", TODAY)
    (tmp_path / "broken").unlink()
    real = work_log.run

    def hangs(*words, **more):
        if words[1] == "call":
            raise subprocess.TimeoutExpired(words, 1)
        return real(*words, **more)
    monkeypatch.setattr(work_log, "run", hangs)
    with pytest.raises(RuntimeError, match="2026-12-28"):
        work_log.one_pass(vault, folder, "", TODAY)
    monkeypatch.setattr(work_log, "run", real)
    work_log.one_pass(vault, folder, "", TODAY)
    assert [n["date"] for n in given()] == ["2026-12-29"]


def test_a_failure_does_not_stop_the_roadmap(tmp_path, monkeypatch):
    note = tmp_path / "vault/projects/board.typ"
    for file in (note, tmp_path / "vault/_system/x", tmp_path / "repo" / roadmap_sync.COPY):
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text("")
    monkeypatch.setattr(roadmap_sync, "JOB", tmp_path)

    def broken(*_):
        raise RuntimeError("no network")
    monkeypatch.setattr(work_log, "one_pass", broken)
    assert roadmap_sync.development_note(note) == ["no development note: no network"]
