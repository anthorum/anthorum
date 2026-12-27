"""tool/local_ai (the testers' package) against a made-up vault and a stand-in for Ollama."""
import array
import json
import math
import re
import subprocess
import sys
import threading
import zipfile
from datetime import date
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.error import HTTPError

import pytest

sys.path[:0] = [str(Path(__file__).parent), str(Path(__file__).parent / "local_ai")]
import build_local_ai  # noqa: E402
import local_ai  # noqa: E402
import transcribe_model as client  # noqa: E402
import transcribe_files as files  # noqa: E402
import transcribe_translation as translation  # noqa: E402

CONFIG = {"text": "gemma4:e4b", "speech": "gemma4:e4b", "languages": ["en", "pt"]}


class Ollama(BaseHTTPRequestHandler):
    """Answers like Ollama; `seen` keeps what was asked."""
    seen, picture_text = [], "LOJA AZUL\n- 2 cafés #promo\nA $\\rightarrow$ B"

    def log_message(self, *_):
        pass

    def reply(self, value):
        body = json.dumps(value).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        self.reply({"version": "0.40.19"} if self.path == "/api/version" else
                   {"data": [{"id": "gemma4:e4b"}]} if self.path == "/v1/models" else {"models": [{"name": "gemma4:e4b"}]})

    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        if self.path == "/v1/audio/transcriptions":
            assert b"RIFF" in body
            self.seen.append("audio")
            return self.reply({"text": "We meet on Friday at the shop. Bring the blue bag please."})
        asked = json.loads(body)
        assert asked["reasoning_effort"] == "none"
        last, first = asked["messages"][-1]["content"], asked["messages"][0]["content"]
        if isinstance(last, list) and last[0]["text"].startswith(local_ai.SPOKEN_PROMPT):
            text = '{"languages": ["en"]}'
        elif isinstance(last, list):
            self.seen.append("picture")
            text = (self.picture_text if last[0]["text"] == local_ai.READ_PROMPT else
                    json.dumps({"title": 'Café "Azul"', "description": "A receipt."}))
            assert last[0]["text"] == local_ai.READ_PROMPT or "in Portuguese" in last[0]["text"] or self.picture_text == "NOTHING"
        elif "ISO 639-1" in first:
            text = "pt" if "LOJA" in last else "en"
        else:
            self.seen.append("translate")
            lines = json.loads(last.splitlines()[-1])
            text = json.dumps({key: f"T {value}" for key, value in lines.items()})
        return self.reply({"choices": [{"message": {"content": text}}]})


@pytest.fixture
def ollama(monkeypatch, tmp_path):
    server = ThreadingHTTPServer(("127.0.0.1", 0), Ollama)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    Ollama.seen.clear()
    monkeypatch.setattr(local_ai, "OLLAMA", f"http://127.0.0.1:{server.server_port}")
    monkeypatch.setattr(local_ai.app_paths, "workers_dir", lambda: tmp_path / "machine")
    for part, name in ((translation, "TRANSLATION_LANGS"), (files, "LANGUAGE_NAMES"), (translation, "TRANSLATION_WINDOW"),
                       (translation, "REVIEW")):
        monkeypatch.setattr(part, name, getattr(part, name))  # put back after the test
    yield server
    server.shutdown()
    server.server_close()


@pytest.fixture
def vault(tmp_path):
    root = tmp_path / "vault"
    for folder in ("_system/settings", "screenshots", "assets/screenshots", "notes", "assets/audio"):
        (root / folder).mkdir(parents=True)
    (root / "assets/screenshots/shot-1.png").write_bytes(b"png")
    (root / "screenshots/shot-1.typ").write_text(
        '#import "/_system/anthorum.typ" as anthorum\n\n#show: anthorum.note.with(\n  id: "shot-1",\n'
        f'  title: "Screenshot 2026-12-25 at 10.00.00",\n  kind: "screenshot",\n  date: "{date.today()}",\n)\n\n'
        '#anthorum.attachment("/assets/screenshots/shot-1.png", kind: "image")'
        '[#align(center, image("/assets/screenshots/shot-1.png", width: 100%))]\n', encoding="utf-8")
    (root / "assets/audio/a.wav").write_bytes(local_ai.wav(tone(30)))
    (root / "notes/Audio one.typ").write_text(
        '#show: anthorum.note.with(\n  id: "a1",\n  kind: "audio",\n)\n\n'
        '#anthorum.attachment("/assets/audio/a.wav", kind: "audio")\n\n== Comments\n\nMine.\n', encoding="utf-8")
    return root


