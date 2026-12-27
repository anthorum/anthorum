"""The stages of a transcript of the second kind (v2, audio_v2.py): the speech passes, the summary and the lines two
passes disagree on."""

from contextlib import suppress
import hashlib
import json
from pathlib import Path
import re

import audio_v2
import transcribe_files as files
import transcribe_model as client
import transcribe_translation as translation
import vault_files

CONTEXT_MAX_TOKENS = 8000  # Stage 5 reply (summary, scenes, glossary, references); translate uses 3000


def _translation_headings(note_text):
    """Titles of the `== Translation <lang>` sections in the note, e.g. "Translation ru"."""
    return sorted({line.strip()[3:] for line in note_text.splitlines()
                   if re.fullmatch(r"== Translation \S+", line.strip())})


def _release(studio):
    """Unloads the pass's Studio model. A failed unload does not fail a finished pass;
    the next load replaces the resident model."""
    with suppress(Exception):
        studio.close()


def transcribe_v2_job(vault, job, note, model, settings):
    """v2 transcript job: speech chunks through the Studio passes, then sentence lines merged into the note.

    The primary pass runs on Studio; if Studio fails, the Mac fallback (guarded, small model) runs the
    remaining chunks. The secondary pass runs on Studio only and its failure is not fatal. Every chunk
    is saved to the sidecar as it finishes, so a failed run resumes from there.

    A recording with both artist and title tags, or a job with "mode": "song", is a song: no VAD gate, the
    song hallucination filter, and the language is detected per song (the job's lang, when set, still wins).

    Returns (note text, sidecar path, lines, language). The caller writes the note, then calls
    audio_v2.finish_transcript with the sidecar path and lines.
    """
    audio = files._vault_path(vault, job["audio"])
    sidecar = audio_v2.sidecar_path(vault, job["audio"])
    state = audio_v2.load_sidecar(sidecar)
    legacy = state.get("stages", {}).get("transcript") != "done"
    job.pop("studio_error", None)
    tags = audio_v2.audio_tags(audio)
    song = None
    if job.get("mode") == "song" or ("artist" in tags and "title" in tags):
        song = {"artist": tags.get("artist", ""), "title": tags.get("title", "")}
        job["mode"] = "song"
    with note.open(encoding="utf-8", newline="") as stream:
        note_text = stream.read()
    if legacy and audio_v2.section_text(note_text, "Transcript"):
        audio_v2.backup_legacy_note(vault, job["audio"], note_text)  # before the first v2 write to the sidecar
    lang = job.get("lang") or None
    identifier = settings.get("tasks", {}).get("transcribe", {}).get("connection") or "studio"
    connection = next((entry for entry in settings.get("connections", []) if entry["id"] == identifier), None)
    studio = key = None
    if connection:
        base, key = client.connection_credentials(connection)
        studio = audio_v2.StudioSTT(client.studio_root(base), key, lang)
    job["engine"] = "local"
    result = None
    primary_failed = False
    if studio is not None:
        try:
            result = audio_v2.transcribe_v2(audio, sidecar, studio, engines=(audio_v2.PRIMARY,), song=song)
            job["engine"] = "studio"
        except Exception as error:
            job["studio_error"] = client._redacted(error, key)
            primary_failed = True
        _release(studio)
    mac = None
    if studio is None or primary_failed:
        mac = audio_v2.MacSTT(model, lang, studio_failed=primary_failed)
        result = audio_v2.transcribe_v2(audio, sidecar, mac, engines=(audio_v2.PRIMARY,), song=song)
    if job["engine"] == "studio":
        try:
            result = audio_v2.transcribe_v2(audio, sidecar, studio, engines=(audio_v2.SECONDARY,), song=song)
        except Exception as error:
            job["studio_error"] = client._redacted(error, key)
        _release(studio)
    language = lang
    if language is None and studio is not None:
        language = studio.language
    if language is None and mac is not None:
        language = mac.language
    # Re-read right before the write: a user edit made while the passes ran is part of the note now.
    with note.open(encoding="utf-8", newline="") as stream:
        note_text = stream.read()
    previous = [] if legacy else state.get("lines", [])
    if legacy:
        # Any text in it, also words typed by hand without a time.
        if audio_v2.section_text(note_text, "Transcript") or _translation_headings(note_text):
            audio_v2.backup_later_edits(vault, job["audio"], note_text)
        note_text = audio_v2.clear_section(note_text, "Transcript")
        # v1 translations describe the replaced transcript, so their sections go. Dropped, not emptied:
        # an empty heading would keep the sweep from queueing a fresh translation.
        for heading in _translation_headings(note_text):
            note_text = audio_v2.remove_section(note_text, heading)
    note_text, lines = audio_v2.merge_transcript(note_text, previous, result)
    note_text = audio_v2.name_song_note(note_text, job["audio"], song)
    return note_text, sidecar, lines, language


