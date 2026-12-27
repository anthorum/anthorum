"""Pure pieces of the audio-notes v2 transcript pipeline.

Speech map (voice activity -> chunks), hallucination filter, sentence lines, sidecar
merge, and the v2 passes. Studio is reached only through StudioSTT (every call under
a deadline); MacSTT is the guarded Mac fallback and the only local model load. The
worker (tool/transcribe_worker.py) owns jobs and note I/O.
"""

import base64
import difflib
import hashlib
import json
import math
import os
import re
import shutil
import subprocess
import tempfile
import time
import urllib.parse
import zlib
from pathlib import Path
from urllib.request import Request, urlopen

import transcribe_files as files
import transcribe_model as client
import transcribe_speech as stt
import typst_text
import vault_files
from transcribe_files import collapse_repeats, escape_markup, format_ts

SAMPLE_RATE = 16000
# Studio STT passes (Task 3 decision). Engine and model ids as /api/inference/audio/stt/* expects them.
PRIMARY = "whisper-large-v3-turbo"  # transformers engine; punctuated text
SECONDARY = "qwen3-asr-1.7b"        # mtmd engine; a different architecture
STUDIO_MODELS = {PRIMARY: ("transformers", "large-v3-turbo"), SECONDARY: ("mtmd", "qwen3-asr-1.7b")}
STUDIO_DEVICE = "gpu"
LOAD_CAP_S = 600
MAX_COMPRESSION = 2.4  # zlib ratio above this is looping text
SONG_MAX_COMPRESSION = 3.5  # song mode: a chorus repeats on purpose; only a runaway loop is looping text
MIN_CHARS_FOR_RATIO = 40
BLOCKLIST = re.compile(r"^(legendas?\b|subtitles? by|amara\.org|obrigad[oa]\.?$)", re.IGNORECASE)
SENTENCE_END = re.compile(r"[.!?…]+\s+")
MIN_WORDS = 3
GAP_TEXT = "[—]"
DOUBTFUL_PREFIX = "(?) "
NOTE_LINE = re.compile(r"^\s*-\s+(\d{1,3}):([0-5]\d)\s+(.+?)\s*$")
# A speech chunk whose two engines agree on less than this (agreement()) is doubtful.
# Set on the theatre sidecar 3efa2a81a7186a11d40eb0a34a974200b8daa505.json (2026-10-31): 151 speech
# chunks, all with asr_alt. 0.01 flags 20 of 151 = 13.2%: 18 chunks have no word in common, and 2 long
# chunks (300+ words) match once. 0.05 would flag 23 = 15.2%, just above the 10-15% target.
DOUBT_THRESHOLD = 0.01
# The (?) mark (_doubt_mark) needs arbitration to doubt the chunk and the engines to disagree this much.
# Measured on the theatre sidecar 3efa2a81a7186a11d40eb0a34a974200b8daa505.json (2026-10-31): 59 of 151 speech
# chunks end arbitration-doubtful; 12 of them have agreement < 0.3 (seven at 0.0), the other 47 are at 0.35 to 0.94.
DOUBT_MARK_THRESHOLD = 0.3
# Stage 4 candidates: speech chunks whose engines agree on less than this (doubtful chunks are a subset).
# On the theatre sidecar 3efa2a81a7186a11d40eb0a34a974200b8daa505.json (2026-10-31) 142 of 151 speech chunks
# are candidates at 0.95 (94%, one LLM call each); 0.5 gives 39. The engines rarely agree word for word.
ARBITRATE_THRESHOLD = 0.95
ARBITRATE_NEIGHBOURS = 3  # speech lines shown before and after a disputed chunk
ARBITRATION_STATUSES = ("ok", "fixed", "doubtful")


def speech_regions(audio_path, min_silence_ms=2000):
    """Voice activity regions of a recording in seconds (faster-whisper's bundled Silero VAD)."""
    from faster_whisper import decode_audio
    from faster_whisper.vad import VadOptions, get_speech_timestamps

    audio = stt.decode_nonempty(audio_path, decode_audio)  # PyAV reads some raw .aac as 0 s
    stamps = get_speech_timestamps(audio, VadOptions(min_silence_duration_ms=min_silence_ms),
                                   sampling_rate=SAMPLE_RATE)
    return [(s["start"] / SAMPLE_RATE, s["end"] / SAMPLE_RATE) for s in stamps]


def plan_chunks(speech, total, max_len=25.0, mark_gap=5.0):
    """Speech regions -> ordered items: "speech" chunks of at most max_len and "gap" items.

    A region longer than max_len is cut into equal parts. Neighbouring pieces merge
    while the merged span stays within max_len and the pause between them is shorter
    than mark_gap. A pause of mark_gap or more is a boundary and, if it is between
    chunks or at the ends, becomes a "gap" item.
    """
    pieces = []
    for start, end in speech:
        n = math.ceil((end - start) / max_len)
        if n > 1:
            bounds = [start + (end - start) * i / n for i in range(n)] + [end]
            pieces += list(zip(bounds, bounds[1:]))
        else:
            pieces.append((start, end))
    chunks = []
    for start, end in pieces:
        if chunks and start - chunks[-1][1] < mark_gap and end - chunks[-1][0] <= max_len:
            chunks[-1] = (chunks[-1][0], end)
        else:
            chunks.append((start, end))
    items = []
    prev_end = 0.0
    for start, end in chunks:
        if start - prev_end >= mark_gap:
            items.append({"start": prev_end, "end": start, "kind": "gap"})
        items.append({"start": start, "end": end, "kind": "speech"})
        prev_end = end
    if total - prev_end >= mark_gap:
        items.append({"start": prev_end, "end": total, "kind": "gap"})
    return items


def is_hallucination(text, song=False):
    """Whisper garbage: looping text, subtitle credits, a bare "Obrigado.". In song mode only a runaway loop
    (SONG_MAX_COMPRESSION) and the credits count, so a repeated chorus is kept."""
    text = text.strip()
    if len(text) > MIN_CHARS_FOR_RATIO:
        raw = text.encode("utf-8")
        if len(raw) / len(zlib.compress(raw)) > (SONG_MAX_COMPRESSION if song else MAX_COMPRESSION):
            return True
    if BLOCKLIST.match(text):
        return True
    return not song and len(collapse_repeats(text)) < 0.5 * len(text)


