"""The folder the person chose: a worker that can't read the choice says so."""
import subprocess
from types import SimpleNamespace

import app_paths


def defaults(monkeypatch, code, out="", err=""):
    monkeypatch.setattr(app_paths, "sys", SimpleNamespace(platform="darwin", stderr=app_paths.sys.stderr))
    monkeypatch.setattr(app_paths.subprocess, "run",
                        lambda *args, **_: subprocess.CompletedProcess(args, code, out, err))
    monkeypatch.delenv("ANTHORUM_HOME", raising=False)


def test_the_chosen_folder_and_no_choice_are_silent(monkeypatch, capsys):
    defaults(monkeypatch, 0, "/Volumes/Disk/Anthorum\n")
    assert str(app_paths.anthorum_dir()) == "/Volumes/Disk/Anthorum"
    defaults(monkeypatch, 1, err="The domain/default pair of (org.anthorum.app, AnthorumHome) does not exist\n")
    assert app_paths.anthorum_dir().name == "Anthorum" and capsys.readouterr().err == ""


def test_a_choice_that_cannot_be_read_is_told(monkeypatch, capsys):
    defaults(monkeypatch, 1, err="Could not reach the preferences\n")
    assert app_paths.anthorum_dir().name == "Anthorum"
    assert "Could not reach the preferences" in capsys.readouterr().err
