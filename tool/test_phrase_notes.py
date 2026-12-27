import json
import os
import re
import shutil
import subprocess
from datetime import datetime, timezone
from pathlib import Path

import pytest

import phrase_audio
import phrase_notes
import transcribe_files as files
import transcribe_model as client
import transcribe_translation as translation

REPO = Path(__file__).resolve().parent.parent
NOW = datetime(2026, 11, 24, 12, 0, tzinfo=timezone.utc)
DAILY = ('#import "/_system/tylog.typ" as tylog\n\n= 2026-11-24\n\n'
         '- 10:05 Fui no médico com meu celular #tylog.tag("pt-audio")\n  - Médico: Bom dia #1\n- other line\n')


def test_the_audio_says_what_the_note_says(tmp_path):
    target, job = tmp_path / "a.typ", {}
    assert phrase_notes._write_note(target, job, "one", ["Um"]) == ["Um"]
    # Not touched since: the new answer takes its place.
    assert phrase_notes._write_note(target, job, "two", ["Dois"]) == ["Dois"]
    target.write_text("two, by hand", encoding="utf-8")
    assert phrase_notes._write_note(target, job, "three", ["Três"]) == ["Dois"]
    assert target.read_text(encoding="utf-8") == "two, by hand"
    # The person's own correction is what the audio says.
    phrase = {"phrase": "p", "date": "2026-11-24", "lines": ["a"]}
    text = phrase_notes.render(phrase, "pt", ["Bom *dia*.", "Até já."], [], {"en": ["x"]}, {})
    target.write_text(text.replace("já", "logo"), encoding="utf-8")
    assert phrase_notes._write_note(target, job, "three", ["Três"]) == ["Bom *dia*.", "Até logo."]
    reply = {"title": "t", "answer": ["a"], "pick": "", "why": "",
             "replies": [{"pt": p, "say": "s [x]", "meaning": "m"} for p in ("Um", "Dois")]}
    target.write_text(phrase_notes.render_answer(phrase, "en", reply, {}).replace("Dois", "Três"), encoding="utf-8")
    assert phrase_notes._write_note(target, job, "three", ["x"]) == ["Um", "Três"]


def make_vault(tmp_path, age=3600):
    note = tmp_path / "daily/2026/11/2026-11-24.typ"
    note.parent.mkdir(parents=True)
    note.write_text(DAILY, encoding="utf-8")
    os.utime(note, (NOW.timestamp() - age,) * 2)
    return tmp_path, note


def jobs(vault, kind):
    return [json.loads(path.read_text(encoding="utf-8")) for path in (vault / "_system/jobs" / kind).glob("*.json")]


def test_sweep_queues_one_job_per_block_once_a_day(tmp_path):
    vault, note = make_vault(tmp_path)
    state = {}
    assert phrase_notes.sweep(vault, NOW, state) == 1
    job = jobs(vault, "phrases")[0]
    assert job["lines"] == ["Fui no médico com meu celular", "Médico: Bom dia #1"] and job["audio"] is True
    assert phrase_notes.sweep(vault, NOW, state) == 0  # same day: not scanned again
    assert phrase_notes.sweep(vault, NOW, {}, force=True) == 0  # same block: no second job
    assert note.read_text(encoding="utf-8") == DAILY


def test_a_pause_and_a_doubt_mark_are_not_said(tmp_path):
    (tmp_path / "notes").mkdir()
    (tmp_path / "notes/Audio one.typ").write_text(
        "= Audio\n\n== Transcript\n\n- 00:00 Bom dia [ola]\n- 00:04 [—]\n- 00:12 (?) Até já\n\n== Comments\n", encoding="utf-8")
    assert phrase_notes.transcript_rows(tmp_path, "one") == ["- 00:00 Bom dia [ola]", "- 00:12 Até já"]


def test_a_block_done_before_the_marks_went_is_not_done_again(tmp_path):
    vault, note = make_vault(tmp_path)
    (vault / "notes").mkdir(exist_ok=True)
    (vault / "notes/Audio one.typ").write_text(
        "= Audio\n\n== Transcript\n\n- 00:00 Bom dia\n- 00:04 [—]\n- 00:12 (?) Até já\n", encoding="utf-8")
    note.write_text('= Day\n\n#anthorum.attachment("/assets/audio/one.m4a", kind: "audio") #tylog.tag("pt")\n', encoding="utf-8")
    os.utime(note, (NOW.timestamp() - 3600,) * 2)
    day = note.stem
    text = note.read_text(encoding="utf-8")
    [(old, _, ask)] = phrase_notes.tagged_blocks(text, vault, marks=True)
    assert old == ["Bom dia", "[—]", "(?) Até já"]
    path = phrase_notes._job_of(vault, day, old, ask)[1]
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps({"status": "done", "lines": old}), encoding="utf-8")
    assert phrase_notes.sweep(vault, NOW, {}) == 0
    path.unlink()
    assert phrase_notes.sweep(vault, NOW, {}) == 1
    assert jobs(vault, "phrases")[0]["lines"] == ["Bom dia", "Até já"]