def is_song(data):
    """Whether a sidecar was planned in song mode (transcribe_v2)."""
    return data.get("mode") == "song"


def sentence_lines(start, end, text):
    """One recognised chunk -> [(time, sentence line)], times proportional to character offset.

    A sentence under MIN_WORDS words joins the next one; a short last sentence joins the previous.
    """
    text = text.strip()
    if not text:
        return []
    begins = [0] + [m.end() for m in SENTENCE_END.finditer(text)]
    groups = []
    for begin, stop in zip(begins, begins[1:] + [len(text)]):
        if groups and _words(text, groups[-1]) < MIN_WORDS:
            groups[-1][1] = stop
        else:
            groups.append([begin, stop])
    if len(groups) > 1 and _words(text, groups[-1]) < MIN_WORDS:
        last = groups.pop()
        groups[-1][1] = last[1]
    return [(start + (end - start) * begin / len(text), text[begin:stop].strip())
            for begin, stop in groups]


def _words(text, group):
    return len(text[group[0]:group[1]].split())


def sidecar_path(vault, audio):
    """vault/_system/jobs/segments/<sha1(audio)>.json, outside the job scan."""
    digest = hashlib.sha1(audio.encode("utf-8")).hexdigest()
    return Path(vault) / "_system/jobs/segments" / f"{digest}.json"


def load_sidecar(path):
    try:
        return json.loads(Path(path).read_text(encoding="utf-8"))
    except FileNotFoundError:
        return {"lines": [], "stages": {}}


def save_sidecar(path, data):
    vault_files.write_json(path, data, indent=None)


def backup_legacy(vault, audio, note_text):
    """Saves a note written before sidecars existed as <sha1>.v1.typ. Returns the path, or None if nothing was written."""
    if sidecar_path(vault, audio).exists():
        return None
    return backup_legacy_note(vault, audio, note_text)


def backup_legacy_note(vault, audio, note_text):
    """Writes <sha1>.v1.typ once, whatever the sidecar holds (v1 translations write one too).
    Returns the path, or None if the backup exists."""
    sidecar = sidecar_path(vault, audio)
    backup = sidecar.with_name(sidecar.stem + ".v1.typ")
    if backup.exists():
        return None
    vault_files.write_text(backup, note_text)
    return backup


def backup_later_edits(vault, audio, note_text):
    """Keeps the note as it is in a file of its own beside the sidecar, once: a step drops lines of it."""
    sidecar = sidecar_path(vault, audio)
    if any(vault_files.read_text(path) == note_text for path in sidecar.parent.glob(sidecar.stem + ".v1*.typ")):
        return
    name = f"{sidecar.stem}.v1-{hashlib.sha1(note_text.encode('utf-8')).hexdigest()[:8]}.typ"
    vault_files.write_text(sidecar.with_name(name), note_text)


def merge_section(note_text, heading, lines):
    """Rewrites `== heading` from the sidecar lines. Returns (note_text, lines).

    A note line equal to a line's rendered text is that line. A rendered line whose
    note line changed in place (same mm:ss) was edited: its note text becomes the
    ground truth, status "user". A rendered line with no note line was deleted and
    stays deleted. A note line nothing claims is a user addition. Lines never
    rendered before are new and get written, except those starting inside a span
    pinned by a user line (see Edit protection): they are left out of this run.
    """
    lines = [dict(line, rendered=dict(line.get("rendered", {}))) for line in lines]
    chunks = note_text.splitlines(keepends=True)
    found = _section_range(chunks, heading)
    entries = []
    loose = {}  # what the user wrote between the lines, by the entry above it (-1: none)
    if found:
        for chunk in chunks[found[0] + 1:found[1]]:
            raw = chunk.rstrip("\r\n")
            if NOTE_LINE.match(raw):
                entries.append(raw)
            else:
                loose.setdefault(len(entries) - 1, []).append(raw)

    taken, matched = set(), set()
    entry_of = {}
    for i, line in enumerate(lines):
        want = line["rendered"].get(heading)
        if line.get("status") == "deleted" or want is None:
            continue
        j = next((j for j, raw in enumerate(entries) if j not in taken and raw == want), None)
        if j is not None:
            taken.add(j)
            matched.add(i)
            entry_of[i] = j
    for i, line in enumerate(lines):
        if i in matched or line.get("status") == "deleted" or heading not in line["rendered"]:
            continue
        j = next((j for j, raw in enumerate(entries)
                  if j not in taken and _seconds(raw) == int(line["start"])), None)
        if j is not None:
            taken.add(j)
            matched.add(i)
            entry_of[i] = j
            line.update(status="user", text=_unescape(NOTE_LINE.match(entries[j])[3]))
            line["rendered"][heading] = entries[j]
    # A note line the user owns (edited, or typed by them) pins [its start, next note line's start).
    # With no next line it pins 20 s (max line length), else the rest of the run would be dropped.
    user_raw = {line["rendered"][heading] for line in lines
                if line.get("status") == "user" and heading in line["rendered"]}
    pins = [(_seconds(raw), _seconds(entries[j + 1]) if j + 1 < len(entries) else _seconds(raw) + 20)
            for j, raw in enumerate(entries) if j not in taken or raw in user_raw]
    for i, line in enumerate(lines):
        if line.get("status") == "deleted":
            continue
        if i not in matched:
            if heading in line["rendered"]:
                line["status"] = "deleted"
                continue
            if any(lo <= line["start"] < hi for lo, hi in pins):
                continue  # fresh machine line inside a user span: dropped on this run
        elif line.get("status") == "user":
            continue  # the note line is the user's text, kept verbatim
        line["rendered"][heading] = _render(line)
    for j, raw in enumerate(entries):
        if j not in taken:
            entry_of[len(lines)] = j
            lines.append({"start": float(_seconds(raw)), "kind": "speech",
                          "text": _unescape(NOTE_LINE.match(raw)[3]), "status": "user",
                          "rendered": {heading: raw}})

    order = sorted((i for i, line in enumerate(lines)
                    if line.get("status") != "deleted" and heading in line["rendered"]),
                   key=lambda i: (lines[i]["start"], i))
    body = _own_text(loose, -1)
    placed = {-1}
    for i in order:
        body.append(lines[i]["rendered"][heading])
        if i in entry_of:
            placed.add(entry_of[i])
            body += _own_text(loose, entry_of[i])
    for j in loose:
        if j not in placed:
            body += _own_text(loose, j)
    return _write_section(note_text, heading, body), lines


