"""The folder the person chose: a worker that can't read the choice says so."""
import subprocess
from types import SimpleNamespace

import pytest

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


@pytest.mark.parametrize("host", ["studio", "localhost", "pc.local", "pc.tail1.ts.net", "pc.lan.", "127.0.0.1",
                                  "10.1.2.3", "192.168.1.4", "172.31.0.1", "169.254.1.1", "100.101.1.1", "[::1]",
                                  "[fd00::1]", "[fe80::1]", "[::ffff:10.0.0.1]"])
def test_a_key_goes_to_a_server_nearby(host):
    assert app_paths.key_to_send(f"http://{host}:8888/v1", "secret") == "secret"


@pytest.mark.parametrize("host", ["ai.example.org", "93.184.216.34", "172.32.0.1", "100.128.0.1", "2130706433",
                                  "0x7f000001", "[2001:db8::1]", "[::ffff:93.184.216.34]", "local.example.org",
                                  "user@ai.example.org", "[broken", ""])
def test_a_key_never_crosses_the_internet_unprotected(host):
    assert app_paths.key_to_send(f"http://{host}/v1", "secret") is None
    assert app_paths.key_to_send(f" HTTP://{host}/v1", "secret") is None
    if host != "[broken":
        assert app_paths.key_to_send(f"https://{host}/v1", "secret") == "secret"
