"""Personal Portuguese phrases from the logbook.

The LLM calls live here, so a comparison of models can measure the prompts the worker ships.
`chat(messages, json_mode=False)` is the callable llm_chat() returns.
"""
import hashlib
import json
import re
from datetime import date, timedelta, timezone
from pathlib import Path

import audio_v2
import transcribe_files as files
import transcribe_model as client
import transcribe_translation as translation
import vault_files

MODULE = "my-portuguese"
SCAN_DAYS = 14  # daily notes older than this are not looked at
QUIET_SECONDS = 600  # a daily note edited more recently is still being typed
MAX_ATTEMPTS = 3  # a failed phrase or clip job is queued again at the next sweeps, this many times
# The tag as the app writes it: the tag call, or a typed hashtag kept as text ("\\#pt").
TAG = re.compile(r'(?:#(?:tylog|anthorum)\.tag\("|\\#)(pt-ask-audio|pt-ask|pt-audio|pt)(?:"\)|(?![\w-]))')
# Forms a Portuguese person would not write.
# ponytail: a fixed list; "Se ..." and "Nos ..." at a sentence start are not checked (they are also "if" and "in the").
BRAZILIAN = re.compile(
    r"\b(ônibus|trem|celular|banheiro|café da manhã|geladeira|suco|aposentad\w+|ducha|registro|time|tela|gol|"
    r"você|vocês|\w+[ôê][mn]ic[oa]s?)\b"
    r"|\b(estou|estás|está|estamos|estão|estava|estavam)\s+(?!quando\b|lindo\b|segundo\b)\w+ndo\b"
    r"|(^|[.?!—]\s+)(me|te|lhe)\s+\w+")

# One source for the list: a comparison of models can strip it again for a baseline without the list.
PT_LIST = (" Use these European forms: telemóvel (not celular), pequeno-almoço (not café da manhã), "
           "casa de banho (not banheiro), 'estar a' + infinitive (not the gerund), and tu for one person (not você).")
PT_PT = ("Write European Portuguese as spoken in Portugal (pt-PT), never Brazilian Portuguese: "
         "vocabulary, spelling, tu and você usage, pronoun placement, and 'estar a + infinitive' for ongoing actions." + PT_LIST)
EXPLAIN_LANG = "ru"  # the learner's own language


def brazilian(text):
    """The Brazilian forms found in `text`, as written."""
    return [match.group(0).strip(" .?!—") for match in BRAZILIAN.finditer(text.lower())]


def _ask(chat, system, lines, avoid=()):
    """The reply object for `lines` sent as JSON {id: text}; a reply that is not a JSON object raises ValueError."""
    if avoid:
        system += " Your previous answer used Brazilian forms: " + ", ".join(avoid) + ". Use the European forms."
    user = json.dumps({str(index): text for index, text in enumerate(lines)}, ensure_ascii=False)
    return client._reply_object(chat([{"role": "system", "content": system}, {"role": "user", "content": user}],
                                     json_mode=True))


def _lines(reply, count):
    if not isinstance(reply, dict) or any(not isinstance(reply.get(str(index)), str) for index in range(count)):
        raise ValueError("Reply does not cover every line id")
    return [reply[str(index)].strip() for index in range(count)]


def known_names(vault, lines):
    """Known person spellings from the vault index that occur in `lines`."""
    from enrich_worker import read_index

    joined = "\n".join(lines).casefold()
    index = read_index(vault)
    return {form: note["title"] for note in index.get("notes", [])
            if note.get("kind") == "person" and isinstance(note.get("title"), str)
            for form in [note["title"], *(note.get("aliases") or [])]
            if isinstance(form, str) and form.casefold() in joined}


def to_portuguese(lines, source_lang, chat, avoid=(), names=None):
    """`lines` (ru or en) as European Portuguese, one output line per input line."""
    system = (f"Translate from {files.LANGUAGE_NAMES.get(source_lang, source_lang)} into Portuguese. {PT_PT} "
              "Keep names. A name written in Cyrillic is spelled the usual way in Latin letters (Алешандрэ -> "
              "Alexandre, Жуан -> João, Гонсалу -> Gonçalo), never letter by letter. "
              "Informal speech to one person uses tu. No commentary. Input is a JSON object mapping "
              "line ids to lines; return only a JSON object with the same ids, each mapped to its translation.")
    if names:
        system += (" Known people (as written -> spelling): "
                   + ", ".join(f"{name} -> {title}" for name, title in names.items())
                   + ". Use only the part of the name the line uses.")
    return _lines(_ask(chat, system, lines, avoid), len(lines))


