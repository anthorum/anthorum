"""Process queued audio transcription jobs in a vault."""

import argparse
from datetime import datetime, timezone
import hashlib
from pathlib import Path
import re
import socket

import app_paths
import audio_v2
import transcribe_files as files
import transcribe_heartbeat as heartbeat
import transcribe_model as client
import transcribe_screenshots as shots
import transcribe_speech as stt
import transcribe_stages as stages
import transcribe_translation as translation
import vault_files


def requeue_translations(vault, transcript):
    """A finished transcript replaces the one its translations came from: existing translation jobs for its
    targets go back to queued, other fields kept. Sweep creates the targets that have no job yet."""
    if not transcript.get("lang"):
        return
    audio = transcript["audio"]
    settings = files._read_json(files._settings_path_for(vault / "_system/settings/processing.json")).get("audio", {})
    for target in translation.translation_targets(transcript.get("langs", [transcript["lang"]]),
                                      settings.get("translate_to", [])):
        path = files._job_file(vault, "translations", audio + "\n" + target)
        if path.exists():
            job = files._read_json(path)
            job.pop("error", None)
            job.pop("finished_at", None)
            job["status"] = "queued"
            vault_files.write_json(path, job)


def _context_pending(vault, audio):
    """A v2 transcript whose context pass has not run: its sidecar has the transcript stage done and no `context`.
    The pass runs inside the transcript job, after the transcript is written."""
    data = files._read_json(audio_v2.sidecar_path(vault, audio))
    return data.get("stages", {}).get("transcript") == "done" and "context" not in data


def sweep(vault, now, state, force=False, screenshots=True):
    """Queues what is missing. With screenshots=False only recordings are looked at (tool/local_ai)."""
    vault = Path(vault).resolve()
    audio_settings = files._read_json(files._settings_path_for(vault / "_system/settings/processing.json")).get("audio", {})
    transcribe_enabled = audio_settings.get("transcribe", False)
    targets = audio_settings.get("translate_to", [])  # extra targets; the processing "translate" flag is ignored
    local_now = now.astimezone()
    today = local_now.date().isoformat()
    scheduled = False
    time = audio_settings.get("time", "")
    if audio_settings.get("scheduled") and re.fullmatch(r"(?:[01]\d|2[0-3]):[0-5]\d", time):
        scheduled = (local_now.strftime("%H:%M") >= time
                     and state.get("last_scheduled_date") != today)
    if not (force or audio_settings.get("on_the_fly") or scheduled):
        return 0
    llm = client._llm_configured(files.load_ai_settings(vault))
    created = 0

    def enqueue(kind, key, job):
        nonlocal created
        path = files._job_file(vault, kind, key)
        if not path.exists():
            vault_files.write_json(path, {**job, "requested_at": now.astimezone(timezone.utc).isoformat(),
                                          "status": "queued", "auto": True})
            created += 1

    for note in sorted((vault / "notes").glob("Audio *.typ")):
        text = vault_files.read_text(note)
        if text is None:
            continue
        header = re.search(r'#show:\s*(?:tylog|anthorum)\.note\.with\(((?:"(?:\\.|[^"\\])*"|[^")])*)\)',
                           text, re.DOTALL)
        if not header or not re.search(r'\bkind:\s*"audio"', header.group(1)):
            continue
        attachment = re.search(r'#(?:tylog|anthorum)\.attachment\(\s*"((?:\\.|[^"\\])*)"\s*,\s*kind:\s*"audio"\s*\)', text)
        if not attachment:
            continue
        audio = re.sub(r"\\(.)", r"\1", attachment.group(1)).lstrip("/")
        try:
            if not files._vault_path(vault, audio).is_file():
                continue
        except ValueError:
            continue
        job = {"audio": audio, "note": note.relative_to(vault).as_posix()}
        transcript = files._section_body(text, "== Transcript")
        if not transcript or not transcript.strip():
            if transcribe_enabled:
                enqueue("transcripts", audio, job)
            continue
        source = files._read_json(vault / "_system/jobs/transcripts" /
                            (hashlib.sha1(audio.encode("utf-8")).hexdigest() + ".json"))
        source_lang = source.get("lang")
        source_langs = source.get("langs", [source_lang])
        # With an LLM endpoint, a v2 transcript's translations wait for its context (summary, glossary).
        if source_lang and not (llm and _context_pending(vault, audio)):
            for target in translation.translation_targets(source_langs, targets):
                if files._section_body(text, f"== Translation {target}") is None:
                    enqueue("translations", audio + "\n" + target,
                            {**job, "target": target, "source_lang": source_lang,
                             "source_langs": source_langs})
    # Screenshots: the language of the OCR text is asked once (no job or section yet); a language's
    # own translation is skipped. A note with any target's section or job is not looked at again.
    if llm and screenshots:
        for note in sorted((vault / "screenshots").rglob("shot-*.typ")):
            text = vault_files.read_text(note)
            if text is None:
                continue
            rel = note.relative_to(vault).as_posix()
            if not shots.screenshot_text_lines(text) or not shots.screenshot_is_recent(text, local_now.date()):
                continue  # older screenshots are translated only on an explicit request
            candidates = translation.translation_targets([], targets)
            if any(files._section_body(text, f"== Translation {t}") is not None
                   or files._job_file(vault, "translations", rel + "\n" + t).exists() for t in candidates):
                continue
            try:
                lang = translation.detect_language("\n".join(shots.screenshot_text_lines(text)), files.load_ai_settings(vault))
            except (ValueError, OSError) as error:
                print(f"language of {rel} not detected, asked again later: {error}", flush=True)
                continue
            for target in translation.translation_targets([lang], targets):
                enqueue("translations", rel + "\n" + target,
                        {"note": rel, "target": target, "lang": lang, "screenshot": True})
    # The scheduled run stays open until a sweep finds nothing new and nothing
    # queued or running: translations only appear after their transcripts
    # finish, so closing after the first sweep would push them to tomorrow.
    if scheduled and created == 0 and not files._has_pending_jobs(vault):
        state["last_scheduled_date"] = today
    return created


