"""Translation of the text in screenshots."""

from datetime import datetime, timedelta
from itertools import groupby
from pathlib import Path
import re

import audio_v2
import transcribe_files as files
import transcribe_translation as translation
import vault_files

SCREENSHOT_REVIEW_SECONDS = 600  # one screenshot translation spends at most this long on retranslating weak lines
SCREENSHOT_AUTO_DAYS = 7  # screenshots dated within this many days get translations automatically


def screenshot_is_recent(note_text, today):
    """True when the note's header `date:` is within SCREENSHOT_AUTO_DAYS before `today` (or on it)."""
    match = re.search(r'^\s*date:\s*"(\d{4}-\d{2}-\d{2})"', note_text, re.MULTILINE)
    if match is None:
        return False
    try:
        day = datetime.fromisoformat(match.group(1)).date()
    except ValueError:
        return False
    return today - timedelta(days=SCREENSHOT_AUTO_DAYS) <= day <= today


def screenshot_text_lines(note_text):
    """The OCR lines of a screenshot note's == Text section, unescaped; blank lines are skipped.

    OCR can loop and write one line hundreds of times (647 on 2026-12-22): more than three of the same line in a
    row count as one."""
    body = files._section_body(note_text, "== Text") or ""
    lines = [re.sub(r"\\(.)", r"\1", line.strip()) for line in body.splitlines() if line.strip()]
    kept = []
    for line, run in groupby(lines):
        run = list(run)
        kept += run if len(run) <= 3 else [line]
    return kept


def _drop_section_lines(note_text, heading, raws=None):
    """Removes the lines of `== heading` that are in `raws` (all of its lines when None)."""
    match = re.search(r"(^== " + re.escape(heading) + r"\r?\n)(.*?)(?=^== |\Z)", note_text, re.MULTILINE | re.DOTALL)
    if match is None:
        return note_text
    kept = "".join(line for line in match.group(2).splitlines(keepends=True)
                   if raws is not None and line.rstrip("\r\n") not in raws)
    return note_text[:match.start(2)] + kept + note_text[match.end(2):]


def screenshot_translation(note, job, translate, settings):
    """Screenshot translation job: the note's OCR lines become `== Translation <target>`, one `- 00:00` line each.

    The section is merged like an audio translation (merge_section), so a line the user edited keeps its text
    on a re-run. job["lines"] keeps the section's lines between runs; then the review scores them. The note is
    written; the job gets lines, scores, llm and review_error."""
    target, lang = job["target"], job["lang"]
    heading = f"Translation {target}"
    source = screenshot_text_lines(files.read_note(note))
    translated = iter(translate(source, lang, target, [lang]) if source else [])
    # Read again after the model ran: a user edit made meanwhile is part of the note now.
    note_text = files.read_note(note)
    previous = job.get("lines")
    if files._section_body(note_text, f"== {heading}") is None:
        previous = None  # the section was removed on purpose: regenerate, do not keep "deleted" lines
    if previous is None:
        note_text = _drop_section_lines(note_text, heading)  # merge_section would keep them as user lines
    queue = list(previous or [])
    built = []
    for text in source:
        text = next(translated)
        old = queue.pop(0) if queue else None
        if old is not None and old.get("status") in ("user", "deleted"):
            built.append(old)
            continue
        built.append({"start": 0.0, "kind": "speech", "text": text, "source": text, "status": "ok",
                      "doubt_mark": False, "rendered": dict(old.get("rendered", {})) if old else {}})
    # Machine lines of the last run that no source line produces any more leave the section.
    stale = {old["rendered"][heading] for old in queue
             if old.get("status") not in ("user", "deleted") and heading in old.get("rendered", {})}
    if stale:
        note_text = _drop_section_lines(note_text, heading, stale)
    note_text, lines = audio_v2.merge_section(note_text, heading, built)
    vault_files.write_text(note, note_text)
    sidecar = {"translations": {target: {"lines": lines, "scores": {}}}}
    job["review_error"] = translation.review_translation(note, sidecar, target, [lang], settings, None,
                                             max_seconds=SCREENSHOT_REVIEW_SECONDS)
    if job["review_error"] is None:
        job.pop("review_error")
    job["lines"] = sidecar["translations"][target]["lines"]
    job["scores"] = sidecar["translations"][target]["scores"]
    if getattr(translate, "last_model", None) is not None:
        job["llm"] = translate.last_model


def prune_screenshot_backlog(vault, now):
    """Deletes queued screenshot translation jobs the sweep created (`auto`) for screenshots older than the
    window. Explicit requests, and jobs past queued, stay. Returns the number deleted."""
    vault = Path(vault).resolve()
    today = now.astimezone().date()
    removed = 0
    for path in sorted((vault / "_system/jobs/translations").glob("*.json")):
        job = files._read_json(path)
        if not (job.get("screenshot") and job.get("auto") is True and job.get("status") == "queued"):
            continue
        try:
            text = files.read_note(files._vault_path(vault, job.get("note", "")))
        except (ValueError, OSError):
            text = ""
        if not screenshot_is_recent(text, today):
            path.unlink()
            removed += 1
    return removed