def tone(seconds, quiet=()):
    return array.array("h", (0 if any(a <= i / local_ai.RATE < b for a, b in quiet) else
                             int(8000 * math.sin(i / 9)) for i in range(int(seconds * local_ai.RATE))))


def rounds(vault, state, count=3):
    return [local_ai.round_(vault, CONFIG, state) for _ in range(count)]


def test_does_the_three_jobs_and_then_rests(vault, ollama, monkeypatch):
    monkeypatch.setattr(local_ai, "samples_of", lambda path: tone(30))
    local_ai.write_settings(vault, CONFIG)
    state = {}
    # A recording's translations are queued in the round after its words are written.
    assert rounds(vault, state)[-1] == 0
    shot = (vault / "screenshots/shot-1.typ").read_text(encoding="utf-8")
    assert 'title: "Café \\"Azul\\""' in shot
    assert "== Description\n\nA receipt." in shot
    assert "== Text\n\nLOJA AZUL\n\\- 2 cafés \\#promo\nA → B\n" in shot
    assert "== Translation en" in shot and "== Translation pt" not in shot
    note = (vault / "notes/Audio one.typ").read_text(encoding="utf-8")
    assert "== Transcript\n\n- 00:00 We meet on Friday at the shop." in note
    assert "== Translation pt\n\n- 00:00 T We meet" in note
    assert "== Translation en" not in note and "== Translation ru" not in note
    assert "== Comments\n\nMine." in note
    jobs = [json.loads(path.read_text()) for path in (vault / "_system/jobs").glob("trans*/*.json")]
    assert len(jobs) == 3 and {job["status"] for job in jobs} == {"done"}
    asked = list(Ollama.seen)
    rounds(vault, state, 1)
    assert Ollama.seen == asked


def test_a_picture_without_text_is_read_once(vault, ollama, monkeypatch):
    monkeypatch.setattr(Ollama, "picture_text", "NOTHING")
    (vault / "notes/Audio one.typ").unlink()
    state = {}
    assert rounds(vault, state, 2) == [1, 0]
    assert (vault / "screenshots/shot-1.typ").read_text(encoding="utf-8").endswith("== Text\n\n\n")


def test_a_failing_picture_is_left_after_three_tries(vault, ollama, monkeypatch):
    monkeypatch.setattr(local_ai, "read_screenshot", lambda *_: (_ for _ in ()).throw(ValueError("no")))
    (vault / "notes/Audio one.typ").unlink()
    state = {}
    rounds(vault, state, 5)
    assert state["failed"] == {"screenshots/shot-1.typ": 3}


def test_ollama_gone_leaves_the_job_waiting(vault, ollama, monkeypatch):
    (vault / "screenshots/shot-1.typ").unlink()
    local_ai.write_settings(vault, CONFIG)
    monkeypatch.setattr(local_ai, "samples_of", lambda path: tone(5))
    monkeypatch.setattr(local_ai, "OLLAMA", "http://127.0.0.1:9")
    with pytest.raises(local_ai.Stop, match="stopped answering"):
        local_ai.round_(vault, CONFIG, {})
    job, = (json.loads(path.read_text()) for path in (vault / "_system/jobs/transcripts").glob("*.json"))
    assert job["status"] == "queued"


def test_an_interrupted_job_waits_again_only_on_its_computer(vault):
    folder = vault / "_system/jobs/transcripts"
    folder.mkdir(parents=True)
    for name, host in (("a", local_ai.socket.gethostname()), ("b", "another")):
        (folder / f"{name}.json").write_text(json.dumps({"status": "processing", "host": host}))
    local_ai.take_back(vault)
    assert [json.loads((folder / f"{name}.json").read_text())["status"] for name in "ab"] == ["queued", "processing"]