def _own_text(loose, entry):
    """The user's own lines below `entry`, with an empty line on both sides; empty lines alone are none."""
    text = "\n".join(loose.get(entry, [])).strip("\n")
    return ["", *text.split("\n"), ""] if text.strip() else []


def _render(line):
    if line.get("kind") == "gap":
        body = GAP_TEXT
    else:
        body = escape_markup(" ".join(line["text"].split()))
        if line.get("doubt_mark"):
            body = DOUBTFUL_PREFIX + body
    return f"- {format_ts(line['start'])} {body}"


def _seconds(raw):
    match = NOTE_LINE.match(raw)
    return int(match[1]) * 60 + int(match[2])


def _section_range(chunks, heading):
    """(index of the `== heading` line, index of the next `== ` line or len), or None."""
    for start, chunk in enumerate(chunks):
        if chunk.strip() == f"== {heading}":
            end = start + 1
            while end < len(chunks) and not chunks[end].startswith("== "):
                end += 1
            return start, end
    return None


def _write_section(note_text, heading, body):
    block = f"== {heading}\n\n" + "".join(f"{line}\n" for line in body)
    chunks = note_text.splitlines(keepends=True)
    found = _section_range(chunks, heading)
    if found is None:
        if not note_text or note_text.endswith("\n\n"):
            separator = ""
        else:
            separator = "\n" if note_text.endswith("\n") else "\n\n"
        return note_text + separator + block
    start, end = found
    tail = "".join(chunks[end:])
    return "".join(chunks[:start]) + block + ("\n" if tail else "") + tail


def section_has_lines(note_text, heading):
    chunks = note_text.splitlines(keepends=True)
    found = _section_range(chunks, heading)
    return found is not None and any(NOTE_LINE.match(chunk.rstrip("\r\n")) for chunk in chunks[found[0] + 1:found[1]])


def clear_section(note_text, heading):
    """Empties `== heading` (kept as a heading). A note without the section is returned unchanged."""
    if _section_range(note_text.splitlines(keepends=True), heading) is None:
        return note_text
    return _write_section(note_text, heading, [])


def remove_section(note_text, heading):
    """Drops `== heading` and its lines. A note without the section is returned unchanged."""
    chunks = note_text.splitlines(keepends=True)
    found = _section_range(chunks, heading)
    if found is None:
        return note_text
    start, end = found
    return "".join(chunks[:start] + chunks[end:])


def remove_section_lines(note_text, heading, raws):
    """Drops the note lines in `== heading` whose text equals one of raws exactly."""
    chunks = note_text.splitlines(keepends=True)
    found = _section_range(chunks, heading)
    if found is None or not raws:
        return note_text
    start, end = found
    return "".join(chunk for index, chunk in enumerate(chunks)
                   if not (start < index < end and chunk.rstrip("\r\n") in raws))


# Transcript lines (v2)

def audio_seconds(audio):
    ffprobe = shutil.which("ffprobe") or "/opt/homebrew/bin/ffprobe"  # launchd PATH is minimal
    out = subprocess.run([ffprobe, "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0",
                          str(audio)], capture_output=True, text=True, check=True,
                         stdin=subprocess.DEVNULL, timeout=60).stdout
    return float(out.strip())


def audio_tags(audio):
    """The artist and title tags of a recording, {"artist": ..., "title": ...} with the ones it has; {} when ffprobe
    cannot read them. Tags are optional, so a failed read is not a failed job."""
    ffprobe = shutil.which("ffprobe") or "/opt/homebrew/bin/ffprobe"  # launchd PATH is minimal
    try:
        out = subprocess.run([ffprobe, "-v", "error", "-show_entries", "format_tags=artist,title", "-of", "json",
                              str(audio)], capture_output=True, text=True, check=True,
                             stdin=subprocess.DEVNULL, timeout=60).stdout
        tags = {key.lower(): str(value).strip() for key, value in json.loads(out)["format"]["tags"].items()}
    except (OSError, subprocess.SubprocessError, ValueError, KeyError, AttributeError):
        return {}
    return {name: tags[name] for name in ("artist", "title") if tags.get(name)}


def song_sentence(song):
    """"This recording is a song by <artist>, titled <title>." with the parts the song has."""
    by = f" by {song['artist']}" if song.get("artist") else ""
    titled = f", titled {song['title']}" if song.get("title") else ""
    return f"This recording is a song{by}{titled}."


_SONG_HEADER = re.compile(r'#show:\s*(?:tylog|anthorum)\.note\.with\(((?:"(?:\\.|[^"\\])*"|[^")])*)\)')
_HEADER_TITLE = re.compile(r'(\btitle:\s*)"((?:\\.|[^"\\])*)"')
_HEADING = re.compile(r"^= (.*)$", re.M)


def _unescape(text):
    return re.sub(r"\\(.)", r"\1", text)


def name_song_note(note_text, audio, song):
    """A song note is titled "<artist> — <title>" (header title and first `= ` heading), but only while its title is
    still the default "Audio <file stem>"; a title the user changed is left alone. The file name is not touched."""
    if not song or not song.get("artist") or not song.get("title"):
        return note_text
    default = "Audio " + Path(audio).stem
    title = f"{song['artist']} — {song['title']}"
    header = _SONG_HEADER.search(note_text)
    heading = _HEADING.search(note_text)
    header_title = _HEADER_TITLE.search(header.group(1)) if header else None
    current = _unescape(header_title.group(2)) if header_title else (_unescape(heading.group(1)) if heading else None)
    if current != default:
        return note_text
    if header_title:
        start, end = header.start(1) + header_title.start(), header.start(1) + header_title.end()
        note_text = note_text[:start] + header_title.group(1) + typst_text.string(title) + note_text[end:]
    if heading:
        heading = _HEADING.search(note_text)  # positions moved with the header edit
        note_text = note_text[:heading.start(1)] + escape_markup(title) + note_text[heading.end(1):]
    return note_text