def correct(lines, chat, avoid=()):
    """A learner's Portuguese corrected: (lines, changes). A correct line comes back unchanged.
    changes is a list of {"from", "to", "why"}; a malformed entry is dropped."""
    system = ("A learner wrote these lines in Portuguese. Correct grammar, spelling and word choice. "
              f"{PT_PT} Change only what is wrong or Brazilian; a correct line must be returned exactly as "
              "written. Input is a JSON object mapping line ids to lines. Return only a JSON object: "
              '{"lines": {id: corrected line}, "changes": [{"from": wrong words, "to": corrected words, '
              '"why": reason in a few words, written in ' + files.LANGUAGE_NAMES[EXPLAIN_LANG] + '}]}.')
    reply = _ask(chat, system, lines, avoid)
    changes = [{key: item[key].strip() for key in ("from", "to", "why")}
               for item in reply.get("changes") or []
               if isinstance(item, dict) and all(isinstance(item.get(key), str) for key in ("from", "to", "why"))]
    return _lines(reply.get("lines"), len(lines)), changes


def clean_line(raw):
    """A daily-note line as plain text: no bullet, time stamp, tag call or link markup."""
    text = TAG.sub("", raw)
    text = re.sub(r'#(?:tylog|anthorum)\.[\w-]+\((?:"(?:\\.|[^"\\])*"|[^")])*\)\[([^\]]*)\]', r"\1", text)
    text = re.sub(r"^\s*(?:\\?[-+]\s+)?(?:\d{1,2}:\d{2}\s+)?", "", text)  # "\-": a dash the app kept as text
    return re.sub(r"\\(.)", r"\1", text).strip()


AUDIO = re.compile(r'#(?:tylog|anthorum)\.attachment\("/?assets/audio/[^"]*?([^"/]+)\.\w+", kind: "audio"\)')


SAID = re.compile(r"^(\s*-\s+\d+:\d\d\s+)" + re.escape(audio_v2.DOUBTFUL_PREFIX))
PAUSE = re.compile(r"^\s*-\s+\d+:\d\d\s+" + re.escape(audio_v2.GAP_TEXT) + r"\s*$")


def transcript_rows(vault, recording, marks=False):
    """The `== Transcript` rows of the audio note the worker wrote for a recording; [] until it exists.
    marks: with the pauses and doubt marks, as before 0.51."""
    note = Path(vault) / "notes" / f"Audio {recording}.typ"
    text = note.read_text(encoding="utf-8") if note.is_file() else ""
    rows = text.partition("\n== Transcript\n")[2].split("\n== ")[0].splitlines()
    if marks:
        return [row for row in rows if row.strip()]
    # A pause and the mark of a doubtful row are the transcript's own signs: nobody said them.
    return [SAID.sub(r"\1", row) for row in rows if row.strip() and not PAUSE.match(row)]


def tagged_blocks(text, vault=None, marks=False):
    """[(lines, audio, ask)] for each #pt / #pt-audio / #pt-ask / #pt-ask-audio tag in a daily note.
    ask: the lines are a question about Portuguese, answered in a note of its own.

    A tagged voice recording stands for what was said: its rows are the transcript from its audio note, and
    the block is left for a later sweep while that transcript is not written yet.

    The block is the tagged line and the more-indented lines under it. A tag alone on its line belongs to the
    lines directly above it, up to a blank line."""
    rows = text.splitlines()
    indent = lambda row: len(row) - len(row.lstrip())  # noqa: E731
    blocks = []
    for index, row in enumerate(rows):
        tag = TAG.search(row)
        if not tag:
            continue
        if clean_line(row):
            last = index + 1
            while last < len(rows) and rows[last].strip() and indent(rows[last]) > indent(row):
                last += 1
            block = rows[index:last]
        else:
            first = index
            while first > 0 and rows[first - 1].strip() and not rows[first - 1].startswith(("=", "#show", ")")):
                first -= 1
            block = rows[first:index]
        spoken = [(row, AUDIO.search(row)) for row in block]
        block = [line for row, recording in spoken
                 for line in (transcript_rows(vault, recording[1], marks) if recording and vault else [row])]
        lines = [line for line in map(clean_line, block) if line]
        if lines and not any(recording and not transcript_rows(vault, recording[1]) for _, recording in spoken if vault):
            blocks.append((lines, tag.group(1).endswith("audio"), tag.group(1).startswith("pt-ask")))
    return blocks