def test_a_line_already_in_the_target_language_stays_in_a_mixed_recording(monkeypatch):
    def chat(messages, json_mode=False):
        assert "(Portuguese). Write European Portuguese" in messages[0]["content"]
        return json.dumps(json.loads(messages[-1]["content"].splitlines()[-1]))  # everything comes back unchanged

    monkeypatch.setattr(client, "llm_chat", lambda settings: ("m", chat))
    assert translation.translate(["Bom dia a todos nós"], "en", "pt", ["en", "pt"]) == ["Bom dia a todos nós"]


def test_without_a_person_no_vault_is_taken(vault, monkeypatch):
    monkeypatch.setattr(local_ai, "known_vaults", lambda: [vault])
    monkeypatch.setattr("builtins.input", lambda _: (_ for _ in ()).throw(EOFError))
    with pytest.raises(local_ai.Stop):
        local_ai.choose_vault()
    monkeypatch.setattr("builtins.input", lambda _: "")
    assert local_ai.choose_vault() == vault


def test_settings_stay_on_this_computer_and_come_back(vault, ollama, monkeypatch):
    shared = vault / "_system/settings/ai.json"
    shared.write_text(json.dumps({"schema": 1, "other": 1, "connections": [{"id": "x", "url": "http://x/v1"}],
                                  "tasks": {"translate": {"priority": ["x"]}, "enrich": {"connection": "x"}}}))
    before = shared.read_text()
    config = {**CONFIG, "vault": str(vault)}
    config["before"] = local_ai.write_settings(vault, config)
    own = json.loads((vault / "_system/settings/ai.local.json").read_text())
    assert [one["id"] for one in own["connections"]] == ["ollama-here", "x"]
    assert own["other"] == 1 and own["tasks"]["enrich"] == {"connection": "x"}
    assert own["tasks"]["translate"] == {"connection": "ollama-here", "model": "gemma4:e4b"}
    local_ai.vault_files.write_json(local_ai.config_path(), config)
    local_ai.remove()
    assert shared.read_text() == before
    assert not list((vault / "_system/settings").glob("*.local.json")) and not local_ai.config_path().exists()


def test_recordings_are_cut_in_pauses_and_silence_is_left_out():
    rate = local_ai.RATE
    found = local_ai.pieces(tone(60, quiet=[(20, 21), (30, 60)]))
    assert found[0][0] == 0 and 20 * rate <= found[0][1] <= 21 * rate
    assert all(end - start <= local_ai.CHUNK * rate for start, end in found)
    assert found[-1][1] <= 56 * rate and len(found) == 2


@pytest.mark.parametrize("title, auto", [
    ("Screenshot 2026-12-25 at 10.00.00", True), ("IMG_2041", True), ("Screenshot_20261225-101500", True),
    ("Снимок 12", True), ("Train to Porto", False), ("Image of the shop", False)])
def test_only_a_file_name_is_replaced_as_title(title, auto):
    assert bool(local_ai.AUTO_TITLE.match(title)) is auto


@pytest.mark.parametrize("memory, model", [(8, "gemma4:e2b"), (15.6, "gemma4:e4b"), (24, "gemma4:12b"), (0, "gemma4:e2b")])
def test_the_model_fits_the_computer(memory, model):
    assert local_ai.models_for(memory)[0] == model


def test_the_package_runs_on_its_own_and_names_nobody(tmp_path):
    package = zipfile.ZipFile(build_local_ai.build(tmp_path))
    package.extractall(tmp_path)
    top = tmp_path / build_local_ai.TOP
    done = subprocess.run([sys.executable, "-I", str(top / "app/local_ai.py"), "--help"], capture_output=True, text=True)
    assert done.returncode == 0, done.stderr
    assert package.getinfo(f"{build_local_ai.TOP}/Start on Mac.command").external_attr >> 16 & 0o111
    for name in ("Start on Windows.cmd", "README.txt"):
        assert re.search(rb"(?<!\r)\n", (top / name).read_bytes()) is None
    for name in package.namelist():
        text = package.read(name).decode("utf-8")
        # A whole range (192.168.0.0/16) is nobody's address.
        assert not re.search(r"/Users/|C:\\Users|\b(?:192\.168|100\.\d+)\.\d+\.\d+\b(?!/\d)|sk-[A-Za-z0-9]{8}", text), name


def sent(vault, name, data=b"png"):
    file = vault / "_system/drops/testers/phone1" / name
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_bytes(data)
    return file, vault / "_system/drops-out/testers/phone1" / (Path(name).stem + ".typ")