def cut_chunk(audio, start, end, out):
    """Writes audio[start:end] (seconds) to out as 16 kHz mono WAV."""
    ffmpeg = shutil.which("ffmpeg") or "/opt/homebrew/bin/ffmpeg"
    subprocess.run([ffmpeg, "-v", "error", "-y", "-ss", f"{start:.3f}", "-i", str(audio),
                    "-t", f"{end - start:.3f}", "-vn", "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le",
                    str(out)], check=True, stdin=subprocess.DEVNULL, timeout=300)


def _gap_line(start):
    return {"start": float(start), "kind": "gap", "text": "", "status": "ok"}


def agreement(a, b):
    """How alike two recognitions of one chunk are, 0..1: difflib ratio on lowercased words, punctuation dropped."""
    return difflib.SequenceMatcher(None, _tokens(a), _tokens(b)).ratio()


def _tokens(text):
    return re.findall(r"\w+", text.lower())


def _doubtful(chunk, text):
    """Engines disagree on a speech chunk. No second text (asr_alt missing or "", as the Mac fallback
    stores it) is never doubtful."""
    alt = (chunk.get("asr_alt") or "").strip()
    return bool(alt) and agreement(text, alt) < DOUBT_THRESHOLD


def _doubt_mark(chunk):
    """The (?) mark: arbitration doubts the chunk and the two engines disagree (agreement < DOUBT_MARK_THRESHOLD).
    Status "doubtful" alone (engines disagree, no arbitration yet) is not marked."""
    arbitration = chunk.get("arbitration")
    if not arbitration or arbitration["status"] != "doubtful":
        return False
    return agreement(chunk.get("asr") or "", chunk.get("asr_alt") or "") < DOUBT_MARK_THRESHOLD


def lines_from_chunks(chunks, song=False):
    """Chunks with their primary text -> Transcript lines. Gap items, empty text and hallucinations are gap lines.

    Lines of a speech chunk whose engines disagree (_doubtful) get status "doubtful". A chunk decided by
    arbitration (Stage 4) carries its own text and status, which replace both. `song` selects the song filter.
    """
    lines = []
    for chunk in chunks:
        start = float(chunk["start"])
        text = (chunk.get("asr") or "").strip()
        if chunk["kind"] == "gap" or not text or is_hallucination(text, song):
            lines.append(_gap_line(start))
            continue
        if chunk.get("arbitration"):
            text, status = chunk["arbitration"]["text"], chunk["arbitration"]["status"]
        else:
            status = "doubtful" if _doubtful(chunk, text) else "ok"
        mark = _doubt_mark(chunk)
        lines += [{"start": at, "kind": "speech", "text": sentence, "status": status, "doubt_mark": mark}
                  for at, sentence in sentence_lines(start, chunk["end"], text)]
    return lines


def transcribe_v2(audio, sidecar, stt, *, engines=(PRIMARY, SECONDARY), song=None):
    """Runs the speech chunks through each engine as one pass; returns the Transcript lines.

    The speech map is planned once and stored in the sidecar: from the VAD regions, or in song mode (`song` is
    {"artist", "title"}, either possibly empty) as one region for the whole duration, with no VAD gate. A pass
    calls stt(wav_path, engine) for each speech chunk that has no text for that engine yet
    (`asr` for PRIMARY, `asr_alt` for SECONDARY), saving the sidecar after every chunk.
    A stopped run resumes at the first chunk without text.
    """
    data = load_sidecar(sidecar)
    if "chunks" not in data:
        total = audio_seconds(audio)
        if song is None:
            data["chunks"] = plan_chunks(speech_regions(audio), total)
        else:
            data.update(mode="song", song=song, chunks=plan_chunks([(0.0, total)], total))
        save_sidecar(sidecar, data)
    with tempfile.TemporaryDirectory() as tmp:
        for engine in engines:
            field = "asr" if engine == PRIMARY else "asr_alt"
            for index, chunk in enumerate(data["chunks"]):
                if chunk["kind"] != "speech" or field in chunk:
                    continue
                wav = Path(tmp) / f"chunk{index:05d}.wav"
                cut_chunk(audio, chunk["start"], chunk["end"], wav)
                chunk[field] = stt(wav, engine) or ""
                save_sidecar(sidecar, data)
    return lines_from_chunks(data["chunks"], song=is_song(data))


def reconcile_lines(previous, fresh):
    """Fresh chunk lines against the lines the last merge left (they carry `rendered`).

    A fresh line at the start of a machine line refreshes that line and keeps its rendered
    state, so merge_section rewrites it. A fresh line at the start of a user or deleted line
    is dropped. Other fresh lines are new. Returns (lines for merge_section, stale): stale
    are machine lines no fresh line replaces; their note lines must go before the merge,
    or they would come back as user lines.
    """
    by_key = {}
    for index, old in enumerate(previous):
        by_key.setdefault((old["start"], old["kind"]), []).append(index)
    claimed, lines = set(), []
    for new in fresh:
        pending = [i for i in by_key.get((new["start"], new["kind"]), []) if i not in claimed]
        if not pending:
            lines.append(dict(new, rendered={}))
            continue
        claimed.add(pending[0])
        old = previous[pending[0]]
        if old.get("status") in ("user", "deleted"):
            lines.append(dict(old, rendered=dict(old.get("rendered", {}))))
        else:
            lines.append(dict(old, text=new["text"], status=new["status"],
                              doubt_mark=new.get("doubt_mark", False), rendered=dict(old.get("rendered", {}))))
    stale = []
    for index, old in enumerate(previous):
        if index in claimed:
            continue
        if old.get("status") in ("user", "deleted"):
            lines.append(dict(old, rendered=dict(old.get("rendered", {}))))
        else:
            stale.append(old)
    return lines, stale