def test_a_tag_that_gets_audio_later_gets_its_clip(tmp_path):
    vault, note = make_vault(tmp_path)
    note.write_text(DAILY.replace("pt-audio", "pt"), encoding="utf-8")
    os.utime(note, (NOW.timestamp() - 3600,) * 2)
    assert phrase_notes.sweep(vault, NOW, {}) == 1
    path = next((vault / "_system/jobs/phrases").glob("*.json"))
    job = json.loads(path.read_text(encoding="utf-8"))
    assert job["audio"] is False
    path.write_text(json.dumps({**job, "status": "done", "portuguese": ["Fui ao médico"],
                                "phrase_note": "projects/my-portuguese/x.typ"}), encoding="utf-8")
    note.write_text(DAILY, encoding="utf-8")
    os.utime(note, (NOW.timestamp() - 3600,) * 2)
    assert phrase_notes.sweep(vault, NOW, {}) == 1
    assert jobs(vault, "phrase-audio")[0]["lines"] == ["Fui ao médico"]
    assert phrase_notes.sweep(vault, NOW, {}) == 0


def test_sweep_skips_a_note_still_being_typed(tmp_path):
    vault, _ = make_vault(tmp_path, age=60)
    assert phrase_notes.sweep(vault, NOW, {}) == 0


def test_sweep_requeues_failed_jobs_but_not_exhausted_or_done(tmp_path):
    vault = tmp_path
    folder = vault / "_system/jobs/phrases"
    folder.mkdir(parents=True)
    failed = {"status": "failed", "attempts": 0, "error": "temporary"}
    exhausted = {"status": "failed", "attempts": 3, "error": "permanent"}
    done = {"status": "done", "attempts": 0, "result": "ok"}
    for name, job in (("retry", failed), ("exhausted", exhausted), ("done", done)):
        (folder / f"{name}.json").write_text(json.dumps(job), encoding="utf-8")
    phrase_notes.sweep(vault, NOW, {})
    assert json.loads((folder / "retry.json").read_text()) == {
        "status": "queued", "attempts": 1, "last_error": "temporary"}
    assert json.loads((folder / "exhausted.json").read_text()) == exhausted
    assert json.loads((folder / "done.json").read_text()) == done


def test_to_portuguese_prompt_has_cyrillic_name_rule_and_known_people(tmp_path):
    vault = tmp_path
    index = vault / "_index/index.json"
    index.parent.mkdir(parents=True)
    index.write_text(json.dumps({"notes": [{"kind": "person", "title": "Alexandre Pestana",
                                             "aliases": ["Алешандрэ"]}]}), encoding="utf-8")
    lines = ["Алешандрэ пришёл"]
    prompts = []
    phrase_notes.to_portuguese(lines, "ru", lambda messages, **kwargs: prompts.append(messages[0]["content"]) or
                               '{"0":"Alexandre chegou"}', names=phrase_notes.known_names(vault, lines))
    assert "Алешандрэ -> Alexandre" in prompts[0]
    assert "usual way in Latin letters" in prompts[0]
    assert phrase_notes.known_names(vault / "missing", lines) == {}


def test_correct_prompt_names_russian_for_reasons():
    prompts = []
    phrase_notes.correct(["Olá"], lambda messages, **kwargs: prompts.append(messages[0]["content"]) or
                         '{"lines":{"0":"Olá"},"changes":[]}')
    assert "Russian" in prompts[0]


def test_translation_translates_speaker_labels_and_keeps_nonlabels(tmp_path, monkeypatch):
    vault, _ = make_vault(tmp_path)
    job = {"phrase": "labels", "date": "2026-11-24", "lines": ["Médico: Bom dia", "Às 10:30 fui lá."],
           "audio": False}
    monkeypatch.setattr(client, "llm_chat", lambda settings, **kwargs: ("m", lambda messages, **kw: "ru"))
    monkeypatch.setattr(phrase_notes, "_european", lambda make, lines: ((list(lines), []), {}))
    calls = []
    def translate(texts, source, target, **kwargs):
        calls.append(list(texts))
        return [{"Médico": "Врач", "Bom dia": "Доброе утро", "Às 10:30 fui lá.": "В 10:30 я был там."}[t]
                for t in texts]
    monkeypatch.setattr(translation, "translate", translate)
    phrase_notes.run_job(vault, job, {"tasks": {"translate": {"model": "m"}}})
    text = (vault / job["phrase_note"]).read_text(encoding="utf-8")
    assert "Врач: Доброе утро" in text
    assert "В 10:30 я был там." in text
    assert calls[0] == ["Bom dia", "Às 10:30 fui lá.", "Médico"]


