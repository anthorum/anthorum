# /// script
# requires-python = ">=3.11"
# dependencies = ["av==17.0.1"]
# ///
"""Local AI for Anthorum: reads screenshots, writes down recordings and translates both, with Ollama on this computer.

The package testers get (tool/build_local_ai.py, docs/modules/workers/local-ai.md). `start` asks a few questions the
first time, then works until its window is closed. `once` does one round, `remove` puts the vault's settings back. Nothing is sent anywhere but to Ollama on this computer.
"""
import argparse
import array
import base64
import contextlib
import hashlib
import io
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import wave
from datetime import datetime, timezone
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE / "lib"), str(HERE.parent)]  # in the package, in the repository

import app_paths  # noqa: E402
import audio_v2  # noqa: E402
import transcribe_files as files  # noqa: E402
import transcribe_heartbeat as heartbeat  # noqa: E402
import transcribe_model as client  # noqa: E402
import transcribe_screenshots as shots  # noqa: E402
import transcribe_translation as translation  # noqa: E402
import transcribe_worker as worker  # noqa: E402
import typst_text  # noqa: E402
import vault_files  # noqa: E402

OLLAMA = os.environ.get("ANTHORUM_OLLAMA", "http://127.0.0.1:11434")
OLDEST_OLLAMA = (0, 33, 3)  # the first version whose gemma4 hears
CONNECTION = "ollama-here"
GB = 1024 ** 3
# (memory of the computer in GB, model for pictures and text, model for speech, download in GB)
# Speech is e2b everywhere: measured on 25 Dec 2026 it heard better than 12b, which drops and invents facts.
MODELS = ((22, "gemma4:12b", "gemma4:e2b", 16), (14, "gemma4:e4b", "gemma4:e2b", 17), (0, "gemma4:e2b", "gemma4:e2b", 8))
LANGUAGES = {"en": "English", "pt": "Portuguese", "ru": "Russian", "uk": "Ukrainian", "es": "Spanish",
             "fr": "French", "de": "German", "it": "Italian"}