def merge_transcript(note_text, previous, fresh):
    """Fresh Transcript lines into the note: reconcile_lines, drop the stale note lines, merge_section.
    Returns (note_text, lines). `previous` are the lines the last merge left (they carry `rendered`)."""
    merged, stale = reconcile_lines(previous, fresh)
    note_text = remove_section_lines(note_text, "Transcript", {
        line["rendered"]["Transcript"] for line in stale if "Transcript" in line.get("rendered", {})})
    return merge_section(note_text, "Transcript", merged)


def finish_transcript(sidecar, lines):
    """Records the merged lines and marks the transcript stage done. Call after the note is written."""
    data = load_sidecar(sidecar)
    data["lines"] = lines
    data.setdefault("stages", {})["transcript"] = "done"
    save_sidecar(sidecar, data)


def _studio_request(root, key, method, path, body=None, *, seconds):
    """One Studio HTTP call under a wall-clock deadline as well as the socket timeout."""
    headers = {"Authorization": f"Bearer {key}"} if key else {}
    data = None
    if body is not None:
        data = json.dumps(body).encode("utf-8")
        headers["Content-Type"] = "application/json"
    request = Request(root + path, data=data, method=method, headers=headers)
    with client.deadline(seconds), urlopen(request, timeout=seconds) as response:
        raw = response.read()
    try:
        return json.loads(raw) if raw.strip() else {}
    except ValueError:
        return {}


class StudioSTT:
    """Studio speech-to-text for the v2 passes.

    One engine is resident at a time: asking for another unloads the first. close() unloads
    the resident one; the caller closes after each pass.
    """

    def __init__(self, root, key, lang):
        self.root = root.rstrip("/")
        self.key = key
        self.lang = lang
        self.loaded = None
        self.language = None  # Studio's detection, used when the job has no language

    def _call(self, method, path, body=None, *, seconds):
        return _studio_request(self.root, self.key, method, path, body, seconds=seconds)

    def _status(self, engine):
        return self._call("GET", "/api/inference/audio/stt/status", seconds=30)[STUDIO_MODELS[engine][0]]

    def _load(self, engine):
        name, model = STUDIO_MODELS[engine]
        if model not in self._status(engine)["downloaded_models"]:
            raise RuntimeError(f"{model} is not downloaded on Studio")
        self._call("POST", "/api/inference/audio/stt/load",
                   {"engine": name, "model": model, "device": STUDIO_DEVICE}, seconds=LOAD_CAP_S)
        self.loaded = engine  # set before polling, so close() unloads it even if the wait fails
        started = time.monotonic()
        while True:
            status = self._status(engine)
            if status["loaded_model"] == model and not status["loading"]:
                return
            if not status["loading"]:
                raise RuntimeError(f"load finished, loaded_model={status['loaded_model']}")
            if time.monotonic() - started > LOAD_CAP_S:
                raise TimeoutError(f"{model} not loaded after {LOAD_CAP_S} s")
            time.sleep(5)

    def __call__(self, wav, engine):
        if self.loaded != engine:
            self.close()
            self._load(engine)
        name, model = STUDIO_MODELS[engine]
        reply = self._call("POST", "/api/inference/audio/transcribe", {
            "audio": base64.b64encode(Path(wav).read_bytes()).decode("ascii"),
            "engine": name, "model": model, "language": self.lang, "device": STUDIO_DEVICE,
        }, seconds=stt.STUDIO_DEADLINE)
        # A silent chunk has an empty text. An answer without one is a failure: saved as "" it would never be
        # asked again, and that speech would stay a gap.
        if not isinstance(reply, dict) or not isinstance(reply.get("text"), str):
            raise ValueError("Studio's answer has no text")
        self.language = self.language or reply.get("language")
        return reply["text"].strip()

    def close(self):
        if self.loaded is None:
            return
        name, model = STUDIO_MODELS[self.loaded]
        self.loaded = None
        query = urllib.parse.urlencode({"engine": name, "model": model, "wait": "true"})
        self._call("POST", f"/api/inference/audio/stt/unload?{query}", seconds=120)


class MacSTT:
    """Mac fallback for the primary pass when Studio is missing or failed.

    faster-whisper on the CPU, model capped at LOCAL_MODEL_CAP, loaded once, and only when free memory
    allows (checked at load). Runs niced. No secondary pass.
    """

    def __init__(self, model, lang, *, studio_failed=False):
        self.model_name = stt.min_model(model, stt.LOCAL_MODEL_CAP)
        self.lang = lang
        self.studio_failed = studio_failed
        self.model = None
        self.language = None

    def __call__(self, wav, engine):
        if engine != PRIMARY:
            return None
        if self.model is None:
            if not stt.mac_fallback_allowed():
                raise RuntimeError(stt.fallback_refusal(self.studio_failed))
            stt.lower_priority()
            from faster_whisper import WhisperModel

            options = {"device": "cpu", "compute_type": "int8"}
            try:
                self.model = WhisperModel(self.model_name, local_files_only=True, **options)
            except OSError:
                self.model = WhisperModel(self.model_name, **options)
        segments, info = self.model.transcribe(str(wav), language=self.lang)
        self.language = self.language or info.language
        return " ".join(segment.text.strip() for segment in segments)


# Context pass (Stage 5): Summary, Scenes, References from the transcript and the user's Context

CONTEXT_WINDOW = 400  # speech lines per LLM call; longer transcripts go in windows
GENERATED = ("Summary", "Scenes", "References")  # each one per language: `== Summary pt`, `== Scenes ru`, ...
TRAILING_SECTIONS = ("Comments", "Transcript")  # generated sections go above these


def section_text(note_text, heading):
    """Body of `== heading` (stripped), or "" when the section is missing."""
    chunks = note_text.splitlines(keepends=True)
    found = _section_range(chunks, heading)
    if found is None:
        return ""
    return "".join(chunks[found[0] + 1:found[1]]).strip()