def test_audio_session_restores_previously_loaded_language_model(monkeypatch):
    requests, studio_calls, loads = [], [], []
    def request(route, payload=None):
        requests.append(route)
        if route == "/models":
            return {"data": [{"id": "ornith", "loaded": True}]}
        return {"voices": [{"name": name, "id": name} for name in phrase_audio.VOICES]}
    monkeypatch.setattr(phrase_audio, "_request", request)
    monkeypatch.setattr(phrase_audio, "studio", lambda route, payload=None, **kwargs: studio_calls.append((route, payload)))
    monkeypatch.setattr(client, "_load", lambda base, req, model: loads.append(model))
    monkeypatch.setattr(client, "connection_credentials", lambda: ("http://studio/v1", "key"))
    speech = {}
    phrase_audio.open_session(speech)
    phrase_audio.close(speech)
    assert ("/v1/unload", {"model_path": "ornith"}) in studio_calls
    assert loads == ["ornith"]


def fake_llm(monkeypatch, replies):
    """llm_chat answers the correction prompt from `replies` in order; translate echoes with the target."""
    asked = []

    def chat(messages, json_mode=False):
        asked.append(messages[0]["content"])
        return json.dumps(replies.pop(0), ensure_ascii=False)
    monkeypatch.setattr(client, "llm_chat", lambda settings, **kwargs: (settings["tasks"]["translate"]["model"], chat))
    monkeypatch.setattr(translation, "translate", lambda texts, source, target, **kwargs: [f"{target}: {t}" for t in texts])
    return asked


def run_phrase_job(tmp_path, monkeypatch, replies):
    vault, note = make_vault(tmp_path)
    phrase_notes.sweep(vault, NOW, {})
    job = jobs(vault, "phrases")[0]
    asked = fake_llm(monkeypatch, ["pt", *replies])
    settings = {"tasks": {"translate": {"model": "ornith"}, "phrases": {"model": "muse"}}}
    phrase_notes.run_job(vault, job, settings)
    return vault, note, job, asked


FIRST = {"lines": {"0": "Fui ao médico com o meu celular", "1": "Médico: Bom dia #1"},
         "changes": [{"from": "no médico", "to": "ao médico", "why": "ir a"}]}


def test_job_writes_note_record_and_audio_job_without_touching_the_daily(tmp_path, monkeypatch):
    vault, note, job, asked = run_phrase_job(
        tmp_path, monkeypatch, [FIRST, {"lines": {"0": "Fui ao médico com o meu telemóvel"}, "changes": []}])
    text = (vault / job["phrase_note"]).read_text(encoding="utf-8")
    assert job["llm"] == "muse" and "brazilian" not in job
    assert "celular" in asked[2]  # the Brazilian line was asked again, naming the form
    assert "== Corrected\n\nFui ao médico com o meu telemóvel\n\nMédico: Bom dia \\#1" in text
    assert "- no médico → ao médico: ir a" in text
    assert "== Translation ru" in text and "== Translation en" in text and "== Translation pt" not in text
    record = json.loads((vault / "_system/modules/my-portuguese.json").read_text(encoding="utf-8"))
    assert list(record["files"]) == [job["phrase_note"]] and record["unit"] == "phrases"
    assert jobs(vault, "phrase-audio")[0]["lines"] == job["portuguese"]
    assert note.read_text(encoding="utf-8") == DAILY


def test_a_second_run_leaves_an_edited_note(tmp_path, monkeypatch):
    replies = [FIRST, {"lines": {"0": "Fui ao médico com o meu telemóvel"}, "changes": []}]
    vault, _, job, _ = run_phrase_job(tmp_path, monkeypatch, list(replies))
    target = vault / job["phrase_note"]
    settings = {"tasks": {"translate": {"model": "ornith"}, "phrases": {"model": "muse"}}}
    fake_llm(monkeypatch, ["pt", FIRST, {"lines": {"0": "Fui ao médico"}, "changes": []}])
    phrase_notes.run_job(vault, job, settings)  # not edited: written again
    assert "== Corrected\n\nFui ao médico\n" in target.read_text(encoding="utf-8")
    with target.open("a", encoding="utf-8") as file:
        file.write("\nMy own line\n")
    fake_llm(monkeypatch, ["pt", *replies])
    phrase_notes.run_job(vault, job, settings)
    assert "My own line" in target.read_text(encoding="utf-8")