def _job_of(vault, day, lines, ask):
    """(phrase, job file) of a tagged block."""
    key = hashlib.sha1(("ask\n" * ask + "\n".join(lines)).encode("utf-8")).hexdigest()[:8]
    return f"{day}-{'ask-' * ask}{key}", files._job_file(vault, "phrases", f"{day}\n{'ask-' * ask}{key}")


def _jobs_with_marks(vault, day, text):
    """{lines: job file} of blocks that got their job when pauses and doubt marks still counted as said:
    they are not made a second time."""
    made = {}
    for lines, _, ask in tagged_blocks(text, vault, marks=True):
        said = tuple(line.removeprefix(audio_v2.DOUBTFUL_PREFIX) for line in lines if line != audio_v2.GAP_TEXT)
        path = _job_of(vault, day, lines, ask)[1]
        if path.exists():
            made[said, ask] = path
    return made


def sweep(vault, now, state, force=False):
    """Queues a `phrases` job per tagged block of the recent daily notes. Returns the number created.

    Runs once a day from the processing time (processing.json audio.time, default 03:00) or on "process now":
    the phrases model is slow to load, so the jobs run as one batch and not all day."""
    local = now.astimezone()
    today = local.date()
    audio = files._read_json(files._settings_path_for(vault / "_system/settings/processing.json")).get("audio", {})
    start = audio.get("time") if re.fullmatch(r"(?:[01]\d|2[0-3]):[0-5]\d", audio.get("time") or "") else "03:00"
    if not force and (local.strftime("%H:%M") < start or state.get("last_phrases_date") == today.isoformat()):
        return 0
    for kind in ("phrases", "phrase-audio"):
        for path in (vault / "_system/jobs" / kind).glob("*.json"):
            job = files._read_json(path)
            if job.get("status") != "failed" or job.get("attempts", 0) >= MAX_ATTEMPTS:
                continue
            job["status"] = "queued"
            job["attempts"] = job.get("attempts", 0) + 1
            job["last_error"] = job.pop("error", None)
            vault_files.write_json(path, job)
    created = 0
    for back in range(SCAN_DAYS):
        day = (today - timedelta(days=back)).isoformat()
        note = vault / "daily" / day[:4] / day[5:7] / f"{day}.typ"
        if not note.is_file() or now.timestamp() - note.stat().st_mtime < QUIET_SECONDS:
            continue
        text = vault_files.read_text(note) or ""
        before = _jobs_with_marks(vault, day, text)
        for lines, with_audio, ask in tagged_blocks(text, vault):
            phrase, path = _job_of(vault, day, lines, ask)
            path = before.get((tuple(lines), ask), path)
            if not path.exists():
                vault_files.write_json(path, {
                    "note": note.relative_to(vault).as_posix(), "date": day, "phrase": phrase, "lines": lines,
                    "audio": with_audio, "ask": ask, "status": "queued", "auto": True,
                    "requested_at": now.astimezone(timezone.utc).isoformat()})
                created += 1
            elif with_audio:
                created += _add_audio(vault, path)
    state["last_phrases_date"] = today.isoformat()
    return created


def _add_audio(vault, path):
    """The tag got its "-audio" after the phrase note was made: its clip is queued. Returns 1 when it was."""
    job = files._read_json(path)
    if job.get("audio"):
        return 0
    job["audio"] = True
    vault_files.write_json(path, job)
    if job.get("phrase_note") and job.get("portuguese"):
        note = vault_files.read_text(vault / job["phrase_note"]) or ""  # as it reads now
        _queue_audio(vault, job, job["phrase_note"], _portuguese_of(note) or job["portuguese"])
    return 1


def phrase_settings(settings):
    """`settings` with the phrases task's model in the translate slot, which is what the worker's LLM calls read."""
    tasks = settings.get("tasks", {})
    return {**settings, "tasks": {**tasks, "translate": tasks.get("phrases") or tasks.get("translate", {})}}