def context_messages(context_text, target, window, song=None, source=None):
    """Prompt for one window of numbered speech lines [(number, text)]. The reply is one JSON object (parse_context_reply).
    `song` ({"artist", "title"}) names the recording as a song and asks the summary for what the song is about.
    `source` is the transcript's language when it is one known language: named outright, because "the language
    of the transcript" alone got English summaries for short Russian recordings (2026-11-25)."""
    written = (f"in {files.LANGUAGE_NAMES.get(source, source)}, the language of the transcript" if source
               else "in the language of the transcript")
    language = files.LANGUAGE_NAMES.get(target, target)
    schema = ('{"summary": string, "scenes": [{"line": int, "title": string}], '
              f'"glossary": [{{"heard": string, "spelling": string, "{target}": string}}], '
              '"references": [{"line": int, "term": string, "explanation": string}], "action_items": [{"line": int, "text": string, "date": string or null, "kind": "task" or "agenda"}], '
              '"title": string, "tags": [string]}')
    intro = "You read the transcript of one audio recording. "
    summary = "summary: 5 to 10 sentences on what the recording is and what happens in it. "
    if song is not None:
        intro += song_sentence(song) + " "
        summary = "summary: 5 to 10 sentences explaining what the song is about. "
    system = (
        f"{intro}Reply with one JSON object and nothing else: "
        f"{schema}. "
        f"Write summary, scene titles and explanations {written}. "
        f"{summary}"
        "scenes: each place where the subject or scene changes, with the number of its first line and a short title. "
        "glossary: names and terms the transcript uses. heard is the form in the transcript; spelling is the correct "
        "form when you recognise it (a misheard name is corrected to its usual spelling), otherwise the same as heard; "
        f"{target} is its rendering in {language}. "
        "references: allusions, quotations, places and names a listener may not know, with the number of the line "
        "where each occurs and a one or two sentence explanation. "
        "action_items: explicit actions and dated appointments only; date is YYYY-MM-DD when known, otherwise null. "
        "title: a title for the recording in the language of the transcript, at most 8 words. "
        "tags: at most 5 lowercase topic tags, not names of people unless central. "
        "Use only line numbers from the input. Add nothing that is neither in the transcript nor in the Context. "
        "The Context is written by the user (programme, cast, notes); use it for names and spelling."
    )
    transcript = "\n".join(f"[{number}] {text}" for number, text in window)
    user = f"Context:\n{context_text or '(none)'}\n\nTranscript:\n{transcript}"
    return [{"role": "system", "content": system}, {"role": "user", "content": user}]


def summary_messages(target, summaries):
    """Prompt that merges the window summaries of a long transcript into one."""
    language = files.LANGUAGE_NAMES.get(target, target)
    system = (f"Combine the partial summaries of one recording into one summary of 5 to 10 sentences in {language}. "
              'Reply with one JSON object and nothing else: {"summary": string}.')
    return [{"role": "system", "content": system}, {"role": "user", "content": "\n\n".join(summaries)}]


def _json_object(reply):
    text = reply.strip()
    if text.startswith("```"):
        text = re.sub(r"^```[^\n]*\n", "", text)
        text = re.sub(r"\s*```$", "", text)
    try:
        value = json.loads(text)
    except ValueError as error:
        raise ValueError(f"Context reply is not JSON: {error}") from None
    if not isinstance(value, dict):
        raise ValueError("Context reply is not a JSON object")
    return value


def _items(value, key):
    items = value.get(key, [])
    if not isinstance(items, list):
        raise ValueError(f"Context reply: {key} is not a list")
    return [item for item in items if isinstance(item, dict)]


def _text(item, key):
    value = item.get(key)
    return value.strip() if isinstance(value, str) and value.strip() else None


def _tags(value):
    tags = []
    for tag in value if isinstance(value, list) else []:
        tag = tag.strip().lower() if isinstance(tag, str) else ""
        if tag and tag not in tags:
            tags.append(tag)
    return tags[:5]


def _line_number(item, numbers):
    number = item.get("line")
    return number if type(number) is int and number in numbers else None


def parse_context_reply(reply, numbers, target):
    """One window's reply -> {"summary", "scenes", "glossary", "references"}; `numbers` are the line numbers shown.

    A malformed reply raises ValueError. An item with a bad line number or missing text is dropped; the rest is kept.
    """
    value = _json_object(reply)
    summary = value.get("summary")
    if not isinstance(summary, str):
        raise ValueError("Context reply: summary is not a string")
    scenes, glossary, references = [], [], []
    for item in _items(value, "scenes"):
        number, title = _line_number(item, numbers), _text(item, "title")
        if number is not None and title:
            scenes.append({"line": number, "title": title})
    for item in _items(value, "glossary"):
        heard, rendering = _text(item, "heard"), _text(item, target)
        if heard and rendering:
            glossary.append({"heard": heard, "spelling": _text(item, "spelling") or heard, target: rendering})
    for item in _items(value, "references"):
        number, term = _line_number(item, numbers), _text(item, "term")
        explanation = _text(item, "explanation")
        if number is not None and term and explanation:
            references.append({"line": number, "term": term, "explanation": explanation})
    actions = []
    for item in _items(value, "action_items"):
        number, text = _line_number(item, numbers), _text(item, "text")
        if number is not None and text:
            date = _text(item, "date")
            if date and not re.fullmatch(r"\d{4}-\d{2}-\d{2}", date):
                date = None
            actions.append({"line": number, "text": text, "date": date,
                            "kind": "agenda" if item.get("kind") == "agenda" and date else "task"})
    title = _text(value, "title") or ""
    if len(title.split()) > 8:
        title = ""
    return {"summary": summary.strip(), "scenes": scenes, "glossary": glossary, "references": references,
            "action_items": actions, "title": title, "tags": _tags(value.get("tags"))}


def parse_summary_reply(reply):
    summary = _json_object(reply).get("summary")
    if not isinstance(summary, str):
        raise ValueError("Context reply: summary is not a string")
    return summary.strip()


