"""Whole files only, and never into a vault of a newer format."""
import json
import os

import pytest

import vault_files


def vault(tmp_path, number=None):
    settings = tmp_path / "_system/settings"
    settings.mkdir(parents=True)
    if number is not None:
        (settings / "format.json").write_text(json.dumps({"format": number}))
    vault_files._read_at.clear()
    return tmp_path


def test_a_write_that_fails_leaves_the_old_file(tmp_path, monkeypatch):
    note = vault(tmp_path) / "notes/a.typ"
    vault_files.write_text(note, "first\r\n")
    assert note.read_bytes() == b"first\r\n"

    def full(*_):
        raise OSError("no space left")
    monkeypatch.setattr(vault_files.os, "fsync", full)
    with pytest.raises(OSError):
        vault_files.write_text(note, "second")
    assert note.read_bytes() == b"first\r\n"
    assert os.listdir(note.parent) == ["a.typ"]


@pytest.mark.parametrize("number", [None, 1, vault_files.VAULT_FORMAT])
def test_a_vault_these_workers_know_is_written(tmp_path, number):
    vault_files.write_json(vault(tmp_path, number) / "a.json", {"ä": 1})
    assert json.loads((tmp_path / "a.json").read_text(encoding="utf-8")) == {"ä": 1}


def test_a_newer_vault_is_not_written_and_ends_the_worker(tmp_path):
    note = vault(tmp_path, vault_files.VAULT_FORMAT + 1) / "notes/a.typ"
    with pytest.raises(SystemExit, match="newer version"):
        try:
            vault_files.write_text(note, "x")
        except Exception:  # noqa: BLE001  what the workers' loops do; it must not catch this one
            pytest.fail("the worker would go on")
    assert not note.parent.exists()


def test_a_damaged_number_counts_as_none(tmp_path):
    root = vault(tmp_path)
    (root / vault_files.FORMAT_PATH).write_text("{")
    vault_files.check_format(root, fresh=True)


def test_an_unreadable_file_is_named_and_skipped(tmp_path, capsys):
    (tmp_path / "bad.typ").write_bytes(b"\xff\xfe")
    assert vault_files.read_text(tmp_path / "bad.typ") is None
    assert "bad.typ" in capsys.readouterr().err


@pytest.mark.parametrize("name", ["tylog", "anthorum"])
def test_the_header_ends_at_its_own_bracket(name):
    header, body = vault_files.split_header(f'#show: {name}.note.with(title: "a) (b", tags: ("x",))\n\nText (y)')
    assert header == 'title: "a) (b", tags: ("x",)' and body == "\n\nText (y)"
    assert vault_files.split_header("no header") == ("", "no header")
