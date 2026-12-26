"""Translation of a recording's lines: windows of lines, the check of each reply, the scores, and which languages."""

import json
import re
import time

import audio_v2
import transcribe_files as files
import transcribe_model as client
import vault_files

TRANSLATION_WINDOW = 40  # lines per translation call; each call also carries the summary and glossary
TRANSLATION_PREVIOUS = 10  # source/translation pairs before a window, shown as context only
REVIEW_LOW = 3  # a line scored below this is retranslated once; still below, it renders with (?)
REVIEW_RETRY_SECONDS = 300  # deadline of the one retranslation request, which thinks
REVIEW = True  # tool/local_ai turns the scoring of translations off: too slow on a small computer
# Without this, models answer in Brazilian Portuguese (seen with gemma4:12b, 2026-12-25).
VARIANT = {"pt": "Write European Portuguese as spoken in Portugal (pt-PT), never Brazilian: autocarro, comboio, "
                 "canalizador, bilhete, telemóvel; \"está a chover\", not \"está chovendo\"; no \"você\". "}
CYRILLIC = re.compile(r"[\u0400-\u04FF]")


def looks_translated(source, text, target):
    """Whether `text` can be a translation of `source` into `target`. A script and identity check, not a quality check.

    ru: at least one Cyrillic letter per three source words (min 1), unless the source has no letters.
    Other targets: the reply must differ from the source, unless the source is two words or fewer.
    An empty reply never counts.
    """
    if not text.strip():
        return False
    if target == "ru":
        if not any(char.isalpha() for char in source):
            return True
        return len(CYRILLIC.findall(text)) >= max(1, len(source.split()) // 3)
    if not any(char.isalpha() for char in source):
        return True
    return len(source.split()) <= 2 or text.strip() != source.strip()


def _glossary_lines(glossary, target):
    """Glossary items as "heard -> spelling", plus " -> rendering" when the context pass rendered it in `target`."""
    lines = []
    for item in glossary:
        heard = item.get("heard") or item.get("term")  # sidecars from before `heard` hold `term`
        if not heard:
            continue
        rendering = item.get(target)
        lines.append(f"{heard} -> {item.get('spelling') or heard}" + (f" -> {rendering}" if rendering else ""))
    return lines


def _translation_system(target, source_langs, context):
    """Translation instructions; with a context (summary and glossary from the context pass), both are added."""
    system = (
        f"Translate faithfully into {target} ({files.LANGUAGE_NAMES.get(target, target)}). {VARIANT.get(target, '')}Keep names. "
        "Segments that are already in the target language must be returned unchanged. "
        f"The source may mix these languages: {', '.join(source_langs)}. "
        "No commentary. Input is a JSON object mapping line ids to source lines; return only a JSON object "
        "with the same ids, each mapped to the translation of its line."
    )
    if context:
        glossary = _glossary_lines(context.get("glossary") or [], target)
        system += (f"\n\nSummary of the recording, in the source language: {context.get('summary') or '(none)'}"
                   f"\n\nGlossary, heard -> spelling -> {target}:\n" + ("\n".join(glossary) or "(none)"))
    return system


def _window_user(texts, indices, pairs):
    """The context (source/translation pairs, not to translate), then the lines to translate as JSON {id: text}
    on the last line."""
    before = json.dumps([{"source": source, "translation": text} for source, text in pairs], ensure_ascii=False)
    window = json.dumps({str(index): texts[index] for index in indices}, ensure_ascii=False)
    return (f"Context lines, for reference only; do not translate or repeat them:\n{before if pairs else '(none)'}\n\n"
            f"Lines to translate, JSON {{id: text}}:\n{window}")


def translate(texts, source_lang, target, source_langs=None, *, settings=None, context=None):
    """Translates `texts` in windows of TRANSLATION_WINDOW lines. A window's reply is a JSON object {id: translation},
    the id being the line's index in `texts`. `context` is {"summary", "glossary"} from the transcript's context pass."""
    translate.last_model = None
    model, chat = client.llm_chat(settings or {})
    # Whisper loops on music and applause ("É isso aí! É isso aí! ..."); the
    # model copies the loop until the reply cap and the batch fails.
    texts = [files.collapse_repeats(text) for text in texts]

    def ask(indices, pairs):
        """{id: translation} for the lines the reply covers; a line it leaves out is absent. A reply that is not
        a JSON object raises."""
        reply = chat([
            {"role": "system", "content": _translation_system(target, source_langs or [source_lang], context)},
            {"role": "user", "content": _window_user(texts, indices, pairs)},
        ])
        return {key: value for key, value in client._reply_object(reply).items() if isinstance(value, str)}

    def settle(text, reply):
        """The reply when it is in the target language; else one plain retry of the line alone; None if that fails too."""
        nonlocal last_error
        if looks_translated(text, reply, target):
            return reply
        if target in (source_langs or ()) and reply.strip() == text.strip():
            return reply  # a line of a mixed recording that was in the target language already
        try:
            retry = chat([
                {"role": "system", "content": (
                    f"Translate this line into {files.LANGUAGE_NAMES.get(target, target)}. "
                    f"{VARIANT.get(target, '')}Reply with the translation only.")},
                {"role": "user", "content": text},
            ])
        except (ValueError, OSError) as error:
            last_error = error
            return None
        if looks_translated(text, retry, target):
            return retry
        last_error = ValueError(f"Reply is not a translation into {target}")
        return None

    # A window whose reply fails is asked again as two halves, then each line of a failed half is
    # asked alone; a line the reply leaves out is asked alone. A reply in the wrong language (Portuguese
    # for ru, the source copied for en/pt) gets one plain retry. A line that still fails is marked
    # FAILED_TRANSLATION, never copied from the source. Only a job where nothing translates fails, so
    # one noisy minute cannot sink a 2-hour recording.
    results = [None] * len(texts)
    last_error = None

    def prior_pairs(index):
        """Up to TRANSLATION_PREVIOUS settled (source, translation) pairs just before line `index`."""
        return [(texts[i], results[i]) for i in range(max(0, index - TRANSLATION_PREVIOUS), index)
                if results[i] is not None]

    def fill(window, halves):
        """Sets the results of the lines in `window`. A failed window is split once (`halves`), then each
        of its lines is asked alone."""
        nonlocal last_error
        try:
            replies = ask(window, prior_pairs(window[0]))
        except (ValueError, OSError) as error:  # bad JSON, timeout
            last_error = error
            replies = None
        if replies is None and halves and len(window) > 1:
            middle = len(window) // 2
            fill(window[:middle], halves=False)
            fill(window[middle:], halves=False)
            return
        for index in window:
            if replies is not None and str(index) in replies:
                results[index] = settle(texts[index], replies[str(index)])
                continue
            if replies is None and len(window) == 1:
                continue  # the one-line window already failed: nothing smaller to ask
            try:
                reply = ask([index], prior_pairs(index)).get(str(index))
                if reply is None:
                    raise ValueError(f"Translation reply has no line {index}")
                results[index] = settle(texts[index], reply)
            except (ValueError, OSError) as error:
                last_error = error

    for first in range(0, len(texts), TRANSLATION_WINDOW):
        fill(list(range(first, min(first + TRANSLATION_WINDOW, len(texts)))), halves=True)
    if texts and all(result is None for result in results):
        raise last_error
    translate.last_model = model
    return [files.FAILED_TRANSLATION if result is None else result for result in results]


def apply_translation(note_text, source_lang, target, translate, source_langs=None, previous=None, reread=None,
                      context=None):
    """Writes `== Translation <target>` from the Transcript section. Returns (note_text, lines).

    One translation line per transcript line, same mm:ss. `[—]` gap lines are copied
    and never sent to the model. `previous` is the `lines` list returned last run
    (kept in the job sidecar); merge_section keeps a line the user edited. None means
    the first run or a legacy section: the old section is replaced. `reread`, when given,
    returns the note as it is now; the lines are merged into that text, so edits made
    while the model ran survive. `context` ({"summary", "glossary"}) goes to translate.
    """
    heading = f"Translation {target}"
    note_lines = note_text.splitlines(keepends=True)

    transcript = files.section_bounds(note_lines, "== Transcript")
    if transcript is None:
        raise ValueError("Note has no Transcript section")
    segments = []
    for line in note_lines[transcript[0] + 1:transcript[1]]:
        match = re.fullmatch(r"- (\d{2,}):([0-5]\d) (.*)", line.rstrip("\r\n"))
        if not match:
            continue
        start = float(int(match[1]) * 60 + int(match[2]))
        text = re.sub(r"\\(.)", r"\1", match[3])
        if text == audio_v2.GAP_TEXT:
            segments.append({"start": start, "kind": "gap", "text": "", "status": "ok"})
        elif text.startswith(audio_v2.DOUBTFUL_PREFIX):
            segments.append({"start": start, "kind": "speech", "text": text[len(audio_v2.DOUBTFUL_PREFIX):],
                             "status": "doubtful", "doubt_mark": True})
        else:
            segments.append({"start": start, "kind": "speech", "text": text, "status": "ok", "doubt_mark": False})

    speech = [segment["text"] for segment in segments if segment["kind"] == "speech"]
    # Context is passed only when the transcript has one, so translate stand-ins with four arguments still work.
    extra = {} if context is None else {"context": context}
    translated = translate(speech, source_lang, target, source_langs or [source_lang], **extra) if speech else []
    if len(translated) != len(speech):
        raise ValueError("Translation reply must have the same length as the transcript")
    if reread is not None:
        note_lines = reread().splitlines(keepends=True)
    translated = iter(translated)
    existing = files.section_bounds(note_lines, f"== {heading}")
    if existing is None:
        previous = None  # the section was removed on purpose: regenerate, do not keep "deleted" lines

    previous_by_key = {}
    for line in previous or []:
        previous_by_key.setdefault((int(line["start"]), line["kind"]), []).append(line)
    built = []
    for segment in segments:
        text = next(translated) if segment["kind"] == "speech" else ""
        queue = previous_by_key.get((int(segment["start"]), segment["kind"]))
        old = queue.pop(0) if queue else None
        if old is not None and old.get("status") in ("user", "deleted"):
            built.append(old)
            continue
        built.append({"start": segment["start"], "kind": segment["kind"], "text": text, "source": segment["text"],
                      "status": segment["status"], "doubt_mark": segment.get("doubt_mark", False),
                      "rendered": dict(old.get("rendered", {})) if old else {}})

    # A machine line that no transcript line produces any more is removed from the
    # note; a user-edited one stays (merge_section keeps it as a user line).
    stale = {line["rendered"][heading] for queue in previous_by_key.values() for line in queue
             if line.get("status") not in ("user", "deleted") and heading in line.get("rendered", {})}
    if existing:
        start, end = existing
        # No state (first run or legacy section): nothing says which lines the user edited.
        note_lines[start:end] = [] if previous is None else [
            raw for raw in note_lines[start:end] if raw.rstrip("\r\n") not in stale]
    return audio_v2.merge_section("".join(note_lines), heading, built)


TRANSLATION_LANGS = ("ru", "en", "pt")  # every recording gets all three; not switchable off


def translation_targets(source_langs, settings_targets):
    """ru, en, pt always, then any extra targets from settings. A transcript that is only one of
    these languages skips that language; a mixed transcript gets all three."""
    targets = []
    for lang in (*TRANSLATION_LANGS, *settings_targets):
        if lang in targets or source_langs == [lang]:
            continue
        targets.append(lang)
    return targets


def translation_context(sidecar):
    """The summary and glossary of a v2 transcript's context pass, for the translation prompt; None without one."""
    context = sidecar.get("context")
    if not isinstance(context, dict):
        return None
    return {"summary": context.get("summary") or "", "glossary": context.get("glossary") or []}


def translation_lines(entry):
    """The lines of a sidecar translation entry, {"lines", "scores"}; a bare list is an older sidecar. None when absent."""
    return entry.get("lines") if isinstance(entry, dict) else entry


def _review_system(target):
    language = files.LANGUAGE_NAMES.get(target, target)
    return (
        f"You grade translations of one recording's transcript into {language}. Each item has the source line and "
        f"its translation. Score each translation from 1 to 5 for faithfulness to the source and for readability in "
        f"{language}: 5 faithful and natural, 3 understandable with a flaw, 1 wrong, unrelated or left in the source "
        "language. Reply with one JSON object and nothing else: {id: score}, one integer from 1 to 5 for each id."
    )


def _is_score(value):
    return type(value) in (int, float) and 1 <= value <= 5


def review_translation(note, sidecar, target, source_langs, settings, context, max_seconds=None):
    """Stage 6 of a translation: the LLM scores each machine speech line 1-5, one call per TRANSLATION_WINDOW lines.

    A line scored below REVIEW_LOW is retranslated once, alone, with its window as context (thinking on, 300 s).
    The retranslation is kept only if it passes looks_translated; then it is scored again and that score is kept.
    The result goes to sidecar translations[target] = {"lines", "scores"}; scores are keyed by the line's index in
    "lines". A line still below REVIEW_LOW renders with the (?) mark. No LLM endpoint: nothing is scored.

    Lines with the same source and translation are scored and retranslated once, for all of them. After
    `max_seconds` no further line is retranslated; the lines left keep their translation and score.

    The translation stands whatever the review does. An LLM failure stops the review; the lines and scores
    done so far are written and the (redacted) message is returned, None when the review finished.
    """
    if not REVIEW or not client.connection_credentials(client.translate_connection(settings))[0]:
        return None
    lines = translation_lines(sidecar["translations"][target])
    texts = [line.get("source", "") for line in lines]
    candidates = [i for i, line in enumerate(lines)
                  if line["kind"] == "speech" and line.get("status") in ("ok", "doubtful") and texts[i].strip()]
    same = {}  # (source, translation) -> its lines; the first one stands for all
    for i in candidates:
        same.setdefault((texts[i], lines[i]["text"]), []).append(i)
    group_of = {group[0]: group for group in same.values()}
    candidates = list(group_of)
    scores, error = {}, None

    def score(items):
        """{line index: score} for (index, source, translation) items, in one call. A reply that does not
        parse gets one more ask; a second bad reply raises."""
        messages = [
            {"role": "system", "content": _review_system(target)},
            {"role": "user", "content": json.dumps(
                {str(i): {"source": source, "translation": text} for i, source, text in items}, ensure_ascii=False)},
        ]
        reply = chat(messages, json_mode=True)
        try:
            result = client._reply_object(reply)
        except ValueError:
            result = client._reply_object(chat(messages, json_mode=True))
        return {i: round(result[str(i)]) for i, _, _ in items if _is_score(result.get(str(i)))}

    def retranslate(position):
        """A new translation of candidates[position] from its window as context; None when the reply has none."""
        i = candidates[position]
        start = position // TRANSLATION_WINDOW * TRANSLATION_WINDOW
        pairs = [(texts[j], lines[j]["text"]) for j in candidates[start:start + TRANSLATION_WINDOW] if j != i]
        reply = retry([
            {"role": "system", "content": _translation_system(target, source_langs, context)},
            {"role": "user", "content": _window_user(texts, [i], pairs)},
        ])
        text = client._reply_object(reply).get(str(i))
        return text.strip() if isinstance(text, str) and text.strip() else None

    try:
        _, chat = client.llm_chat(settings)
        _, retry = client.llm_chat(settings, thinking=True, seconds=REVIEW_RETRY_SECONDS)
        items = [(i, texts[i], lines[i]["text"]) for i in candidates]
        for first in range(0, len(items), TRANSLATION_WINDOW):
            scores.update(score(items[first:first + TRANSLATION_WINDOW]))
        low = sum(i in scores and scores[i] < REVIEW_LOW for i in candidates)
        started, tried = time.monotonic(), 0
        for position, i in enumerate(candidates):
            if i not in scores or scores[i] >= REVIEW_LOW:
                continue
            if max_seconds is not None and time.monotonic() - started >= max_seconds:
                print(f"review {target}: stopped after {max_seconds} s, {tried} of {low} weak lines retranslated", flush=True)
                break
            tried += 1
            print(f"review {target}: weak line {tried} of {low}", flush=True)
            text = retranslate(position)
            if text is None or not looks_translated(texts[i], text, target):
                continue
            fresh = score([(i, texts[i], text)]).get(i)
            if fresh is not None:
                lines[i]["text"], scores[i] = text, fresh
    except (ValueError, OSError) as failure:
        _, key = client.connection_credentials(client.translate_connection(settings))
        error = str(failure).replace(key, "[redacted]") if key else str(failure)
    for first, group in group_of.items():
        for i in group[1:]:
            lines[i]["text"] = lines[first]["text"]
            if first in scores:
                scores[i] = scores[first]
    for i in scores:
        lines[i]["doubt_mark"] = lines[i]["doubt_mark"] or scores[i] < REVIEW_LOW  # the transcript's (?) stays
    note_text, lines = audio_v2.merge_section(files.read_note(note), f"Translation {target}", lines)
    vault_files.write_text(note, note_text)
    sidecar["translations"][target] = {"lines": lines, "scores": {str(i): value for i, value in scores.items()}}
    return error


def detect_language(text, settings):
    """ISO 639-1 code of `text`, asked once from the translate LLM. ValueError when the reply is not a code."""
    _, chat = client.llm_chat(settings, max_tokens=16)
    reply = chat([
        {"role": "system", "content": "Reply with the ISO 639-1 code of the language of the user's text, "
                                      "lowercase, and nothing else."},
        {"role": "user", "content": text[:500]},
    ])
    code = reply.strip().strip(".'\"` ").lower()
    if not re.fullmatch(r"[a-z]{2,3}", code):
        raise ValueError(f"Language reply is not a code: {reply[:40]!r}")
    return code


def detect_transcript_language(job, sidecar, lines, settings):
    """Sets the job's lang and langs when the STT gave none (song mode): the language of the transcript's
    speech, from detect_language, stored in the job and the sidecar. A failure is recorded as job["lang_error"]
    and the job stays done without a language."""
    job.pop("lang_error", None)
    text = "\n".join(line["text"] for line in lines if line["kind"] == "speech" and line.get("text", "").strip())
    try:
        if not text.strip():
            raise ValueError("no speech text")
        code = detect_language(text, settings)
        if not re.fullmatch(r"[a-z]{2}", code):
            raise ValueError(f"not a 2-letter code: {code!r}")
    except Exception as error:
        job["lang_error"] = f"Language not detected: {error}"
        return
    job["lang"] = code
    job["langs"] = [code]
    data = audio_v2.load_sidecar(sidecar)
    data.update(lang=code, langs=[code])
    audio_v2.save_sidecar(sidecar, data)