def context_pass(speech, context_text, target, chat, song=None, source=None):
    """Stage 5 over the speech lines (dicts with `text`, numbered from 1). chat(messages) returns the reply text.

    Returns {"summary", "scenes", "glossary", "references"}; scene and reference line numbers are the
    speech line numbers. Transcripts longer than CONTEXT_WINDOW lines go in windows, and the window
    summaries are merged by one more call. No speech lines: no call. `song` as in context_messages.
    """
    numbered = [(number, line["text"]) for number, line in enumerate(speech, start=1)]
    if not numbered:
        return {"summary": "", "scenes": [], "glossary": [], "references": []}
    parts = []
    for first in range(0, len(numbered), CONTEXT_WINDOW):
        window = numbered[first:first + CONTEXT_WINDOW]
        reply = chat(context_messages(context_text, target, window, song, source))
        parts.append(parse_context_reply(reply, {number for number, _ in window}, target))
    if len(parts) == 1:
        return parts[0]
    summary = parse_summary_reply(chat(summary_messages(source or target, [part["summary"] for part in parts])))
    glossary, seen = [], set()
    for entry in (entry for part in parts for entry in part["glossary"]):
        if entry["heard"].lower() not in seen:
            seen.add(entry["heard"].lower())
            glossary.append(entry)
    return {
        "summary": summary,
        "scenes": sorted((s for part in parts for s in part["scenes"]), key=lambda s: s["line"]),
        "glossary": glossary,
        "references": sorted((r for part in parts for r in part["references"]), key=lambda r: r["line"]),
        "action_items": [a for part in parts for a in part["action_items"]],
        "title": parts[0]["title"],
        "tags": _tags([t for part in parts for t in part["tags"]]),
    }


def context_texts(result):
    """The strings the context pass wrote in the transcript's language, in the order translated_context sends
    them: the summary (when there is one), the scene titles, the reference explanations."""
    summary = [result["summary"]] if result["summary"] else []
    return summary + [scene["title"] for scene in result["scenes"]] + [ref["explanation"] for ref in result["references"]]


def translated_context(result, translate, source_langs, target):
    """The context result with its summary, scene titles and reference explanations in `target`, from the validated
    `translate(texts, source_lang, target, source_langs)`. Line numbers, terms and the glossary stay as they are.
    A text the translation could not produce keeps its original wording. None when the translation fails outright."""
    texts = context_texts(result)
    if texts:
        try:
            replies = translate(texts, (source_langs or [""])[0], target, source_langs)
        except (ValueError, OSError):
            return None
        texts = [original if reply == files.FAILED_TRANSLATION else reply for original, reply in zip(texts, replies)]
    values = iter(texts)  # the order context_texts gives; dict values are built left to right
    return {
        **result,
        "summary": next(values) if result["summary"] else "",
        "scenes": [{**scene, "title": next(values)} for scene in result["scenes"]],
        "references": [{**ref, "explanation": next(values)} for ref in result["references"]],
    }


def _insert_section(note_text, heading, later):
    """Adds an empty `== heading` above the first of the `later` sections the note has, so generated sections
    sit in the order render_context gives them and above the transcript. With none of those, merge_section
    appends it."""
    marks = {f"== {name}" for name in later}
    chunks = note_text.splitlines(keepends=True)
    for index, chunk in enumerate(chunks):
        if chunk.strip() in marks:
            separator = "" if index == 0 or chunks[index - 1].strip() == "" else "\n"
            return "".join(chunks[:index]) + separator + f"== {heading}\n\n" + "".join(chunks[index:])
    return note_text


def merge_generated(note_text, heading, items, previous, later):
    """Rewrites `== heading` from generated items [(start seconds, text)]. Returns (note_text, lines).

    `previous` is the line list the last run left for this heading, None when there is none (first run,
    or the section was removed). Lines keep their rendered state, so an edit the user made in the note
    survives a re-run, and a line the user deleted stays deleted (merge_section). Generated lines that no
    item produces any more are removed first, so merge_section does not read them back as user lines.
    `later` are the headings that follow this one in the note (see _insert_section).
    """
    found = _section_range(note_text.splitlines(keepends=True), heading)
    if found is None:
        if not items:
            return note_text, []
        previous = None
        note_text = _insert_section(note_text, heading, later)
    by_start = {}
    for line in previous or []:
        by_start.setdefault(int(line["start"]), []).append(line)
    built = []
    for start, text in items:
        queue = by_start.get(int(start))
        old = queue.pop(0) if queue else None
        if old is not None and old.get("status") in ("user", "deleted"):
            built.append(old)
        else:
            built.append({"start": float(start), "kind": "speech", "text": text, "status": "ok",
                          "rendered": dict(old.get("rendered", {})) if old else {}})
    if found is not None and previous is None:
        # Lines of an earlier run whose record is gone; what the person wrote there stays. The caller
        # keeps a copy of the note first (loses_lines): a line may be edited.
        chunks = note_text.splitlines(keepends=True)[found[0] + 1:found[1]]
        note_text = remove_section_lines(
            note_text, heading, {raw for raw in (chunk.rstrip("\r\n") for chunk in chunks) if NOTE_LINE.match(raw)})
    elif found is not None:
        stale = {line["rendered"][heading] for queue in by_start.values() for line in queue
                 if line.get("status") not in ("user", "deleted") and heading in line.get("rendered", {})}
        note_text = remove_section_lines(note_text, heading, stale)
    return merge_section(note_text, heading, built)


def remove_generated(note_text, heading):
    """Drops the lines the first version wrote in `== heading`; the heading goes too when nothing else is there."""
    chunks = note_text.splitlines(keepends=True)
    found = _section_range(chunks, heading)
    if found is None or not section_has_lines(note_text, heading):
        return note_text  # the person's own section
    kept = [chunk for chunk in chunks[found[0] + 1:found[1]] if not NOTE_LINE.match(chunk.rstrip("\r\n"))]
    if not "".join(kept).strip():
        return remove_section(note_text, heading)
    return "".join(chunks[:found[0] + 1] + kept + chunks[found[1]:])


def loses_lines(note_text, previous, langs, legacy=False):
    """Whether render_context drops lines of the note that no record says a run wrote."""
    return legacy and any(section_has_lines(note_text, name) for name in GENERATED) or any(
        previous.get(f"{name} {lang}") is None and section_has_lines(note_text, f"{name} {lang}")
        for name in GENERATED for lang in langs)