STALE_CLAIM_HOURS = 2  # no single audio takes this long; the worker died or hung


def _job_rank(kind, job):
    """Transcripts first, then audio translations, then screenshot translations: screenshots never block audio.
    Phrase notes and their audio come last: each swaps the model on the Studio."""
    if kind == "transcripts":
        return 0
    if kind in ("phrases", "phrase-audio"):
        return 3 if kind == "phrases" else 4
    return 2 if job.get("screenshot") else 1


def _stale_claim(job, now):
    """A "processing" job its worker abandoned (killed, hung, Mac asleep)."""
    if job.get("status") != "processing":
        return False
    since = job.get("processing_at") or job.get("requested_at")
    try:
        started = datetime.fromisoformat(since)
    except (TypeError, ValueError):
        return True
    return (now - started).total_seconds() > STALE_CLAIM_HOURS * 3600


def run_once(vault, model=None, translate=None, *, now=None, state_path=None,
             hostname=None, clock=None, probe=None, diarize=False):
    import phrase_audio  # not at the top: the Local AI package takes this file without phrase notes
    import phrase_notes
    vault = Path(vault).resolve()
    vault_files.check_format(vault, fresh=True)
    speech = {}  # the Studio speech session of this pass, opened by the first phrase-audio job
    clock = clock or (lambda: datetime.now(timezone.utc))
    supplied_now = now
    now = now if now is not None else clock()
    settings = files.load_ai_settings(vault)
    model = stt.resolve_whisper_model(settings, model)
    if translate is None:
        def translate(texts, source_lang, target, source_langs, context=None):
            identifier = settings.get("tasks", {}).get("translate", {}).get("connection")
            connection = next((entry for entry in settings.get("connections", [])
                               if entry["id"] == identifier), None)
            _, key = client.connection_credentials(connection)
            try:
                result = translation.translate(texts, source_lang, target, source_langs, settings=settings,
                                                context=context)
            except Exception as error:
                message = str(error).replace(key, "[redacted]") if key else str(error)
                raise ValueError(message) from None
            translate.last_model = translation.translate.last_model
            return result
    state_path = Path(state_path).expanduser() if state_path is not None else app_paths.workers_dir() / "transcribe-state.json"
    state = files._read_json(state_path)
    try:
        requested_at = files._read_json(vault / "_system/jobs/process-now.json").get("requested_at")
        force = bool(requested_at) and requested_at != state.get("last_process_now")
        shots.prune_screenshot_backlog(vault, now)
        sweep(vault, now, state, force=force)
        if client._llm_configured(settings):
            phrase_notes.sweep(vault, now, state, force=force)
        if force:
            state["last_process_now"] = requested_at
        vault_files.write_json(state_path, state)
        # Read once, before any job runs: a translation requeued by a transcript in this pass waits for the next one.
        jobs = [(kind, path, files._job(path))
                for kind in ("transcripts", "translations", "phrases", "phrase-audio")
                for path in sorted((vault / "_system/jobs" / kind).glob("*.json"))]
        jobs.sort(key=lambda item: _job_rank(item[0], item[2]))
        for kind, job_path, job in jobs:
            if job.get("status") != "queued" and not _stale_claim(job, now):
                continue
            try:
                job["status"] = "processing"
                job["processing_at"] = now.astimezone(timezone.utc).isoformat()
                vault_files.write_json(job_path, job)
                note = files._vault_path(vault, job["note"])
                finish = None
                if kind == "phrases":
                    phrase_notes.run_job(vault, job, settings)
                    updated_note = None  # the daily note is only read
                elif kind == "phrase-audio":
                    phrase_audio.run_job(vault, job, speech)
                    updated_note = None
                elif kind == "translations" and job.get("screenshot"):
                    shots.screenshot_translation(note, job, translate, settings)
                    updated_note = None  # written there already
                elif kind == "transcripts" and job.get("engine") != "v1":
                    asked = job.get("lang")
                    updated_note, sidecar_path, lines, language = stages.transcribe_v2_job(
                        vault, job, note, model, settings)
                    finish = (sidecar_path, lines)
                    job["lang"] = language
                    job["langs"] = [language] if language else []
                else:
                    with note.open(encoding="utf-8", newline="") as stream:
                        note_text = stream.read()
                    if kind == "transcripts":
                        audio = files._vault_path(vault, job["audio"])
                        identifier = settings.get("tasks", {}).get("transcribe", {}).get("connection") or "studio"
                        connection = next((entry for entry in settings.get("connections", [])
                                           if entry["id"] == identifier), None)
                        job["engine"] = "local"
                        job.pop("studio_error", None)
                        if connection:
                            key = None
                            try:
                                base, key = client.connection_credentials(connection)
                                segments, language, languages = stt.transcribe_studio(
                                    audio, base, key, lang=job.get("lang") or None)
                                job["engine"] = "studio"
                            except Exception as error:
                                job["studio_error"] = str(error).replace(key, "[redacted]") if key else str(error)
                        if job["engine"] == "local":
                            segments, language, languages = stt.transcribe_local(
                                audio, model, lang=job.get("lang") or None,
                                diarize=diarize or job.get("diarize") is True,
                                studio_failed=connection is not None)
                        # Read again after the model ran: a user edit made meanwhile is part of the note now.
                        updated_note = files.apply_transcript(files.read_note(note), segments)
                        job["lang"] = language
                        job["langs"] = languages
                    else:
                        job.pop("review_error", None)
                        segments_sidecar = audio_v2.sidecar_path(vault, job["audio"])
                        sidecar = audio_v2.load_sidecar(segments_sidecar)
                        translations = sidecar.setdefault("translations", {})
                        source_langs = job.get("source_langs", [job["source_lang"]])
                        context = translation.translation_context(sidecar)
                        updated_note, lines = translation.apply_translation(
                            note_text, job["source_lang"], job["target"], translate, source_langs,
                            previous=translation.translation_lines(translations.get(job["target"])),
                            reread=lambda: files.read_note(note),
                            context=context)
                        translations[job["target"]] = {"lines": lines, "scores": {}}
                if updated_note is not None:
                    vault_files.write_text(note, updated_note)
                if finish is not None:
                    audio_v2.finish_transcript(*finish)
                    # Studio's detection hears the first seconds only ("Hi Teo, bom dia" came back pt for an
                    # English message), so the transcript text decides unless the user chose the language. Asked
                    # after the note is written: what is typed while the model answers is not overwritten.
                    if not asked:
                        translation.detect_transcript_language(job, *finish, settings)
                    stages.context_stage(vault, job, note, *finish, settings, translate)
                    stages.arbitration_stage(note, finish[0], settings)
                if kind == "translations" and not job.get("screenshot"):
                    review_error = translation.review_translation(note, sidecar, job["target"], source_langs, settings, context)
                    if review_error:
                        job["review_error"] = review_error
                    audio_v2.save_sidecar(segments_sidecar, sidecar)
                    if getattr(translate, "last_model", None) is not None:
                        job["llm"] = translate.last_model
                if kind == "transcripts":
                    requeue_translations(vault, job)
                job["status"] = "done"
                job["finished_at"] = datetime.now(timezone.utc).isoformat()
                job.pop("error", None)
            except Exception as error:
                job["status"] = "failed"
                job["error"] = str(error)
            vault_files.write_json(job_path, job)
    finally:
        phrase_audio.close(speech)
        heartbeat.write_heartbeat(vault, settings, state, state_path,
                        supplied_now if supplied_now is not None else clock(),
                        hostname or socket.gethostname, probe or client.probe_connection)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--vault", required=True, type=Path)
    parser.add_argument("--once", required=True, action="store_true")
    parser.add_argument("--model", default=None)
    parser.add_argument("--diarize", action="store_true", help="Label speakers using ECAPA embeddings")
    parser.add_argument("--state", type=Path, default=None)
    args = parser.parse_args(argv)
    run_once(args.vault, model=args.model, state_path=args.state, diarize=args.diarize)


if __name__ == "__main__":
    main()