def test_answers_what_a_phone_sent_and_deletes_the_file(vault, ollama, monkeypatch, capsys):
    monkeypatch.setattr(local_ai, "samples_of", lambda path: tone(30))
    before = {path: path.read_bytes() for path in (vault / "notes").glob("*")}
    state = {}
    local_ai.answer_drops(vault, CONFIG, state)  # nothing sent yet
    picture, read = sent(vault, "Shot 1.png")
    sound, heard = sent(vault, "Voice 1.m4a", b"sound")
    monkeypatch.setattr(translation, "TRANSLATION_LANGS", ("en", "pt"))
    assert local_ai.answer_drops(vault, CONFIG, state) == 2
    text = read.read_text(encoding="utf-8")
    assert "LOJA AZUL" in text and "== Translation en" in text and "== Translation pt" not in text
    text = heard.read_text(encoding="utf-8")
    assert "== Transcript\n\n- 00:00 We meet" in text and "== Translation pt\n\n- 00:00 T We meet" in text
    assert "== Translation en" not in text
    assert not picture.exists() and not sound.exists()
    assert {path: path.read_bytes() for path in (vault / "notes").glob("*")} == before
    assert "Shot" not in (shown := capsys.readouterr().out) and "phone1" not in shown
    # Sent again: the note stays as it is and the file goes.
    sent(vault, "Shot 1.png")
    assert local_ai.answer_drops(vault, CONFIG, state) == 0 and not picture.exists()


def test_a_sender_hears_when_a_file_cannot_be_read(vault, ollama):
    file, note = sent(vault, "photo-a1b2c3.heic")
    state = {}
    for _ in range(local_ai.TRIES):
        assert not note.exists() and file.exists()
        local_ai.answer_drops(vault, CONFIG, state)
    assert 'title: "Not read: photo"' in note.read_text(encoding="utf-8") and not file.exists() and not state


def test_a_file_sent_again_after_a_failure_is_read_again(vault, ollama):
    file, note = sent(vault, "Shot 1.png")
    note.parent.mkdir(parents=True)
    note.write_text(local_ai.drop_note(file, "Not read: Shot 1", "note", "x"), encoding="utf-8")
    assert local_ai.answer_drops(vault, CONFIG, {}) == 1
    assert "LOJA AZUL" in note.read_text(encoding="utf-8") and not file.exists()


def test_an_error_answer_about_one_file_does_not_hold_up_the_others(vault, ollama, monkeypatch):
    def answer(file, _):
        if file.name == "a.png":
            raise HTTPError("http://127.0.0.1", 500, "no", None, None)
        return local_ai.drop_note(file, "Fine", "note", "x")

    monkeypatch.setattr(local_ai, "answer_drop", answer)
    sent(vault, "a.png")
    _, note = sent(vault, "b.png")
    assert local_ai.answer_drops(vault, CONFIG, {}) == 1 and note.exists()


def test_the_model_saying_no_is_not_speech(monkeypatch):
    monkeypatch.setattr(local_ai, "samples_of", lambda path: tone(5))
    monkeypatch.setattr(local_ai, "hear", lambda *_: "I'm sorry, but I cannot process audio input.")
    with pytest.raises(ValueError, match="No speech"):
        local_ai.words_of(Path("a.m4a"), CONFIG)
    assert not local_ai.REFUSAL.match("I'm sorry, I can't come on Friday.")


def test_the_words_come_back_when_the_translation_fails(vault, ollama, monkeypatch):
    monkeypatch.setattr(local_ai, "samples_of", lambda path: tone(30))
    monkeypatch.setattr(translation, "translate", lambda *_, **__: (_ for _ in ()).throw(ValueError("no")))
    _, note = sent(vault, "a.m4a")
    assert local_ai.answer_drops(vault, CONFIG, {}) == 1
    text = note.read_text(encoding="utf-8")
    assert "We meet on Friday" in text and "== Translation" not in text


def test_a_file_waits_while_ollama_is_away(vault, monkeypatch):
    monkeypatch.setattr(local_ai, "OLLAMA", "http://127.0.0.1:9")
    file, note = sent(vault, "a.png")
    with pytest.raises(local_ai.Stop):
        local_ai.answer_drops(vault, CONFIG, {})
    assert file.exists() and not note.exists()