def _european(make, lines):
    """make(lines, avoid) -> result whose Portuguese lines are result[0] if a tuple, else result. A line with a
    Brazilian form is asked again once, alone. Returns (result, {line index: forms still there})."""
    result = make(lines, ())
    out = list(result[0] if isinstance(result, tuple) else result)
    left = {}
    for index, line in enumerate(out):
        forms = brazilian(line)
        if forms:
            again = make([lines[index]], forms)
            out[index] = (again[0] if isinstance(again, tuple) else again)[0]
            if brazilian(out[index]):
                left[index] = brazilian(out[index])
    return (out, result[1]) if isinstance(result, tuple) else (out, []), left


def language(text, chat):
    """ISO 639-1 code of `text`. Not translation.detect_language: its 16-token reply limit is used up by a model that
    reasons before answering (Muse-Glimmer does, whatever the thinking switch says) and the reply comes back empty."""
    if translation.CYRILLIC.search(text):
        return "ru"
    reply = chat([{"role": "system", "content": "Reply with the ISO 639-1 code of the language of the user's text, "
                                                "lowercase, and nothing else."},
                  {"role": "user", "content": text[:500]}])
    code = reply.strip().strip(".'\"` ").lower()
    if not re.fullmatch(r"[a-z]{2}", code):
        raise ValueError(f"Language reply is not a code: {reply[:40]!r}")
    return code


def quoted(text):
    """`text` as a Typst string."""
    return json.dumps(text, ensure_ascii=False).replace("#", "\\u{23}")


def render(job, lang, portuguese, changes, translations, left):
    """The phrase note's Typst source."""
    esc = files.escape_markup
    ident = f"{MODULE}-{job['phrase']}"
    title = portuguese[0] if len(portuguese[0]) <= 60 else portuguese[0][:57].rstrip() + "..."
    body = lambda lines: "\n\n".join(esc(line) for line in lines)  # noqa: E731
    parts = ['#import "/_system/tylog.typ" as tylog',
             f'#show: tylog.note.with(id: "{ident}", title: {quoted(title)}, kind: "note", project: "Português", '
             f'tags: ("português", "module-{MODULE}"), properties: ("source": "{job["date"]}", "lang": "{lang}"))',
             "",
             f'#tylog.task(id: "{ident}-task", text: {quoted(title)}, project: "Português")',
             "",
             f'From #tylog.ref-note("{job["date"]}")[{job["date"]}]',
             "", "== Original", "", body(job["lines"]), "",
             "== Corrected" if lang == "pt" else "== Translation pt", "", body(portuguese)]
    if left:
        parts += ["", "#emph[Not checked as European Portuguese: " + esc(", ".join(sorted({f for v in left.values() for f in v}))) + "]"]
    if lang == "pt":
        parts += ["", "== Changes", ""]
        parts += [f"- {esc(c['from'])} → {esc(c['to'])}: {esc(c['why'])}" for c in changes] or ["No changes."]
    for target, lines in translations.items():
        parts += ["", f"== Translation {target}", "", body(lines)]
    return "\n".join(parts) + "\n"


ASK_LABELS = {"ru": ("По-португальски", "Произношение", "Перевод"), "en": ("Portuguese", "Say it", "Meaning")}


def answer(lines, lang, chat):
    """The answer to a learner's question about Portuguese, in the question's language:
    {"title", "answer": [paragraphs], "replies": [{"pt", "say", "meaning"}], "pick", "why"}.
    A reply entry that is not three strings is dropped; a reply that is not a JSON object raises ValueError."""
    name = files.LANGUAGE_NAMES.get(lang, lang)
    system = (f"A learner of European Portuguese asks a question in {name}. Answer it in {name}, briefly, as a "
              f"teacher who lives in Portugal. {PT_PT} Return only a JSON object: "
              '{"title": the Portuguese words the question is about, "answer": [short paragraphs: what it means '
              'and when it is used], "replies": [{"pt": a Portuguese phrase, "say": how to pronounce it, written '
              f'in {name} letters, "meaning": its meaning in {name}}}] (natural answers or examples, 3 to 6), '
              '"pick": the one phrase from replies you would use with colleagues, "why": one sentence}.')
    reply = client._reply_object(chat([{"role": "system", "content": system},
                                       {"role": "user", "content": "\n".join(lines)}], json_mode=True))
    if not isinstance(reply, dict):
        raise ValueError("Answer is not a JSON object")
    text = lambda key: reply.get(key).strip() if isinstance(reply.get(key), str) else ""  # noqa: E731
    paragraphs = reply.get("answer")
    paragraphs = [paragraphs] if isinstance(paragraphs, str) else paragraphs or []
    replies = [{key: item[key].strip() for key in ("pt", "say", "meaning")}
               for item in reply.get("replies") or []
               if isinstance(item, dict) and all(isinstance(item.get(key), str) for key in ("pt", "say", "meaning"))]
    if not replies and not any(isinstance(p, str) and p.strip() for p in paragraphs):
        raise ValueError("Answer has neither text nor replies")
    return {"title": text("title"), "answer": [p.strip() for p in paragraphs if isinstance(p, str) and p.strip()],
            "replies": replies, "pick": text("pick"), "why": text("why")}