IMAGES = {".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".webp": "image/webp"}
SOUNDS = {".m4a", ".aac", ".mp3", ".wav", ".ogg", ".opus", ".flac"}
DROPS, DROPS_OUT = "_system/drops", "_system/drops-out"  # packages/anthorum_core/lib/src/family_drops.dart
RATE = 16000
CHUNK, CHUNK_LEAST = 25, 12  # seconds; a cut falls on the quietest moment between the two
REST = array.array("h", bytes(RATE))  # half a second of quiet: without it the last word of a recording is often lost
SILENCE = 120  # a piece whose loudest tenth of a second is below this (of 32767) holds no speech
TRIES = 3
LOCK_PORT = 47811
READ_PROMPT = ("Write all readable text in this picture exactly as it is, line by line, in its own language. "
               "Text only. If there is no text, reply with the one word NOTHING.")
ABOUT_PROMPT = ('Describe this screenshot in LANGUAGE. Reply with one JSON object: {"title": at most 8 words in '
                'LANGUAGE, "description": one sentence in LANGUAGE}.')
SPOKEN_PROMPT = ("Which languages are spoken in this transcript? Reply with one JSON object: "
                 '{"languages": [ISO 639-1 codes, the most used first]}. Leave out a language with only a name or '
                 "a single word.\n\n")
SIGNS = {"rightarrow": "→", "to": "→", "leftarrow": "←", "leftrightarrow": "↔", "uparrow": "↑", "downarrow": "↓",
         "times": "×", "bullet": "•", "checkmark": "✓"}
UNREAD = re.compile(r'^  title: "Not read: ', re.M)  # the note of a file that failed; sent again, it is read again
REFUSAL = re.compile(r"\W*(?:i['’]?m |i am )?sorry\b.{0,40}\b(?:can(?:no|['’])t|unable)\b.{0,40}\b(?:audio|transcri)", re.I | re.S)
AUTO_TITLE = re.compile(r"^(screen ?shot|screenshot|img|image|photo|signal|whatsapp|captura|снимок|скриншот|"
                        r"bildschirmfoto|capture|schermata)?[\W_\d]*(at|em|às|в|um|à|alle|am|pm|wa)?[\W_\d]*(am|pm)?$", re.I)


class Stop(Exception):
    """A problem the person can solve; its text is shown as it is."""


def say(text=""):
    print(text, flush=True)


def ask(question, default=""):
    try:
        return input(f"{question} ").strip() or default
    except EOFError:
        return ""  # nobody is there to answer: that is no yes


# --- Ollama ---------------------------------------------------------------------------------------------------------

def call(path, payload=None, *, method=None, timeout=900):
    data = None if payload is None else json.dumps(payload).encode("utf-8")
    request = Request(OLLAMA + path, data=data, method=method, headers={"Content-Type": "application/json"})
    try:
        with urlopen(request, timeout=timeout) as response:
            return json.loads(response.read() or b"{}")
    except HTTPError as error:
        raise ValueError(f"Ollama: {error.read().decode('utf-8', 'replace')[:300] or error}") from None


def away(error):
    """Ollama is gone. An answer with an error code is about the one file or job."""
    return isinstance(error, URLError) and not isinstance(error, HTTPError)


def stop_if_away(error):
    if away(error):
        raise Stop(f"Ollama stopped answering ({error.reason}).") from None


def ollama_version():
    """The running Ollama's version as numbers, or None when it does not answer."""
    try:
        found = re.findall(r"\d+", call("/api/version", timeout=5).get("version", ""))
    except (OSError, ValueError):
        return None
    return tuple(int(part) for part in found[:3])


def ollama_program():
    places = [shutil.which("ollama")]
    if sys.platform == "win32":
        places.append(Path(os.environ.get("LOCALAPPDATA", "")) / "Programs/Ollama/ollama.exe")
    if sys.platform == "darwin":
        places.append("/Applications/Ollama.app/Contents/Resources/ollama")
    return next((str(place) for place in places if place and Path(place).is_file()), None)


def start_ollama():
    """Starts an installed Ollama and waits until it answers."""
    program = ollama_program()
    if not program:
        return None
    if sys.platform == "darwin" and Path("/Applications/Ollama.app").exists():
        subprocess.run(["open", "-g", "-a", "Ollama"], check=False)
    else:
        flags = {"creationflags": 0x08000008} if sys.platform == "win32" else {"start_new_session": True}
        subprocess.Popen([program, "serve"], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, **flags)
    for _ in range(60):
        if version := ollama_version():
            return version
        time.sleep(1)
    return None


def download(url, target):
    with urlopen(url, timeout=60) as response, open(target, "wb") as file:
        total, done, shown = int(response.headers.get("Content-Length") or 0), 0, -1
        while block := response.read(1 << 20):
            file.write(block)
            done += len(block)
            if total and done * 20 // total != shown:
                shown = done * 20 // total
                print(f"\r  {done * 100 // total} %", end="", flush=True)
    say()


def install_ollama():
    """The maker's own installer, for this user, without a restart."""
    if sys.platform not in ("win32", "darwin"):
        raise Stop("Install Ollama from https://ollama.com/download, then start this again.")
    with tempfile.TemporaryDirectory() as folder:
        if sys.platform == "win32":
            setup = Path(folder) / "OllamaSetup.exe"
            download("https://ollama.com/download/OllamaSetup.exe", setup)
            if subprocess.run([str(setup), "/SILENT", "/NORESTART"], check=False).returncode:
                raise Stop("Ollama's installer did not finish. Install it from https://ollama.com/download, "
                           "then start this again.")
        else:
            packed = Path(folder) / "Ollama.zip"
            download("https://ollama.com/download/Ollama-darwin.zip", packed)
            subprocess.run(["ditto", "-x", "-k", str(packed), folder], check=True)
            subprocess.run(["ditto", str(Path(folder) / "Ollama.app"), "/Applications/Ollama.app"], check=True)


def ready_ollama():
    version = ollama_version() or start_ollama()
    if version is None:
        say("Ollama, the free program that runs the models, is not on this computer yet.")
        if ask("Install it from ollama.com now? [Y/n]", "y").lower()[:1] != "y":
            raise Stop("Nothing was installed.")
        install_ollama()
        version = ollama_version() or start_ollama()
    if version is None:
        raise Stop("Ollama does not answer. Open Ollama, then start this again.")
    if version < OLDEST_OLLAMA:
        raise Stop(f"Ollama {'.'.join(map(str, version))} is too old for recordings. Update it "
                   "(https://ollama.com/download), then start this again.")


def installed_models():
    return {model["name"] for model in call("/api/tags", timeout=30).get("models", [])}


def pull(model):
    """Downloads a model with a progress line; Ollama goes on where a broken download stopped."""
    request = Request(OLLAMA + "/api/pull", data=json.dumps({"model": model}).encode(),
                      headers={"Content-Type": "application/json"})
    shown = None
    with urlopen(request, timeout=900) as response:
        for line in response:
            step = json.loads(line)
            if step.get("error"):
                raise Stop(f"{model} was not downloaded: {step['error']}")
            if step.get("total"):
                part = f"{step.get('completed', 0) / GB:.1f} of {step['total'] / GB:.1f} GB"
                if part != shown:
                    print(f"\r  {model}: {part}   ", end="", flush=True)
                    shown = part
    say()


def chat(model, prompt, picture=None, *, as_json=False, tokens=3000):
    content = [{"type": "text", "text": prompt}]
    if picture:
        data = base64.b64encode(picture.read_bytes()).decode("ascii")
        content.append({"type": "image_url", "image_url": {"url": f"data:{IMAGES[picture.suffix.lower()]};base64,{data}"}})
    payload = {"model": model, "temperature": 0, "max_tokens": tokens, "reasoning_effort": "none",
               "messages": [{"role": "user", "content": content}]}
    if as_json:
        payload["response_format"] = {"type": "json_object"}
    return (call("/v1/chat/completions", payload)["choices"][0]["message"]["content"] or "").strip()


def hear(model, sound):
    """The words in one WAV piece."""
    line = os.urandom(16).hex()
    parts = "".join(f'--{line}\r\nContent-Disposition: form-data; name="{name}"\r\n\r\n{value}\r\n'
                    for name, value in (("model", model), ("response_format", "json")))
    body = (parts + f'--{line}\r\nContent-Disposition: form-data; name="file"; filename="a.wav"\r\n'
            "Content-Type: audio/wav\r\n\r\n").encode() + sound + f"\r\n--{line}--\r\n".encode()
    request = Request(OLLAMA + "/v1/audio/transcriptions", data=body,
                      headers={"Content-Type": f"multipart/form-data; boundary={line}"})
    try:
        with urlopen(request, timeout=900) as response:
            return json.load(response)["text"].strip()
    except HTTPError as error:
        raise ValueError(f"Ollama: {error.read().decode('utf-8', 'replace')[:300] or error}") from None


# --- Recordings -----------------------------------------------------------------------------------------------------

def samples_of(path):
    """A recording as 16 kHz mono samples; av carries its own decoder, so nothing else has to be installed."""
    out = decoded(path)
    if not out and path.suffix.lower() == ".aac":
        out = decoded(path, "aac")  # some raw .aac files are not recognised by their content
    if not out:
        raise ValueError("The recording is empty or can't be read")
    return out


def decoded(path, form=None):
    import av
    out = array.array("h")
    with av.open(str(path), format=form) as file:
        if not file.streams.audio:
            raise ValueError("No sound in this file")
        resampler = av.AudioResampler(format="s16", layout="mono", rate=RATE)
        for frame in file.decode(audio=0):
            for part in resampler.resample(frame):
                out.frombytes(bytes(part.planes[0])[:part.samples * 2])
        for part in resampler.resample(None):
            out.frombytes(bytes(part.planes[0])[:part.samples * 2])
    return out


def pieces(samples):
    """[(start, end)] in samples: at most CHUNK seconds, cut where it is quietest; silent pieces are left out."""
    step = RATE // 10
    loud = []
    for at in range(0, len(samples), step):
        part = samples[at:at + step:4]
        loud.append((sum(value * value for value in part) / len(part)) ** 0.5)
    found, start = [], 0
    while start < len(loud):
        end = min(start + CHUNK * 10, len(loud))
        if end < len(loud):
            first = start + CHUNK_LEAST * 10
            end = min(range(first, end), key=lambda i: (loud[i], -i)) + 1
        if max(loud[start:end]) >= SILENCE:
            found.append((start * step, min(end * step, len(samples))))
        start = end
    return found


def wav(samples):
    data = io.BytesIO()
    with wave.open(data, "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(RATE)
        file.writeframes(samples.tobytes())
    return data.getvalue()


def words_of(path, config):
    """What is said in a recording: [(seconds, sentence)]"""
    samples = samples_of(path)
    segments = []
    for start, end in pieces(samples):
        text = files.collapse_repeats(hear(config["speech"], wav(samples[start:end] + REST)))
        if text and not REFUSAL.match(text) and not audio_v2.is_hallucination(text):
            segments += audio_v2.sentence_lines(start / RATE, end / RATE, text)
    if not segments:
        raise ValueError("No speech was heard in this recording")
    return segments


def write_down(vault, job, config):
    """A transcript job: the recording's words, with times, in the note's Transcript section."""
    note = files._vault_path(vault, job["note"])
    segments = words_of(files._vault_path(vault, job["audio"]), config)
    languages = [job["lang"]] if job.get("lang") else languages_of("\n".join(text for _, text in segments), config)
    text = files.read_note(note)  # read after the model ran: an edit made meanwhile stays
    if audio_v2.section_has_lines(text, "Transcript"):
        audio_v2.backup_legacy_note(vault, job["audio"], text)
    vault_files.write_text(note, files.apply_transcript(text, segments))
    job.update(lang=languages[0] if languages else None, langs=languages, engine="ollama", model=config["speech"])


def languages_of(text, config):
    """The languages of a transcript: in a mixed one, a line may stay as it is in a translation."""
    try:
        found = json.loads(chat(config["text"], SPOKEN_PROMPT + text[:4000], as_json=True, tokens=100))["languages"]
        found = [code.lower() for code in found if re.fullmatch(r"[A-Za-z]{2}", code)]
    except (ValueError, KeyError, TypeError):
        found = []
    return list(dict.fromkeys(found)) or [code for code in [language_of(text, config)] if code]


def language_of(text, config):
    try:
        return translation.detect_language(text, worker_settings(config))
    except (ValueError, OSError):
        return None


# --- Translation ----------------------------------------------------------------------------------------------------

def worker_settings(config):
    return {"schema": 1, "connections": [connection()],
            "tasks": {"translate": {"connection": CONNECTION, "model": config["text"]}, "transcribe": {}}}


def translator(config):
    settings = worker_settings(config)

    def translate(texts, source, target, sources=None, context=None):
        return translation.translate(texts, source, target, sources, settings=settings, context=context)

    return translate


def translate_job(vault, job, config):
    settings, translate = worker_settings(config), translator(config)
    note = files._vault_path(vault, job["note"])
    if job.get("screenshot"):
        if job.get("lang") in (None, "", "auto"):
            job["lang"] = language_of("\n".join(shots.screenshot_text_lines(files.read_note(note))), config) or "auto"
        shots.screenshot_translation(note, job, translate, settings)
    else:
        path = audio_v2.sidecar_path(vault, job["audio"])
        kept = audio_v2.load_sidecar(path)
        translations = kept.setdefault("translations", {})
        text, lines = translation.apply_translation(
            files.read_note(note), job["source_lang"], job["target"], translate,
            job.get("source_langs") or [job["source_lang"]],
            previous=translation.translation_lines(translations.get(job["target"])), reread=lambda: files.read_note(note))
        vault_files.write_text(note, text)
        translations[job["target"]] = {"lines": lines, "scores": {}}
        audio_v2.save_sidecar(path, kept)
    job["llm"] = config["text"]


# --- Screenshots ----------------------------------------------------------------------------------------------------

def escape(text):
    return "\n".join(re.sub(r"([\\#$*_`<>@=\[\]~/+-])", r"\\\1", line.rstrip()) for line in text.splitlines())


def picture_of(vault, text):
    """The picture a screenshot note shows, or None."""
    for found in re.finditer(r'\bimage\(\s*"((?:\\.|[^"\\])*)"', text):
        try:
            path = files._vault_path(vault, re.sub(r"\\(.)", r"\1", found[1]).lstrip("/"))
        except ValueError:
            continue
        if path.suffix.lower() in IMAGES and path.is_file():
            return path
    return None


def unread_screenshots(vault):
    """Screenshot notes without a Text section, newest first, with their picture."""
    found = []
    for note in (vault / "screenshots").rglob("*.typ"):
        text = vault_files.read_text(note)
        if text is None or files._section_body(text, "== Text") is not None:
            continue
        header, _ = vault_files.split_header(text)
        if not re.search(r'\bkind:\s*"screenshot"', header):
            continue
        if picture := picture_of(vault, text):
            day = re.search(r'\bdate:\s*"([\d-]+)"', header)
            found.append((day[1] if day else "", note, picture))
    return [(note, picture) for _, note, picture in sorted(found, key=lambda item: (item[0], str(item[1])), reverse=True)]


def with_title(text, title):
    """The note with `title`, when its own is only a file name such as "Screenshot 2026-12-25 at 10.00"."""
    header, _ = vault_files.split_header(text)
    old = re.search(r'\btitle:\s*"((?:\\.|[^"\\])*)"', header)
    if not title or not old or not AUTO_TITLE.match(old[1]):
        return text
    new = title.replace("\\", "\\\\").replace('"', '\\"')
    return text.replace(header, header[:old.start()] + f'title: "{new}"' + header[old.end():], 1)


def look_at(picture, config):
    """(text in the picture, its language, title, one sentence about it)"""
    seen = chat(config["text"], READ_PROMPT, picture)
    seen = re.sub(r"\A```\w*\n|\n?```\Z", "", seen).strip()
    for name, sign in SIGNS.items():  # the models write an arrow in a picture as a formula
        seen = re.sub(rf"\$\s*\\{name}\s*\$", sign, seen)
    if seen.strip(" .").upper() == "NOTHING":
        seen = ""
    language = language_of(seen, config) if seen else None
    name = LANGUAGES.get(language, language or "English")
    try:
        about = json.loads(chat(config["text"], ABOUT_PROMPT.replace("LANGUAGE", name), picture, as_json=True, tokens=400))
        about = about if isinstance(about, dict) else {}
    except ValueError:
        about = {}  # the text is what counts; the title and the sentence are extra
    title, description = (" ".join(str(about.get(key) or "").split()) for key in ("title", "description"))
    return seen, language, title[:120], description


def read_screenshot(vault, note, picture, config):
    seen, language, title, description = look_at(picture, config)
    text = files.read_note(note)
    if files._section_body(text, "== Text") is not None:
        return
    text = with_title(text, title)
    if description and files._section_body(text, "== Description") is None:
        text = text.rstrip("\n") + f"\n\n== Description\n\n{escape(description)}\n"
    vault_files.write_text(note, text.rstrip("\n") + f"\n\n== Text\n\n{escape(seen)}\n")
    if not language:
        return
    if not shots.screenshot_is_recent(text, datetime.now().date()):
        return  # an old one is translated when the person asks for it in the app
    name = note.relative_to(vault).as_posix()
    for target in config["languages"]:
        path = files._job_file(vault, "translations", name + "\n" + target)
        if target != language and not path.exists():
            vault_files.write_json(path, {"note": name, "target": target, "lang": language, "screenshot": True,
                                          "requested_at": stamp(), "status": "queued", "auto": True})


# --- What other people's phones sent ---------------------------------------------------------------------------------

def waiting_drops(vault):
    """[(file, note)] a phone sent over a live share (docs/sharing.md, Family AI) that has no note yet, or was sent
    again after "Not read". A file whose note is written is deleted: it belongs to the sender."""
    found = []
    for file in sorted((vault / DROPS).glob("*/*/*")):
        if file.name.startswith(".") or not file.is_file() or file.suffix.lower() not in {*IMAGES, ".heic", *SOUNDS}:
            continue
        note = vault / DROPS_OUT / file.parent.parent.name / file.parent.name / f"{file.stem}.typ"
        if note.exists() and not UNREAD.search(vault_files.read_text(note) or ""):
            file.unlink()
        else:
            found.append((file, note))
    return found


def sent_title(file):
    """The file's name without the six characters the phone adds."""
    return re.sub(r"-[0-9a-f]{6}$", "", file.stem)


def drop_note(file, title, kind, body):
    stem = re.sub(r"[^a-z0-9-]+", "-", file.stem.lower()).strip("-") or "file"
    return (
        # Every vault has this name of the helper, also one made by an older app.
        '#import "/_system/tylog.typ" as tylog\n\n#show: tylog.note.with(\n'
        f"  id: {typst_text.string('drop-' + stem)},\n  title: {typst_text.string(title)},\n  kind: \"{kind}\",\n"
        f'  date: "{datetime.now():%Y-%m-%d}",\n  tags: ("{kind}", ),\n  aliases: (),\n  project: none,\n'
        f"  properties: (\"source\": {typst_text.string(file.name)}, ),\n)\n\n{body.strip()}\n")


@contextlib.contextmanager
def untranslated(target):
    """The words are worth sending back without their translation."""
    try:
        yield
    except (ValueError, KeyError, RuntimeError, HTTPError) as error:
        say(f"       no translation into {target}: {error}")


def answer_drop(file, config):
    """The whole note for a picture or a recording someone sent, translations included."""
    if file.suffix.lower() in SOUNDS:
        segments = words_of(file, config)
        languages = languages_of("\n".join(text for _, text in segments), config)
        text = files.apply_transcript(drop_note(file, sent_title(file), "note", ""), segments)
        for target in config["languages"]:
            if languages != [target]:
                with untranslated(target):
                    text, _ = translation.apply_translation(text, languages[0] if languages else "auto", target,
                                                       translator(config), languages or None)
        return text
    if file.suffix.lower() not in IMAGES:
        raise ValueError("This kind of picture can't be read. Send a PNG or JPEG.")
    seen, language, title, description = look_at(file, config)
    body = (f"== Description\n\n{escape(description)}\n\n" if description else "") + f"== Text\n\n{escape(seen)}\n"
    text = drop_note(file, title or sent_title(file), "screenshot", body)
    with tempfile.TemporaryDirectory() as folder:
        note = Path(folder) / "note.typ"
        vault_files.write_text(note, text)
        for target in config["languages"] if language else ():
            if target != language:
                with untranslated(target):
                    shots.screenshot_translation(note, {"target": target, "lang": language}, translator(config),
                                                  worker_settings(config))
        return files.read_note(note)


def answer_drops(vault, config, failed):
    done = 0
    for file, note in waiting_drops(vault):
        name = file.relative_to(vault).as_posix()
        # Neither the name of the file nor the sender is shown: this window may be seen by others.
        say(f"{datetime.now():%H:%M}  from a phone  {'recording' if file.suffix.lower() in SOUNDS else 'picture'}")
        try:
            vault_files.write_text(note, answer_drop(file, config))
            say("       done")
            done += 1
        except (ValueError, OSError, KeyError, RuntimeError) as error:
            stop_if_away(error)
            failed[name] = failed.get(name, 0) + 1
            say(f"       failed: {error}")
            if failed[name] < TRIES:
                continue
            # The sender would wait for ever.
            vault_files.write_text(note, drop_note(file, f"Not read: {sent_title(file)}", "note",
                                                   escape(f"This file could not be read: {str(error)[:200]}")))
        failed.pop(name, None)
        file.unlink(missing_ok=True)
    return done


# --- One round ------------------------------------------------------------------------------------------------------

def stamp():
    return datetime.now(timezone.utc).isoformat()


def connection():
    return {"id": CONNECTION, "kind": "openai-compatible", "label": "Ollama on this computer", "url": OLLAMA + "/v1"}


def state_path(vault):
    return app_paths.workers_dir() / f"local-ai-{hashlib.sha1(str(vault).encode()).hexdigest()[:8]}.json"


def round_(vault, config, state):
    """Does all that waits; returns how many things it did. One failure never stops the others."""
    vault = Path(vault).resolve()
    vault_files.check_format(vault, fresh=True)
    translation.TRANSLATION_LANGS = tuple(config["languages"])
    files.LANGUAGE_NAMES = {**LANGUAGES, **files.LANGUAGE_NAMES}
    translation.TRANSLATION_WINDOW = 12  # a small computer answers short requests in time, with Ollama's usual memory
    translation.REVIEW = False
    done = 0
    failed = state.setdefault("failed", {})
    for note, picture in unread_screenshots(vault):
        name = note.relative_to(vault).as_posix()
        if failed.get(name, 0) >= TRIES:
            continue
        say(f"{datetime.now():%H:%M}  screenshot  {picture.name}")
        try:
            read_screenshot(vault, note, picture, config)
            say("       done")
            failed.pop(name, None)
            done += 1
        except (ValueError, OSError, KeyError) as error:
            stop_if_away(error)
            failed[name] = failed.get(name, 0) + 1
            say(f"       not read: {error}")
    done += answer_drops(vault, config, failed)
    worker.sweep(vault, datetime.now(timezone.utc), state, screenshots=False)
    for kind, word, run in (("transcripts", "recording", write_down), ("translations", "translation", translate_job)):
        for path in sorted((vault / "_system/jobs" / kind).glob("*.json")):
            job = files._read_json(path)
            if job.get("status") != "queued" and not worker._stale_claim(job, datetime.now(timezone.utc)):
                continue
            say(f"{datetime.now():%H:%M}  {word}  {job.get('note')}" + (f" > {job['target']}" if job.get("target") else ""))
            job.update(status="processing", processing_at=stamp(), host=socket.gethostname())
            vault_files.write_json(path, job)
            try:
                run(vault, job, config)
                job.update(status="done", finished_at=stamp())
                job.pop("error", None)
                say("       done")
                done += 1
            except Exception as error:
                if away(error):  # not the job's fault
                    vault_files.write_json(path, {**job, "status": "queued"})
                stop_if_away(error)
                # Every claimed job ends as done or failed.
                job.update(status="failed", error=str(error)[:300])
                say(f"       failed: {job['error']}")
            vault_files.write_json(path, job)
            if kind == "transcripts" and job["status"] == "done":
                worker.requeue_translations(vault, job)
    path = state_path(vault)
    heartbeat.write_heartbeat(vault, worker_settings(config), state, path, datetime.now(timezone.utc),
                           socket.gethostname, client.probe_connection)
    vault_files.write_json(path, state)
    return done


# --- Setting up and removing ----------------------------------------------------------------------------------------

def config_path():
    return app_paths.workers_dir() / "local-ai.json"


def memory_gb():
    try:
        if sys.platform == "win32":
            import ctypes

            class Status(ctypes.Structure):
                _fields_ = [("length", ctypes.c_ulong), ("load", ctypes.c_ulong)] + [
                    (name, ctypes.c_ulonglong) for name in ("total", "free", "ptotal", "pfree", "vtotal", "vfree", "x")]
            status = Status(length=ctypes.sizeof(Status))
            ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(status))
            return status.total / GB
        return os.sysconf("SC_PAGE_SIZE") * os.sysconf("SC_PHYS_PAGES") / GB
    except (OSError, ValueError, AttributeError):
        return 0


def models_for(memory):
    return next(row[1:] for row in MODELS if memory >= row[0])


def known_vaults():
    """The vaults the app on this computer knows."""
    entries = files._read_json(app_paths.support_dir() / "vaults.json").get("vaults") or []
    found = []
    for entry in entries if isinstance(entries, list) else []:
        storage = entry.get("storage") if isinstance(entry, dict) else None
        path = (storage if isinstance(storage, dict) else entry if isinstance(entry, dict) else {}).get("path")
        if path and (Path(path) / "_system").is_dir() and Path(path) not in found:
            found.append(Path(path))
    return found


def choose_vault():
    vaults = known_vaults()
    if len(vaults) == 1 and ask(f"Use the vault {vaults[0]}? [Y/n]", "y").lower().startswith("y"):
        return vaults[0]
    if len(vaults) > 1:
        for number, path in enumerate(vaults, 1):
            say(f"  {number}  {path}")
        answer = ask("Which vault? Type its number:")
        if answer.isdigit() and 1 <= int(answer) <= len(vaults):
            return vaults[int(answer) - 1]
    answer = ask("Drag the vault's folder into this window and press Enter:")
    if sys.platform != "win32":
        answer = re.sub(r"\\(.)", r"\1", answer)
    path = Path(answer.strip("\"'& ")).expanduser()
    if not answer or not (path / "_system").is_dir():
        raise Stop("That is not an Anthorum vault. Open Anthorum once to make a vault, then start this again.")
    return path


def choose_languages():
    say("Languages: " + ", ".join(f"{code} {name}" for code, name in LANGUAGES.items()))
    answer = ask("Translate into which? For example: en pt. Press Enter for none:")
    return [code for code in dict.fromkeys(re.findall(r"[a-z]{2}", answer.lower())) if code in LANGUAGES]


def write_settings(vault, config):
    """This computer's own copy of the AI and audio settings (.local.json, never synced). Returns what was there."""
    folder, before = Path(vault) / "_system/settings", {}
    for name, change in (("ai", ai_settings), ("processing", audio_settings)):
        own = folder / f"{name}.local.json"
        before[name] = own.read_text(encoding="utf-8") if own.exists() else None
        vault_files.write_json(own, change(files._read_json(own if own.exists() else folder / f"{name}.json"), config))
    return before


def ai_settings(value, config):
    value = {**value, "schema": 1}
    others = value.get("connections") if isinstance(value.get("connections"), list) else []
    value["connections"] = [connection()] + [one for one in others
                                             if not (isinstance(one, dict) and one.get("id") == CONNECTION)]
    tasks = dict(value["tasks"]) if isinstance(value.get("tasks"), dict) else {}
    for task, model in (("transcribe", "speech"), ("translate", "text"), ("screenshots", "text")):
        old = tasks.get(task) if isinstance(tasks.get(task), dict) else {}
        tasks[task] = {**{key: item for key, item in old.items() if key != "priority"},
                       "connection": CONNECTION, "model": config[model]}
    return {**value, "tasks": tasks}


def audio_settings(value, config):
    old = value.get("audio") if isinstance(value.get("audio"), dict) else {}
    return {**value, "schema": 1, "audio": {**old, "transcribe": True, "on_the_fly": True,
                                            "translate": bool(config["languages"]),
                                            "translate_to": config["languages"]}}


def set_up(args):
    say("Local AI for Anthorum: reads screenshots, writes down recordings, translates.")
    say("Everything runs on this computer. Your notes are not sent anywhere.\n")
    memory = memory_gb()
    text, speech, size = models_for(memory)
    if 0 < memory < 7.5:
        raise Stop(f"This computer has {memory:.0f} GB of memory. The smallest model needs 8 GB.")
    vault = Path(args.vault).resolve() if args.vault else choose_vault()
    if not (vault / "_system").is_dir():
        raise Stop(f"{vault} is not an Anthorum vault.")
    vault_files.check_format(vault)
    languages = args.languages.split() if args.languages is not None else choose_languages()
    ready_ollama()
    missing = [model for model in dict.fromkeys((text, speech)) if model not in installed_models()]
    if missing:
        models = Path(os.environ.get("OLLAMA_MODELS") or Path.home())
        free = shutil.disk_usage(models if models.exists() else Path.home()).free / GB
        if free < size + 5:
            raise Stop(f"The models need about {size} GB and {free:.0f} GB is free. Make room, then start this again.")
        say(f"\nDownloading the models, up to {size} GB. This happens once and can take an hour.")
        for model in missing:
            pull(model)
    config = {"vault": str(vault), "text": text, "speech": speech, "languages": languages, "pulled": missing}
    config["before"] = write_settings(vault, config)
    vault_files.write_json(config_path(), config)
    say("\nReady. In Anthorum, switch on Settings > Extensions > AI helpers.")
    return config


def remove():
    config = files._read_json(config_path())
    if not config:
        raise Stop("Local AI is not set up on this computer.")
    folder = Path(config["vault"]) / "_system/settings"
    for name, text in (config.get("before") or {}).items():
        own = folder / f"{name}.local.json"
        if text is None:
            own.unlink(missing_ok=True)
        elif folder.is_dir():
            vault_files.write_text(own, text)
    seen = re.sub(r"[^A-Za-z0-9_.-]", "_", socket.gethostname()).strip(".") or "unknown"  # as write_heartbeat names it
    (Path(config["vault"]) / f"_system/workers/{seen}.json").unlink(missing_ok=True)
    pulled = config.get("pulled") or []
    if pulled and ask(f"Delete the downloaded models too ({', '.join(pulled)})? [y/N]", "n").lower().startswith("y"):
        for model in pulled:
            with contextlib.suppress(OSError, ValueError):
                call("/api/delete", {"model": model}, method="DELETE")
    state_path(Path(config["vault"]).resolve()).unlink(missing_ok=True)
    config_path().unlink(missing_ok=True)
    say("Removed. Texts already written stay in your notes. You can delete this folder, and Ollama if you don't use it.")


# --- Commands -------------------------------------------------------------------------------------------------------

def only_one():
    """Two windows would do the same work twice."""
    lock = socket.socket()
    try:
        lock.bind(("127.0.0.1", LOCK_PORT))
    except OSError:
        raise Stop("Local AI is already running in another window.") from None
    return lock


def take_back(vault):
    """Jobs this computer had begun when its window was closed wait again."""
    for path in (vault / "_system/jobs").glob("trans*/*.json"):
        job = files._read_json(path)
        if job.get("status") == "processing" and job.get("host") == socket.gethostname():
            vault_files.write_json(path, {**job, "status": "queued"})


def work(config, once=False):
    vault = Path(config["vault"])
    if not vault.is_dir():
        raise Stop(f"The vault {vault} is not there. Connect its disk, or run Remove and set it up again.")
    path = state_path(vault.resolve())
    state = files._read_json(path) if path.exists() else {}
    take_back(vault)
    say("\nWorking. Leave this window open; close it to stop.\n")
    rested = False
    while True:
        try:
            done = round_(vault, config, state)
        except Stop as problem:
            if once:
                raise
            say(f"{problem} Trying again.")
            start_ollama()
            done = 0
        if once:
            return done
        if done:
            rested = False
        else:
            if not rested:
                say(f"{datetime.now():%H:%M}  All done. Waiting for new screenshots and recordings.")
                rested = True
            time.sleep(30)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("command", nargs="?", default="start", choices=("start", "once", "remove"))
    parser.add_argument("--vault", help="the vault's folder; asked when left out")
    parser.add_argument("--languages", help='languages to translate into, such as "en pt"; asked when left out')
    args = parser.parse_args(argv)
    for stream in (sys.stdout, sys.stderr):
        with contextlib.suppress(AttributeError, ValueError):
            stream.reconfigure(errors="replace")  # an old Windows console has no Cyrillic
    try:
        lock = only_one()
        with lock:
            if args.command == "remove":
                remove()
                return 0
            config = files._read_json(config_path()) if config_path().exists() else {}
            if not config or args.vault and Path(args.vault).resolve() != Path(config["vault"]):
                if config:
                    raise Stop(f"Local AI is set up for {config['vault']}. Run Remove first.")
                config = set_up(args)
            else:
                ready_ollama()
            work(config, once=args.command == "once")
    except Stop as problem:
        say(f"\n{problem}")
        return 1
    except KeyboardInterrupt:
        say("\nStopped.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