def test_brazilian_form_that_stays_is_flagged(tmp_path, monkeypatch):
    vault, _, job, _ = run_phrase_job(tmp_path, monkeypatch, [FIRST, {"lines": {"0": "Fui com o celular"}, "changes": []}])
    assert job["brazilian"] == ["celular"]
    assert "Not checked as European Portuguese: celular" in (vault / job["phrase_note"]).read_text(encoding="utf-8")


def test_audio_job_attaches_clip_and_note_compiles(tmp_path, monkeypatch):
    vault, _, job, _ = run_phrase_job(
        tmp_path, monkeypatch, [FIRST, {"lines": {"0": "Fui ao médico com o meu telemóvel"}, "changes": []}])
    audio = jobs(vault, "phrase-audio")[0]
    built = []
    monkeypatch.setattr(phrase_audio, "build", lambda lines, voices: built.append(lines) or b"mp3")
    monkeypatch.setattr(phrase_audio, "transcribe", lambda mp3: "nada" if len(built) == 1 else "Fui ao médico com o meu telemóvel bom dia")
    monkeypatch.setattr(phrase_audio, "peaks_hex", lambda mp3: "00ff")
    phrase_audio.run_job(vault, audio, {"voices": ["a", "b"]})
    assert len(built) == 2 and audio["score"] >= 0.9  # the first clip failed the check and was made again
    assert built[0][1] == ("Médico", "Bom dia #1")
    text = (vault / job["phrase_note"]).read_text(encoding="utf-8")
    assert f'== Corrected\n\n#tylog.attachment("{audio["audio"]}", kind: "audio")[Audio]\n' in text
    record = json.loads((vault / "_system/modules/my-portuguese.json").read_text(encoding="utf-8"))
    assert set(record["files"]) == {job["phrase_note"], audio["audio"], audio["audio"] + ".peaks"}
    typst = shutil.which("typst")
    if not typst:
        pytest.skip("typst is not installed")
    shutil.copytree(REPO / "typst/vault", vault / "_system", dirs_exist_ok=True)
    # The helper imports the package by its current version (0.3.0 since 2026-11-28).
    version = re.search(r'^version = "([^"]+)"', (REPO / "typst/tylog/typst.toml").read_text(), re.M).group(1)
    shutil.copytree(REPO / "typst/tylog", vault / f"_system/packages/tylog/{version}")
    result = subprocess.run([typst, "compile", "--root", str(vault), str(vault / job["phrase_note"]),
                             str(tmp_path / "out.pdf")], capture_output=True, text=True)
    assert result.returncode == 0, result.stderr


def test_settings_keep_the_phrases_task(tmp_path):
    path = tmp_path / "_system/settings/ai.json"
    path.parent.mkdir(parents=True)
    path.write_text(json.dumps({"schema": 1, "tasks": {"phrases": {"model": "muse", "connection": "studio"}}}))
    settings = files.load_ai_settings(tmp_path)
    assert phrase_notes.phrase_settings(settings)["tasks"]["translate"] == {"model": "muse", "connection": "studio"}


def test_typed_hashtag_is_a_tag():
    text = "- 14:28 other\n\nContext line.\nOlá Andrea, como estás? \\#pt\n\n- 15:00 A: Olá. \\#pt-audio\n  - B: Bom dia.\n- \\#ptx no\n"
    assert phrase_notes.tagged_blocks(text) == [(["Olá Andrea, como estás?"], False, False),
                                                (["A: Olá.", "B: Bom dia."], True, False)]


ASK_DAILY = ('#import "/_system/tylog.typ" as tylog\n\n= 2026-11-24\n\n'
             '- 11:51 На вопрос на португальском\nТаш бэйм?\nКак надо отвечать?\n#tylog.tag("pt-ask-audio")\n')
ANSWER = {"title": "Tás bem?", "answer": ["Разговорная форма «Estás bem?»: «Как дела?»."],
          "replies": [{"pt": "Tudo bem, e tu?", "say": "Туду бэйм, и ту?", "meaning": "Всё хорошо, а ты?"},
                      {"pt": "Mais ou menos.", "say": "Майз оу менуш.", "meaning": "Более-менее."},
                      {"pt": 3}],
          "pick": "Tudo bem, e tu?", "why": "Просто и дружелюбно."}