def render_answer(job, lang, reply, left):
    """The answer note's Typst source. The day page lists it under its linked references."""
    esc = files.escape_markup
    ident = f"{MODULE}-{job['phrase']}"
    title = reply["title"] or job["lines"][0]
    title = title if len(title) <= 60 else title[:57].rstrip() + "..."
    parts = ['#import "/_system/tylog.typ" as tylog',
             f'#show: tylog.note.with(id: "{ident}", title: {quoted(title)}, kind: "note", project: "Português", '
             f'tags: ("português", "pt-ask", "module-{MODULE}"), properties: ("source": "{job["date"]}", '
             f'"lang": "{lang}"))',
             "",
             f'From #tylog.ref-note("{job["date"]}")[{job["date"]}]',
             "", "== Question", "", "\n\n".join(esc(line) for line in job["lines"]),
             "", "== Answer", "", "\n\n".join(esc(p) for p in reply["answer"])]
    if reply["replies"]:
        head = ASK_LABELS.get(lang, ASK_LABELS["en"])
        cells = [f"[*{esc(label)}*]" for label in head]
        cells += [f"[{esc(item[key])}]" for item in reply["replies"] for key in ("pt", "say", "meaning")]
        parts += ["", "== Replies", "", "#table(columns: 3, " + ", ".join(cells) + ")"]
    if left:
        parts += ["", "#emph[Not checked as European Portuguese: " + esc(", ".join(sorted({f for v in left.values() for f in v}))) + "]"]
    if reply["pick"]:
        parts += ["", "== Use", "", f"*{esc(reply['pick'])}*" + (f" — {esc(reply['why'])}" if reply["why"] else "")]
        parts += ["", f'#tylog.task(id: "{ident}-task", text: {quoted(reply["pick"])}, project: "Português")']
    return "\n".join(parts) + "\n"


def record_file(vault, relative):
    """Adds or refreshes `relative` in the personal module's record, which lists the module in the app."""
    path = vault / "_system/modules" / f"{MODULE}.json"
    record = files._read_json(path) or {"id": MODULE, "name": "Meu português", "version": "1", "unit": "phrases",
                                         "files": {}}
    record["files"][relative] = hashlib.sha256((vault / relative).read_bytes()).hexdigest()
    vault_files.write_json(path, record, indent=1)


def _portuguese_of(text):
    """The Portuguese lines of a phrase or answer note as it reads now; [] when it has none."""
    plain = lambda escaped: re.sub(r"\\(.)", r"\1", escaped).strip()  # noqa: E731
    section = re.search(r"^== (Corrected|Translation pt|Replies)[ \t]*\n(.*?)(?=^== |^#emph\[|\Z)", text, re.M | re.S)
    if section is None:
        return []
    if section[1] != "Replies":
        return [plain(part) for part in re.split(r"\n[ \t]*\n", section[2]) if part.strip()]
    cells = re.findall(r"\[((?:\\.|[^\]\\])*)\]", section[2])
    return [plain(cell) for cell in cells[3::3]] if len(cells) % 3 == 0 else []


def _write_note(target, job, text, portuguese):
    """Writes a job's note. A job that failed later runs again: a note edited since stays as it is.
    Returns the Portuguese of the note that is there now, which the audio has to say."""
    if target.exists() and hashlib.sha256(target.read_bytes()).hexdigest() != job.get("note_sha256"):
        return _portuguese_of(target.read_text(encoding="utf-8")) or job.get("portuguese", portuguese)
    vault_files.write_text(target, text)
    job.update(note_sha256=hashlib.sha256(target.read_bytes()).hexdigest(), portuguese=portuguese)
    return portuguese