def context_stage(vault, job, note, sidecar, lines, settings, translate):
    """Stage 5 of a v2 transcript: Summary, Scenes and References from the transcript and the user's Context.

    The LLM writes them in the transcript's language. Each translation target (translation_targets) gets them
    translated through `translate` (the translate task's validated path). The sections are `== Summary <lang>`,
    `== Scenes <lang>` and `== References <lang>` for the transcript's language and for every target. The sidecar
    keeps the transcript-language result as `context` and each translated one as `context_translated[lang]`. A
    target whose translation fails outright shows the original and stores no translation. An unknown transcript
    language has no section of its own. Without an LLM endpoint the stage is skipped. A failed or malformed reply
    raises: the job fails, the note keeps its transcript, and a re-process runs the stage again.
    """
    if not client.connection_credentials(client.translate_connection(settings))[0]:
        return
    extra = files._read_json(files._settings_path_for(vault / "_system/settings/processing.json")).get("audio", {})
    source_langs = job.get("langs", [])
    targets = translation.translation_targets(source_langs, extra.get("translate_to", []))
    _, chat = client.llm_chat(settings, max_tokens=CONTEXT_MAX_TOKENS)
    speech = [line for line in lines if line["kind"] == "speech"]
    planned = audio_v2.load_sidecar(sidecar)
    song = planned.get("song") if audio_v2.is_song(planned) else None
    result = audio_v2.context_pass(speech, audio_v2.section_text(files.read_note(note), "Context"), targets[0], chat,
                                   song=song, source=source_langs[0] if len(source_langs) == 1 else None)
    translated = {}
    for target in targets:
        done = audio_v2.translated_context(result, translate, source_langs, target)
        if done is not None:
            translated[target] = done
    shown = {source_langs[0]: result} if source_langs else {}
    shown.update({target: translated.get(target, result) for target in targets})
    # Read again after the model ran: a user edit made meanwhile is part of the note now.
    record = audio_v2.load_sidecar(sidecar)
    previous = record.get("context_lines", {})
    legacy = "context" in record and "context_lines" not in record
    note_text = files.read_note(note)
    if audio_v2.loses_lines(note_text, previous, shown, legacy):
        audio_v2.backup_later_edits(vault, job["audio"], note_text)
    note_text, context_lines = audio_v2.render_context(note_text, previous, shown, speech, legacy)
    vault_files.write_text(note, note_text)
    data = audio_v2.load_sidecar(sidecar)
    data.update(context=result, context_lines=context_lines, context_translated=translated)
    audio_v2.save_sidecar(sidecar, data)
    items = []
    for item in result.get("action_items", []):
        identity = json.dumps([job["note"], item], ensure_ascii=False, sort_keys=True)
        items.append({**item, "id": "audio:" + hashlib.sha1(identity.encode("utf-8")).hexdigest()})
    header = files.read_note(note)
    extras = []
    if result.get("title") and not re.search(r'^\s*aliases:\s*\(\s*"', header, re.M):
        extras.append(("alias", result["title"]))
    if result.get("tags"):
        extras.append(("tags", ", ".join(result["tags"])))
    for kind, text in extras:
        digest = hashlib.sha1(json.dumps([job["note"], kind, text], ensure_ascii=False).encode("utf-8")).hexdigest()
        items.append({"id": f"audio-{kind}:{digest}", "kind": kind, "text": text})
    proposal = Path(vault) / "_system/enrich/audio" / (hashlib.sha1(job["note"].encode("utf-8")).hexdigest() + ".json")
    audio_v2.save_sidecar(proposal, {"note": job["note"], "items": items})


def _render_transcript(note, sidecar, data):
    """Re-renders the Transcript from the sidecar's chunks and saves the merged lines. The note is read
    right before the write, so a user edit made meanwhile survives (merge_section reads it as a user line)."""
    text, data["lines"] = audio_v2.merge_transcript(
        files.read_note(note), data.get("lines", []),
        audio_v2.lines_from_chunks(data["chunks"], song=audio_v2.is_song(data)))
    vault_files.write_text(note, text)
    audio_v2.save_sidecar(sidecar, data)


def arbitration_stage(note, sidecar, settings):
    """Stage 4 of a v2 transcript: LLM arbitration of the disputed speech chunks, then the Transcript is re-rendered.

    Runs after the context pass, so the glossary and the Context exist. Each decision is saved to the sidecar
    as it is made; a finished chunk is never sent again, so a failed run resumes where it stopped. Without an
    LLM endpoint the stage is skipped and the (?) lines stay. A failed call raises and fails the job.
    """
    data = audio_v2.load_sidecar(sidecar)
    if data.get("stages", {}).get("arbitration") == "done":
        return
    if not client.connection_credentials(client.translate_connection(settings))[0]:
        return
    _, chat = client.llm_chat(settings)
    _render_transcript(note, sidecar, data)  # user edits since the transcript was written become user lines first
    glossary = data.get("context", {}).get("glossary", [])
    audio_v2.arbitrate_chunks(data["chunks"], data["lines"], audio_v2.section_text(files.read_note(note), "Context"),
                              glossary, chat, save=lambda: audio_v2.save_sidecar(sidecar, data),
                              song=audio_v2.is_song(data))
    data.setdefault("stages", {})["arbitration"] = "done"
    _render_transcript(note, sidecar, data)
