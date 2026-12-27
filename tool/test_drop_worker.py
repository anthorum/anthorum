import json
import time

import drop_worker


def _vault(tmp_path, with_server=True):
    settings = tmp_path / "_system/settings"
    settings.mkdir(parents=True)
    (settings / "ai.json").write_text(json.dumps({
        "schema": 1,
        "connections": [{"id": "pc", "url": "http://pc:8888/v1"}],
        "tasks": {"screenshots": {"connection": "pc" if with_server else None, "model": "qwen3-vl"}},
    }))
    drop = tmp_path / "_system/drops/family/mama"
    drop.mkdir(parents=True)
    (drop / "Screenshot_1.png").write_bytes(b"\x89PNG")
    (drop / "notes.txt").write_text("not an image")
    return tmp_path


def test_reads_each_waiting_screenshot_once(tmp_path):
    vault = _vault(tmp_path)
    asked = []

    def chat(connection, model, image, key=None):
        asked.append((connection["id"], model, image.name))
        return 'Bus times #42\n\nLine 742 leaves at 10:15 *daily*\n\nA bus timetable.'

    assert drop_worker.run_once(vault, chat=chat, now=time.gmtime(0), log=lambda _: None) == 1
    assert asked == [("pc", "qwen3-vl", "Screenshot_1.png")]
    note = (vault / "_system/drops-out/family/mama/Screenshot_1.typ").read_text()
    assert 'title: "Bus times #42"' in note
    assert 'kind: "screenshot"' in note
    assert 'date: "1970-01-01"' in note
    assert r"Line 742 leaves at 10:15 \*daily\*" in note
    # Done: nothing waits, nothing is asked again.
    assert drop_worker.run_once(vault, chat=chat, log=lambda _: None) == 0
    assert len(asked) == 1


def test_a_note_that_came_meanwhile_stays(tmp_path):
    vault = _vault(tmp_path)
    note = vault / "_system/drops-out/family/mama/Screenshot_1.typ"

    def chat(*_args, **_kwargs):
        note.parent.mkdir(parents=True)
        note.write_text("from another device")
        return "Title"

    assert drop_worker.run_once(vault, chat=chat, log=lambda _: None) == 0
    assert note.read_text() == "from another device"


def test_a_failure_leaves_the_screenshot_waiting(tmp_path):
    vault = _vault(tmp_path)

    def chat(*_args, **_kwargs):
        raise OSError("server offline")

    logged = []
    assert drop_worker.run_once(vault, chat=chat, log=logged.append) == 0
    assert "server offline" in logged[0]
    assert len(drop_worker.pending(vault)) == 1


def test_needs_a_screenshots_server(tmp_path):
    vault = _vault(tmp_path, with_server=False)
    try:
        drop_worker.run_once(vault, chat=lambda *a, **k: "", log=lambda _: None)
    except ValueError as error:
        assert "Screenshots" in str(error)
    else:
        raise AssertionError("expected a ValueError")


def test_key_comes_from_this_machine(tmp_path, monkeypatch):
    monkeypatch.setenv("ANTHORUM_KEY_PC", "local-key")
    assert drop_worker.connection_key({"id": "pc"}) == "local-key"


def test_a_key_is_not_sent_over_the_internet_unprotected(monkeypatch):
    monkeypatch.setenv("ANTHORUM_KEY_PC", "local-key")
    assert drop_worker.connection_key({"id": "pc", "url": "http://ai.example.org/v1"}) is None
    assert drop_worker.connection_key({"id": "pc", "url": "https://ai.example.org/v1"}) == "local-key"


def test_a_key_is_for_one_address(tmp_path, monkeypatch):
    monkeypatch.delenv("ANTHORUM_KEY_PC", raising=False)
    monkeypatch.setattr(drop_worker, "KEYS_PATH", tmp_path / "keys.json")
    drop_worker.KEYS_PATH.write_text('{"pc http://pc/v1": "secret", "pc": "old"}')
    assert drop_worker.connection_key({"id": "pc", "url": "http://pc/v1/"}) == "secret"
    assert drop_worker.connection_key({"id": "pc", "url": "https://other.example.org/v1"}) is None
    # A file made by hand, with ids only.
    drop_worker.KEYS_PATH.write_text('{"pc": "by hand"}')
    assert drop_worker.connection_key({"id": "pc", "url": "http://pc/v1"}) == "by hand"