def run_job(vault, job, settings):
    """Writes the phrase note of a `phrases` job and, for #pt-audio, queues its `phrase-audio` job."""
    settings = phrase_settings(settings)
    lines = job["lines"]
    # 8000: a reasoning model spent the default 3000 thinking about a five-line dialogue and answered nothing.
    model, chat = client.llm_chat(settings, max_tokens=8000)
    lang = language("\n".join(lines), chat)
    if job.get("ask"):
        return _run_ask(vault, job, lang, chat, model)
    if lang == "pt":
        (portuguese, changes), left = _european(lambda rows, avoid: correct(rows, chat, avoid), lines)
    else:
        names = known_names(vault, lines)
        (portuguese, changes), left = _european(lambda rows, avoid: to_portuguese(rows, lang, chat, avoid, names), lines)
    source, source_lang = (portuguese, "pt") if lang == "pt" else (lines, lang)
    import phrase_audio

    split = [phrase_audio.SPEAKER.match(line) for line in source]
    labels = list(dict.fromkeys(match[1] for match in split if match))
    bodies = [match[2] if match else line for line, match in zip(source, split)]
    translated = {target: translation.translate(bodies + labels, source_lang, target, settings=settings)
                  for target in ("ru", "en") if target != lang}
    translations = {target: [f"{translated[target][len(bodies) + labels.index(match[1])]}: {body}"
                             if match else body for body, match in
                             zip(translated[target][:len(bodies)], split)] for target in translated}
    relative = f"projects/{MODULE}/{job['phrase']}.typ"
    target = vault / relative
    portuguese = _write_note(target, job, render(job, lang, portuguese, changes, translations, left), portuguese)
    record_file(vault, relative)
    job.update(lang=lang, llm=model, phrase_note=relative, portuguese=portuguese)
    if left:
        job["brazilian"] = sorted({form for forms in left.values() for form in forms})
    if job.get("audio"):
        _queue_audio(vault, job, relative, portuguese)


def _queue_audio(vault, job, relative, lines):
    vault_files.write_json(files._job_file(vault, "phrase-audio", job["phrase"]), {
        "note": relative, "phrase": job["phrase"], "lines": lines, "status": "queued", "auto": True,
        "requested_at": job["requested_at"]})


def _run_ask(vault, job, lang, chat, model):
    """Writes the answer note of a #pt-ask job; for #pt-ask-audio, queues a clip of the replies.
    The answer is asked again once when a reply uses a Brazilian form; forms still there are flagged."""
    reply = answer(job["lines"], lang, chat)
    left = {index: brazilian(item["pt"]) for index, item in enumerate(reply["replies"]) if brazilian(item["pt"])}
    if left:
        again = answer(job["lines"] + ["(" + PT_PT + " Avoid: " + ", ".join(f for v in left.values() for f in v) + ")"],
                       lang, chat)
        again_left = {i: brazilian(item["pt"]) for i, item in enumerate(again["replies"]) if brazilian(item["pt"])}
        if again["replies"] and len(again_left) < len(left):
            reply, left = again, again_left
    relative = f"projects/{MODULE}/{job['phrase']}.typ"
    target = vault / relative
    portuguese = _write_note(target, job, render_answer(job, lang, reply, left),
                             [item["pt"] for item in reply["replies"]])
    record_file(vault, relative)
    job.update(lang=lang, llm=model, phrase_note=relative, portuguese=portuguese)
    if left:
        job["brazilian"] = sorted({form for forms in left.values() for form in forms})
    if job.get("audio") and portuguese:
        _queue_audio(vault, job, relative, portuguese)


if __name__ == "__main__":
    demo = '- 10:05 Fui ao médico #tylog.tag("pt-audio")\n  - Médico: Bom dia\n- other\n\nХочу кофе\n#tylog.tag("pt")\n'
    assert tagged_blocks(demo) == [(["Fui ao médico", "Médico: Bom dia"], True, False), (["Хочу кофе"], False, False)]
    assert tagged_blocks("Таш бэйм?\nКак отвечать?\n\\#pt-ask\n") == [(["Таш бэйм?", "Как отвечать?"], False, True)]
    assert clean_line('- #tylog.ref-note("x")[Rui] disse \\#olá') == "Rui disse #olá"
    assert brazilian("Me chamo Alex. Você tem um celular?") == ["me chamo", "você", "celular"]
    assert not brazilian("Se chover, fico em casa. Está lindo! Nos dias de sol estou a trabalhar.")
    print("ok")
