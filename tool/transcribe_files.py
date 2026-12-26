"""What the parts of the transcription worker share: notes, settings and job files, and how a transcript is written."""

import hashlib
import json
from pathlib import Path
import re

import vault_files

FAILED_TRANSLATION = "[sem tradução]"  # written for a line the model could not translate
LANGUAGE_NAMES = {"ru": "Russian", "en": "English", "pt": "Portuguese"}


def escape_markup(s):
    # A backtick opens raw text and `<` a label: OCR text with ``` broke notes (W45.26).
    return "".join("\\" + char if char in "\\#[]$*_@`<>~" else char for char in s)


def format_ts(seconds):
    minutes, seconds = divmod(int(seconds), 60)
    return f"{minutes:02d}:{seconds:02d}"


def render_section(segments):
    return "== Transcript\n\n" + "".join(
        f"- {format_ts(start)} " + (f"[{speaker[0]}] " if speaker else "") +
        f"{escape_markup(text)}\n" for start, text, *speaker in segments
    )


def section_bounds(lines, title):
    """(first line, line after the last) of the section with the heading line `title`, or None."""
    for start, line in enumerate(lines):
        if line.rstrip("\r\n") == title:
            end = start + 1
            while end < len(lines) and not lines[end].startswith("== "):
                end += 1
            return start, end
    return None


def apply_transcript(note_text, segments):
    section = render_section(segments)
    lines = note_text.splitlines(keepends=True)
    if found := section_bounds(lines, "== Transcript"):
        return "".join(lines[:found[0]]) + section + "".join(lines[found[1]:])
    separator = "" if not note_text or note_text.endswith("\n\n") else (
        "\n" if note_text.endswith("\n") else "\n\n"
    )
    return note_text + separator + section


_REPEAT = re.compile(r"(\S.{0,60}?[.!?…])(?:\s+\1){2,}")


def collapse_repeats(text):
    """A phrase repeated three or more times in a row is kept once, then '…'."""
    return _REPEAT.sub(r"\1 …", text)


def _vault_path(vault, relative):
    path = (vault / relative).resolve()
    if Path(relative).is_absolute() or not path.is_relative_to(vault):
        raise ValueError(f"Path must be inside the vault: {relative}")
    return path


def read_note(note):
    with note.open(encoding="utf-8", newline="") as stream:  # newline="": CRLF notes stay CRLF
        return stream.read()


def _read_json(path):
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
        return value if isinstance(value, dict) else {}
    except (FileNotFoundError, ValueError):
        return {}


def _settings_path_for(shared_path):
    local_path = shared_path.with_suffix(".local.json")
    return local_path if local_path.exists() else shared_path


def load_ai_settings(vault):
    """Read the supported settings schema, ignoring malformed/unknown fields."""
    try:
        value = _read_json(_settings_path_for(Path(vault) / "_system/settings/ai.json"))
    except OSError:
        return {}
    if value.get("schema") != 1:
        return {}
    tasks = value.get("tasks")
    tasks = tasks if isinstance(tasks, dict) else {}
    clean_tasks = {}
    for name in ("transcribe", "translate", "phrases"):
        task = tasks.get(name)
        if isinstance(task, dict):
            clean_tasks[name] = {key: item for key, item in task.items()
                                 if key in ("quality", "model", "connection")
                                 and isinstance(item, str) and item}
            if isinstance(task.get("priority"), list):
                clean_tasks[name]["priority"] = [item for item in task["priority"] if isinstance(item, str)]
    connections = value.get("connections")
    connections = connections if isinstance(connections, list) else []
    return {"schema": 1, "tasks": clean_tasks,
            "connections": [entry for entry in connections if isinstance(entry, dict)
                            and isinstance(entry.get("id"), str) and entry["id"]
                            and isinstance(entry.get("url"), str) and entry["url"]]}


def _job(path):
    """A job file, or {} for one that is broken or that sync has not finished: the others still run."""
    text = vault_files.read_text(path)
    try:
        job = json.loads(text) if text is not None else {}
    except ValueError as error:
        print(f"job {path.name} skipped: {error}", flush=True)
        return {}
    return job if isinstance(job, dict) else {}


def _has_pending_jobs(vault):
    for kind in ("transcripts", "translations"):
        for path in (vault / "_system/jobs" / kind).glob("*.json"):
            if _read_json(path).get("status") in ("queued", "processing"):
                return True
    return False


def _job_file(vault, kind, key):
    return vault / "_system/jobs" / kind / (hashlib.sha1(key.encode("utf-8")).hexdigest() + ".json")


def _section_body(text, heading):
    """The body of `== heading` in a note, or None when the note has no such section."""
    match = re.search(r"^" + re.escape(heading) + r"\r?$(.*?)(?=^== |\Z)", text, re.MULTILINE | re.DOTALL)
    return match.group(1) if match else None