def render_context(note_text, previous, results, speech, legacy=False):
    """Writes Summary, Scenes and References for each language. Returns (note_text, {heading: lines}).

    `results` maps a language to its context result, the transcript's language first; the headings are
    `Summary <lang>`, `Scenes <lang>` and `References <lang>`. With `legacy` the record is the first version's,
    whose lines stand in sections without a language: they are removed. Otherwise such a section is the person's own. `speech` are the speech lines the result's line numbers count; `previous` maps each heading
    to the lines the last run stored. The Context section is never touched.
    """
    def at(number):
        return speech[number - 1]["start"]

    items = {}
    for lang, result in results.items():
        summary = result["summary"].strip()
        items[f"Summary {lang}"] = [(0.0, summary)] if summary else []
        items[f"Scenes {lang}"] = [(at(scene["line"]), scene["title"]) for scene in result["scenes"]]
        items[f"References {lang}"] = [(at(ref["line"]), f"{ref['term']} -- {ref['explanation']} (AI)")
                                       for ref in result["references"]]
    for name in GENERATED if legacy else ():
        note_text = remove_generated(note_text, name)
    order = list(items)
    sections = {}
    for index, heading in enumerate(order):
        later = [*order[index + 1:], *TRAILING_SECTIONS]
        note_text, sections[heading] = merge_generated(note_text, heading, items[heading],
                                                       previous.get(heading), later)
    return note_text, sections


# Arbitration (Stage 4): one LLM call per disputed speech chunk; the guard keeps invented words out

def arbitration_candidate(chunk, song=False):
    """A speech chunk with two non-empty hypotheses that disagree, neither a filter hit, not arbitrated yet."""
    if chunk["kind"] != "speech" or "arbitration" in chunk:
        return False
    first, second = (chunk.get("asr") or "").strip(), (chunk.get("asr_alt") or "").strip()
    if not (first and second) or is_hallucination(first, song) or is_hallucination(second, song):
        return False
    return agreement(first, second) < ARBITRATE_THRESHOLD


def _neighbour_lines(chunks, index, song=False):
    """Up to ARBITRATE_NEIGHBOURS speech lines before and after chunks[index], as they read now."""
    before, after = [], []
    for chunk in reversed(chunks[:index]):
        before = [line["text"] for line in lines_from_chunks([chunk], song) if line["kind"] == "speech"] + before
        if len(before) >= ARBITRATE_NEIGHBOURS:
            break
    for chunk in chunks[index + 1:]:
        after += [line["text"] for line in lines_from_chunks([chunk], song) if line["kind"] == "speech"]
        if len(after) >= ARBITRATE_NEIGHBOURS:
            break
    return before[-ARBITRATE_NEIGHBOURS:], after[:ARBITRATE_NEIGHBOURS]


def arbitration_messages(context_text, glossary, before, first, second, after):
    """Prompt for one disputed chunk: both hypotheses, the lines around them, the glossary and the user's Context."""
    system = (
        "Two speech recognisers transcribed the same passage of one recording and disagree. Hypothesis A and "
        "hypothesis B are their texts; the lines around the passage show what comes before and after. "
        'Reply with one JSON object and nothing else: {"text": string, "status": "ok" | "fixed" | "doubtful"}. '
        "text is the passage as it was spoken, using only words of A or B or glossary spellings. A word may be "
        "corrected only to a glossary spelling or to an obvious correct spelling in the same language. Never add "
        "words or content that neither hypothesis nor the glossary contains. "
        "status: ok when one hypothesis is right as it stands, fixed when you corrected it, doubtful when you cannot "
        "tell; then text is the better hypothesis."
    )
    spellings = ", ".join(entry["spelling"] for entry in glossary) or "(none)"
    before_text = "\n".join(before) or "(none)"
    after_text = "\n".join(after) or "(none)"
    user = (f"Context:\n{context_text or '(none)'}\n\nGlossary spellings: {spellings}\n\n"
            f"Before:\n{before_text}\n\nHypothesis A: {first}\nHypothesis B: {second}\n\n"
            f"After:\n{after_text}")
    return [{"role": "system", "content": system}, {"role": "user", "content": user}]


def arbitration_result(reply, first, second, glossary):
    """The guarded decision for one chunk: {"text", "status"}.

    The text is kept only if the reply is a JSON object with a text and a known status, and every word of the
    text is in hypothesis A, hypothesis B or a glossary spelling. Anything else keeps hypothesis A, doubtful.
    """
    keep_first = {"text": first, "status": "doubtful"}
    try:
        value = _json_object(reply)
    except ValueError:
        return keep_first
    text, status = value.get("text"), value.get("status")
    if not isinstance(text, str) or status not in ARBITRATION_STATUSES:
        return keep_first
    allowed = set(_tokens(first)) | set(_tokens(second))
    for entry in glossary:
        allowed |= set(_tokens(entry["spelling"]))
    words = set(_tokens(text))
    if not words or not words <= allowed:
        return keep_first
    return {"text": " ".join(text.split()), "status": status}


def _edited(chunk, lines):
    """A line of this chunk was edited or deleted by the user. Its text is theirs, so the chunk is left alone."""
    return any(line.get("status") in ("user", "deleted") and chunk["start"] <= line["start"] < chunk["end"]
               for line in lines)


def arbitrate_chunks(chunks, lines, context_text, glossary, chat, save=lambda: None, song=False):
    """Stage 4 over the chunks, in order: each candidate gets chunk["arbitration"] = {"text", "status"} from one
    chat(messages) call. `save()` runs after every decided chunk, so a stopped run resumes at the next undecided one.
    `lines` are the current Transcript lines; chunks with a user-edited or deleted line are skipped. A chat error
    propagates; the chunks decided before it keep their decisions. `song` selects the song filter.
    """
    for index, chunk in enumerate(chunks):
        if not arbitration_candidate(chunk, song) or _edited(chunk, lines):
            continue
        before, after = _neighbour_lines(chunks, index, song)
        first, second = chunk["asr"].strip(), chunk["asr_alt"].strip()
        reply = chat(arbitration_messages(context_text, glossary, before, first, second, after))
        chunk["arbitration"] = arbitration_result(reply, first, second, glossary)
        save()