def test_ask_tags_are_found():
    assert phrase_notes.tagged_blocks(ASK_DAILY) == [
        (["На вопрос на португальском", "Таш бэйм?", "Как надо отвечать?"], True, True)]
    assert phrase_notes.tagged_blocks("Q? \\#pt-ask\n- \\#pt-askx no\n") == [(["Q?"], False, True)]


def test_ask_job_writes_an_answer_note_linked_to_the_day(tmp_path, monkeypatch):
    vault, note = make_vault(tmp_path)
    note.write_text(ASK_DAILY, encoding="utf-8")
    os.utime(note, (NOW.timestamp() - 3600,) * 2)
    assert phrase_notes.sweep(vault, NOW, {}) == 1
    job = jobs(vault, "phrases")[0]
    assert job["ask"] is True and job["audio"] is True and job["phrase"].startswith("2026-11-24-ask-")
    asked = fake_llm(monkeypatch, [ANSWER])
    phrase_notes.run_job(vault, job, {"tasks": {"phrases": {"model": "muse"}}})
    assert job["lang"] == "ru" and len(asked) == 1  # Cyrillic needs no language call; no Brazilian form, no re-ask
    text = (vault / job["phrase_note"]).read_text(encoding="utf-8")
    assert 'title: "Tás bem?"' in text and '"pt-ask"' in text
    assert 'From #tylog.ref-note("2026-11-24")[2026-11-24]' in text
    assert '[*По-португальски*], [*Произношение*], [*Перевод*], [Tudo bem, e tu?], [Туду бэйм, и ту?]' in text
    assert "== Use\n\n*Tudo bem, e tu?* — Просто и дружелюбно." in text
    assert jobs(vault, "phrase-audio")[0]["lines"] == ["Tudo bem, e tu?", "Mais ou menos."]
    assert note.read_text(encoding="utf-8") == ASK_DAILY  # the day page links back through the reference
    record = json.loads((vault / "_system/modules/my-portuguese.json").read_text(encoding="utf-8"))
    assert list(record["files"]) == [job["phrase_note"]]


def test_ask_with_a_brazilian_reply_is_asked_again(tmp_path, monkeypatch):
    vault, note = make_vault(tmp_path)
    note.write_text("Как сказать «телефон»?\n\\#pt-ask\n", encoding="utf-8")
    os.utime(note, (NOW.timestamp() - 3600,) * 2)
    phrase_notes.sweep(vault, NOW, {})
    job = jobs(vault, "phrases")[0]
    brazilian = {**ANSWER, "replies": [{"pt": "o celular", "say": "у селулар", "meaning": "телефон"}], "pick": ""}
    european = {**ANSWER, "replies": [{"pt": "o telemóvel", "say": "у тэлэмовэл", "meaning": "телефон"}], "pick": ""}
    asked = fake_llm(monkeypatch, [brazilian, european])
    phrase_notes.run_job(vault, job, {"tasks": {"phrases": {"model": "muse"}}})
    assert len(asked) == 2 and "brazilian" not in job
    text = (vault / job["phrase_note"]).read_text(encoding="utf-8")
    assert "telemóvel" in text and "celular" not in text and "== Use" not in text
    assert not jobs(vault, "phrase-audio")


def test_tagged_recording_stands_for_its_transcript(tmp_path):
    text = '#tylog.attachment("/assets/audio/2026/11/rec1.m4a", kind: "audio")[rec1.m4a]\\#pt-audio\n'
    assert phrase_notes.tagged_blocks(text, tmp_path) == []  # no transcript yet: wait
    (tmp_path / "notes").mkdir()
    (tmp_path / "notes/Audio rec1.typ").write_text("= Audio\n\n== Summary ru\n\n- 00:00 x\n\n== Transcript\n\n"
                                                   "- 00:03 Привет, Андрей.\n- 00:06 Давно не видел.\n", encoding="utf-8")
    assert phrase_notes.tagged_blocks(text, tmp_path) == [(["Привет, Андрей.", "Давно не видел."], True, False)]


def test_pt_list_reaches_every_phrase_prompt():
    prompts = []
    chat = lambda messages, **kwargs: prompts.append(messages[0]["content"]) or '{"0":"x","lines":{"0":"x"},"answer":"x"}'  # noqa: E731
    phrase_notes.to_portuguese(["a"], "en", chat)
    phrase_notes.correct(["a"], chat)
    phrase_notes.answer(["a"], "en", chat)
    assert len(prompts) == 3 and all(phrase_notes.PT_LIST in prompt for prompt in prompts)
