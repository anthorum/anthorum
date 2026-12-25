"""Extract entity mentions and keywords from daily notes into _system/enrich.

The worker never edits notes: it only writes mentions files, which the app
resolves against the vault and turns into links.
"""

import argparse
from collections import defaultdict
import fcntl
from datetime import datetime, timedelta, timezone
import gzip
import hashlib
import json
import os
from pathlib import Path
import platform

import app_paths
import re
import subprocess
import sys
import time
import unicodedata
from urllib.request import Request, urlopen

import enrich_store
import fill_worker
import helper_name
import transcribe_worker as tw


AUTO_MARKER = "// tylog:auto-entities"
ENTITY_KINDS = ("person", "organization", "software", "place", "event", "website", "project", "equipment")
# "thing" is the ontology root: a domain class directly under it is linkable too.
LINKABLE = ENTITY_KINDS + ("thing",)
MENTION_TYPES = ("person", "place", "organization", "software", "project", "event", "topic", "equipment")
SETTLE_SECONDS = 300
# Bump when the prompt or reply shape changes: older mentions files are
# re-read once so every day carries the same fields.
PROMPT_VERSION = 8


def request_sha(messages):
    """Hash of the rendered request: note lines, candidates, markers and prompt."""
    return hashlib.sha256(json.dumps(messages, ensure_ascii=False, sort_keys=True)
                          .encode("utf-8")).hexdigest()


def host_name():
    """This computer, named as healHost() in heal_run.dart names it: on a Mac the
    network name moves, the one set in Sharing does not."""
    if sys.platform == "darwin":
        name = subprocess.run(["/usr/sbin/scutil", "--get", "LocalHostName"],
                              capture_output=True, text=True).stdout.strip()
        if name:
            return f"{name}.local"
    return platform.node()


def reviewed_shas(vault):
    """request_sha of every record a user decision was made on."""
    shas = set()
    for path in (vault / "_system/enrich/feedback").glob("*.jsonl"):
        for line in path.read_text(encoding="utf-8").splitlines():
            try:
                sha = json.loads(line).get("reviewed")
            except (ValueError, AttributeError):
                continue
            if isinstance(sha, str) and re.fullmatch(r"[0-9a-f]{64}", sha):
                shas.add(sha)
    return shas


def content_sha(text):
    """Hash the complete note, matching enrichContentSha (Dart)."""
    text = helper_name.old_names(text)
    return hashlib.sha256((text.rstrip(" \t\r\n") + "\n").encode("utf-8")).hexdigest()


def body_lines(text):
    """(1-based line number, line) pairs of user-written text.

    Drops the header, headings, marker comment and generated `- Read:` and
    `- Added:` lines
    (the `== Reading` section has no end marker; user text follows it).
    """
    text = helper_name.old_names(text)
    lines = text.split("\n")
    kept, in_header, in_translation = [], False, False
    for number, line in enumerate(lines, 1):
        stripped = line.strip()
        if stripped.startswith("="):
            in_translation = stripped.startswith("== Translation")  # audio: same words in another language
        if in_translation or stripped.startswith(("#import", "#tylog.attachment", "#anthorum.attachment", "#image(")):
            continue
        if stripped.startswith(("#show: tylog.note.with(", "#show: anthorum.note.with(")):
            in_header = not stripped.endswith(")")
            continue
        if in_header:
            in_header = stripped != ")"
            continue
        if not stripped or stripped.startswith(("=", "- Read:", "- Added:", "//")):
            continue
        kept.append((number, line))
    return kept


def read_index(vault):
    try:
        raw = (vault / "_index/index.json").read_bytes()
        return json.loads(gzip.decompress(raw) if raw[:2] == b"\x1f\x8b" else raw)
    except (OSError, ValueError):
        return {}


def base_kinds(vault):
    """Domain class -> core entity kind, through is_a in the vault's ontologies
    (_system/settings/ontology/*.json), so a "lab" is offered as a "place"."""
    parents = {}
    for path in sorted((Path(vault) / "_system/settings/ontology").glob("*.json")):
        try:
            classes = json.loads(path.read_text(encoding="utf-8")).get("classes") or {}
        except (OSError, ValueError, AttributeError):
            continue
        for kind, entry in classes.items():
            if isinstance(entry, dict) and isinstance(entry.get("is_a"), str):
                parents[kind.strip().lower()] = entry["is_a"].strip().lower()
    bases = {}
    for kind in parents:
        seen, current = set(), kind
        while current not in LINKABLE and current in parents and current not in seen:
            seen.add(current)
            current = parents[current]
        if current in LINKABLE:
            bases[kind] = current
    return bases


def domain_mention_types(vault):
    """Domain classes the model may name as a mention's `type`: the keys of base_kinds(vault) that are not already in MENTION_TYPES, sorted."""
    return sorted(kind for kind in base_kinds(vault) if kind not in MENTION_TYPES)


def known_entities(index, bases=None):
    bases = bases or {}
    return [{"id": note["id"], "title": note["title"], "kind": kind,
             "aliases": note.get("aliases") or []}
            for note in index.get("notes", [])
            for kind in [bases.get(note.get("kind"), note.get("kind"))]
            if kind in LINKABLE and kind != "equipment"]


def legacy_known_entities(index, limit=200):
    notes = index.get("notes", [])
    regular = [{"id": note["id"], "title": note["title"], "kind": note["kind"],
                "aliases": note.get("aliases") or []}
               for note in notes if note.get("kind") in ENTITY_KINDS and note.get("kind") != "equipment"][:limit]
    equipment = [{"id": note["id"], "title": note["title"], "kind": "equipment"}
                 for note in notes if note.get("kind") == "equipment"][:150]
    return regular + equipment


def _fold(text):
    return "".join(c for c in unicodedata.normalize("NFKD", text.casefold())
                   if not unicodedata.combining(c))


def _tokens(text):
    return {token for token in re.findall(r"\w+", _fold(text))
            if len(token) >= 3 or any("\u4e00" <= c <= "\u9fff" for c in token)}


def select_candidates(lines, entities, recent=(), limit=30):
    day_tokens = set().union(*(_tokens(_plain(text)) for _, text in lines)) if lines else set()
    ranked = []
    for position, entity in enumerate(entities):
        names = [entity.get("title", ""), *(entity.get("aliases") or [])]
        shared = set().union(*(_tokens(name) for name in names)) & day_tokens
        if shared:
            ranked.append((sum(map(len, shared)), len(shared), position, entity))
    ranked.sort(key=lambda row: (-row[0], -row[1], row[2]))
    chosen = [row[3] for row in ranked[:limit]]
    chosen_ids = {item["id"] for item in chosen}
    by_id = {item["id"]: item for item in entities}
    for entity_id in recent:
        if len(chosen) >= limit:
            break
        if entity_id not in chosen_ids and entity_id in by_id:
            chosen.append(by_id[entity_id])
            chosen_ids.add(entity_id)
    return chosen


def _plain(line):
    """A journal line as the user reads it: no list marker, time or markup."""
    line = re.sub(r"#(?:tylog|anthorum)\.[\w-]+\([^)]*\)(\[([^\]]*)\])?", r"\2", line)
    line = re.sub(r"^\s*(?:\\-|[-+*]|\d+\.)\s+", "", line)
    return re.sub(r"^\d{1,2}:\d{2}\s+", "", line).strip()


# A page that starts at least this many journal lines is a marker the user
# files lines under ("- 21:50 @fixit ..."). Most used first, at most MAX.
MIN_MARKER_USES = 5
MAX_MARKERS = 12
MARKER_RECENT_DAYS = 365  # a marker not used for a year has gone stale
_LINE_START_LINK = re.compile(
    r'^\s*(?:(?:\\-|[-+*]|\d+\.)\s+)?(?:\d{1,2}:\d{2}\s+)?#(?:tylog|anthorum)\.ref-note\("([^"]+)"\)(\[[^\]]*\])?')


def load_markers(vault, task, index):
    """Marker pages, each with lines the user filed under it (examples) and
    lines they rejected (counter-examples).

    By default the markers are discovered: pages that start at least
    MIN_MARKER_USES journal lines. tasks.enrich.markers (names) overrides.
    Start more lines with a page and it becomes a marker; file more lines and
    its examples get better: this is how detection improves.
    """
    by_name = {}
    for note in index.get("notes", []):
        for name in (note["id"], note["title"], *(note.get("aliases") or [])):
            by_name.setdefault(name, note)
    filed = defaultdict(list)  # note id -> filed lines, newest day first
    last_used = {}
    for day in sorted((vault / "daily").glob("*/*/*.typ"), reverse=True):
        for line in day.read_text(encoding="utf-8").splitlines():
            match = _LINE_START_LINK.match(line)
            if not match:
                continue
            # A link to a page that does not exist yet ("Чай") is a marker too:
            # its name is its id.
            id = by_name[match.group(1)]["id"] if match.group(1) in by_name else match.group(1)
            last_used.setdefault(id, day.stem)
            if text := _plain(line[match.end():]):
                filed[id].append(text[:200])
    wanted = task.get("markers")
    if isinstance(wanted, list):
        ids = [by_name[name]["id"] if name in by_name else name
               for name in wanted if isinstance(name, str)]
    else:
        recent = (datetime.now().date() - timedelta(days=MARKER_RECENT_DAYS)).isoformat()
        ids = sorted((id for id, lines in filed.items()
                      if len(lines) >= MIN_MARKER_USES and last_used[id] >= recent),
                     key=lambda id: -len(filed[id]))[:MAX_MARKERS]
    if not ids:
        return []
    rejected = defaultdict(list)
    answers = []
    for ledger in (vault / "_system/enrich/feedback").glob("*.jsonl"):
        for row in ledger.read_text(encoding="utf-8").splitlines():
            try:
                event = json.loads(row)
            except ValueError:
                continue
            if (event.get("decision") in ("reject", "forgotten", "recalled")
                    and str(event.get("entity", "")).startswith("marker:")):
                answers.append(event)
    # What the owner forgot in the app teaches nothing (lessons.dart).
    stashed = {}
    for event in sorted(answers, key=lambda e: str(e.get("at", ""))):
        id, surface = event["entity"][7:], event.get("surface", "")
        if event["decision"] == "reject":
            rejected[id].append(surface)
        elif event["decision"] == "forgotten":
            if surface in rejected[id]:
                rejected[id].remove(surface)
                stashed[id, surface] = True
        elif stashed.pop((id, surface), None):
            rejected[id].append(surface)
    titles = {note["id"]: note["title"] for note in by_name.values()}
    # Fewer examples each when there are many markers: the prompt stays small.
    per = 8 if len(ids) <= 2 else 4
    return [{"id": id, "title": titles.get(id, id), "examples": filed[id][:per],
             "not": [text[:200] for text in rejected[id][-4:]]} for id in ids]


def parse_reply(reply, lines, markers=(), domain_types=()):
    """Validate mentions, loans and markers against the journal lines."""
    reply = reply.strip()
    if reply.startswith("```"):
        reply = re.sub(r"^```[^\n]*\n", "", reply)
        reply = re.sub(r"\s*```$", "", reply)
    value = json.loads(reply)
    if not isinstance(value, dict):
        raise ValueError("Enrichment reply must be a JSON object")
    by_number = dict(lines)
    mentions = []
    for item in value.get("mentions") or []:
        if not isinstance(item, dict):
            continue
        surface, line = item.get("surface"), item.get("line")
        if not isinstance(surface, str) or not surface.strip() or not isinstance(line, int):
            continue
        pattern = r"(?<![^\W_])" + re.escape(_fold(surface.strip())) + r"(?![^\W_])"
        if line not in by_number or not re.search(pattern, _fold(by_number[line])):
            continue  # hallucinated or mis-numbered
        kind = item.get("type") if item.get("type") in (*MENTION_TYPES, *domain_types) else "topic"
        hints = [hint for hint in item.get("hints") or [] if isinstance(hint, str) and hint.strip()]
        mention = {"surface": surface.strip(), "type": kind, "line": line, "hints": hints[:5]}
        if isinstance(item.get("entity"), str) and item["entity"]:
            mention["entity"] = item["entity"]
        mentions.append(mention)
    equipment_lines = {mention["line"] for mention in mentions if mention["type"] == "equipment"}
    loans, loan_lines = [], set()
    for item in value.get("loans") or []:
        if not isinstance(item, dict):
            continue
        line = item.get("line")
        if not isinstance(line, int) or line not in by_number or line not in equipment_lines or line in loan_lines:
            continue
        loan = {"line": line}
        borrower = item.get("borrower")
        if isinstance(borrower, str) and borrower.strip() and _fold(borrower.strip()) in _fold(by_number[line]):
            loan["borrower"] = borrower.strip()
        purpose = item.get("purpose")
        if purpose in ("class", "lab", "research", "take-home", "consultation"):
            loan["purpose"] = purpose
        topic = item.get("topic")
        if isinstance(topic, str) and topic.strip():
            loan["topic"] = topic.strip()[:80]
        loans.append(loan)
        loan_lines.add(line)
    keywords = [word.strip() for word in value.get("keywords") or []
                if isinstance(word, str) and word.strip()][:10]
    ids = {marker["id"]: marker["title"] for marker in markers}
    # Models answer with the title as often as with the id: accept both.
    by_name = {**{title: id for id, title in ids.items()}, **{id: id for id in ids}}
    marked = []
    for item in value.get("markers") or []:
        if not isinstance(item, dict) or item.get("marker") not in by_name:
            continue
        marker, line = by_name[item["marker"]], item.get("line")
        if line not in by_number or any(f'ref-note("{name}")' in by_number[line]
                                        for name in (marker, ids[marker])):
            continue  # unknown line, or already tagged by the user
        if {"line": line, "marker": marker} not in marked:
            marked.append({"line": line, "marker": marker})
    # The model skips lines that "already carry" the word, so a line that starts
    # with the marker's name as plain text ("- 23:08 fixit crash") is found here.
    for marker in markers:
        name = _fold(marker["title"])
        for number, text in lines:
            plain = _plain(text)
            if (len(name) < 3 or "ref-note" in text or plain[:200] in marker["not"]
                    or not _fold(plain).startswith(name)
                    or _fold(plain)[len(name):len(name) + 1].isalnum()):
                continue
            if {"line": number, "marker": marker["id"]} not in marked:
                marked.append({"line": number, "marker": marker["id"]})
    return mentions, keywords, marked, loans


SYSTEM_PROMPT = """You read one day of a personal journal and list what it mentions.
Return only a JSON object:
{"mentions": [{"surface": str, "type": "person|place|organization|software|project|event|topic|equipment",
  "line": int, "hints": [str], "entity": str?}], "keywords": [str],
 "loans": [{"line": int, "borrower": str?, "purpose": "class|lab|research|take-home|consultation"?, "topic": str?}]}
Rules:
- surface is copied exactly from that line (any language, keep the original script and case).
- line is the number shown before the text.
- hints: other forms the same name may take: full name, nickname or diminutive expansion,
  transliteration (e.g. "Катя" -> ["Екатерина", "Katya", "Katia"]). Never invent surnames.
- entity: the id from CANDIDATE ENTITIES, a short list; omit entity when the text does not make it certain.
- equipment: a physical lab item or kit a person borrowed, asked for or returned ("VR glasses no. 3",
  "ESP32 board", "Equipment A"). Keep numbers in surface exactly as written ("VR glasses no. 3",
  "VR-очки №3"); hints are other spellings/numbers/language of the same item ("VR glasses 3",
  "VR-очки 3"). For "Equipment A and B" return two mentions, surfaces "Equipment A" and "B",
  each copied from the line. Keep every distinguishing word in the equipment surface exactly as
  written: colour ("the yellow Quest 3" -> "yellow Quest 3", "синюю гарнитуру"), unit number and
  bracket index ("QUEST 3 [2]"); never shorten it to the bare model name.
- loans: only for a line where someone takes, books for, asks for, returns or is given lab equipment.
  borrower is copied from that line (a name, "student", "студент", or a student number such as
  "student 2031"). A teacher taking or using equipment is the borrower; for a teacher's class
  with a student, the student is the borrower. purpose: class = for a taught class/course,
  lab = working in the lab, research = research work,
  take-home = taken away, consultation = booked an appointment/help. topic is the problem or subject
  in a few words, copied or shortened, in the line language. Omit unknown fields; never invent.
- software: an app, program, online service or platform (Nextcloud, TikTok, Ollama). A name that
  is both a company and its product is software when the line is about using it, organization
  when the line is about the company itself.
- Only real named people, places, organizations, software, projects and events, plus at most a few
  topics the user clearly worked on. No pronouns, dates, times or generic nouns.
- keywords: up to 8 short topic words for the whole day, in the journal's language.
- MARKERS: the user starts some lines with a marker page to file them (e.g. "fixit"). Return
  marker assignments judging by the examples; skip lines already carrying it and counter-examples.
  Return [] when none fit.
No commentary."""


MAX_REPLY_TOKENS = 8000  # normal days stop at 100-600 tokens; 2022-07-19 needed > 4000
MAX_CHARS = 30000  # ~12k tokens of Cyrillic: fits the 64k context with room to answer


def _numbered_lines(lines):
    # ponytail: long imported pages are cut at MAX_CHARS; chunk them if their
    # tails turn out to matter.
    numbered, size = [], 0
    for number, line in lines:
        size += len(line) + 8
        if size > MAX_CHARS:
            break
        numbered.append(f"{number}: {line}")
    numbered = "\n".join(numbered)
    return numbered


def build_messages(lines, candidates, markers=(), domain_types=()):
    numbered = _numbered_lines(lines)
    parts = []
    if markers:
        guide = json.dumps([{"id": m["id"], "title": m["title"], "examples": m["examples"],
                             "counter_examples": m["not"]} for m in markers], ensure_ascii=False)
        parts.append(f"MARKERS: {guide}")
    parts.append(f"CANDIDATE ENTITIES: {json.dumps(candidates, ensure_ascii=False)}")
    if domain_types:
        parts.append(f"EXTRA MENTION TYPES: {json.dumps(list(domain_types), ensure_ascii=False)}")
    parts.append(f"JOURNAL:\n{numbered}")
    system = SYSTEM_PROMPT
    if domain_types:
        system += "\nA mention's type may also be one of EXTRA MENTION TYPES.\n"
    return [{"role": "system", "content": system},
            {"role": "user", "content": "\n\n".join(parts)}]


def build_messages_legacy(lines, entities, markers=()):
    numbered = _numbered_lines(lines)
    known = json.dumps(entities, ensure_ascii=False)
    marker_rule = ('- MARKERS: the user starts some lines with a marker page to file them (e.g. "fixit"). Return\n'
                   '  marker assignments judging by the examples; skip lines already carrying it and counter-examples.\n'
                   '  Return [] when none fit.\n')
    system = SYSTEM_PROMPT.replace(
        '- entity: the id from CANDIDATE ENTITIES, a short list; omit entity when the text does not make it certain.\n',
        '- entity: the id from KNOWN ENTITIES only when the text makes it certain; otherwise omit.\n')
    system = system.replace(marker_rule, "")
    if markers:
        system += """
MARKERS: the user starts some lines with a marker page to file them (e.g. "fixit" for a
problem to fix). Also return "markers": [{"line": int, "marker": id}] for each line the
user would file under that marker, judging by the examples; skip lines that already
carry it, and lines like the counter-examples. Return [] when none fit."""
        guide = json.dumps([{"id": m["id"], "title": m["title"], "examples": m["examples"],
                             "counter_examples": m["not"]} for m in markers], ensure_ascii=False)
        known = f"{known}\n\nMARKERS: {guide}"
    return [{"role": "system", "content": system},
            {"role": "user", "content": f"KNOWN ENTITIES: {known}\n\nJOURNAL:\n{numbered}"}]


def load_task(vault):
    settings = tw._read_json(tw._settings_path_for(vault / "_system/settings/ai.json"))
    tasks = settings.get("tasks") if isinstance(settings.get("tasks"), dict) else {}
    task = tasks.get("enrich") if isinstance(tasks.get("enrich"), dict) else {}
    connections = [entry for entry in settings.get("connections") or [] if isinstance(entry, dict)
                   and isinstance(entry.get("id"), str) and isinstance(entry.get("url"), str)]
    return task, connections


def make_chat(task, connections):
    """Chat over the task's `priority` list (A, B, C ...), else its connection then fallback_connection.
    Kinds: OpenAI-compatible servers and the subscription clients in tw.CLI."""
    order = task.get("priority") or [task.get("connection"), task.get("fallback_connection")]
    chosen = [next(c for c in connections if c["id"] == identifier)
              for identifier in order if identifier and any(c["id"] == identifier for c in connections)]
    if not chosen and not task.get("connection") and not task.get("priority"):
        chosen = [None]  # legacy default: ANTHORUM_LLM_URL or the pi "studio" provider
    if not chosen:
        raise ValueError(f"Unknown enrich connection: {task.get('connection')}")

    def chat(messages):
        errors = []
        for connection in chosen:
            base, key = tw.connection_credentials(connection)
            if connection and connection.get("kind") in tw.CLI:
                try:
                    return tw.cli_chat(connection["kind"], messages), connection["kind"], connection["id"]
                except Exception as error:
                    errors.append(str(error))
                    continue
            if not base:
                errors.append("no url")
                continue
            headers = {"Content-Type": "application/json"}
            if key:
                headers["Authorization"] = f"Bearer {key}"
            try:
                model = os.environ.get("ANTHORUM_LLM_MODEL") or (
                    task.get("model") if connection is chosen[0]
                    else (connection or {}).get("model") or task.get("fallback_model"))
                loaded = tw.probe_connection(base, key)["loaded"]
                if not model:
                    if not loaded:
                        raise ValueError("no model loaded")
                    model = loaded[0]
                elif model not in loaded:
                    # Another job swapped the server's model: load ours back
                    # (64k context) rather than answer with whatever is there.
                    def request(route, body=None):
                        url = route if route.startswith("http") else base.rstrip("/") + route
                        data = json.dumps(body).encode("utf-8") if body is not None else None
                        with urlopen(Request(url, data=data, headers=headers),
                                     timeout=900 if route.endswith("/load") else 60) as response:
                            return json.load(response)
                    tw.ensure_model(base, key, model, request)
                # Thinking off + JSON-constrained: ~3 s per day instead of ~80 s on
                # Ornith 35b (2026-10-30 bench, 20 days); the cap stops runaway replies.
                payload = json.dumps({"model": model, "temperature": 0, "messages": messages,
                                      "max_tokens": MAX_REPLY_TOKENS,
                                      "chat_template_kwargs": {"enable_thinking": False},
                                      # Ollama ignores the template flag; without this Gemma 4 spent
                                      # the reply budget thinking and returned empty content.
                                      "reasoning_effort": "none",
                                      "response_format": {"type": "json_object"}}).encode("utf-8")
                with urlopen(Request(base.rstrip("/") + "/chat/completions", data=payload,
                                     headers=headers), timeout=900) as response:  # long days on a 35b model
                    reply = json.load(response)["choices"][0]["message"]["content"]
                return reply, model, connection["id"] if connection else "default"
            except Exception as error:
                message = str(error)
                errors.append(message.replace(key, "[redacted]") if key else message)
        raise ValueError("; ".join(errors))

    return chat


def due(task, state, now, force=False):
    mode = task.get("mode", "off")
    if force or mode in ("watch", "both"):
        return True
    when = task.get("time") or "03:00"
    if mode == "schedule":
        local = now.astimezone()
        return (re.fullmatch(r"(?:[01]\d|2[0-3]):[0-5]\d", when) is not None
                and local.strftime("%H:%M") >= when
                and state.get("last_scheduled_date") != local.date().isoformat())
    return False


def mentions_path(vault, note):
    """The note's folder bundle (enrich_store), where its record is written."""
    return enrich_store.bundle_path(vault, note.relative_to(vault))


def _entity_name_map(index):
    result = {}
    for entity in known_entities(index):
        for name in (entity["id"], entity["title"], *(entity.get("aliases") or [])):
            result[name] = entity["id"]
    return result


def recent_entity_ids(vault, index, day_iso, days=7):
    vault = Path(vault)
    try:
        end = datetime.strptime(day_iso, "%Y-%m-%d").date()
    except (TypeError, ValueError):
        end = datetime.now().date()
    names = _entity_name_map(index)
    ordered, seen = [], set()
    for offset in range(1, days + 1):
        date = end - timedelta(days=offset)
        relative = Path("daily") / f"{date:%Y}" / f"{date:%m}" / f"{date.isoformat()}.typ"
        note = vault / relative
        ids = []
        data = enrich_store.read(vault, relative)
        ids.extend(item.get("entity") for item in data.get("mentions", []) if isinstance(item, dict))
        ids.extend(match.group(1) for match in re.finditer(r'#(?:tylog|anthorum)\.ref-note\("([^"\\]+)"\)',
                                                           note.read_text(encoding="utf-8") if note.exists() else ""))
        for name in ids:
            entity_id = names.get(name)
            if entity_id and entity_id not in seen:
                seen.add(entity_id)
                ordered.append(entity_id)
    return ordered


def _write_json_atomic(path: Path, data) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    temporary.replace(path)


def run_once(vault, *, chat=None, now=None, state_path=None, limit=20, clock=time.time,
             since_days=90, include_notes=False):
    vault = Path(vault).resolve()
    now = now or datetime.now(timezone.utc)
    state_path = Path(state_path or app_paths.workers_dir() / "enrich-state.json")
    # Old one-file-per-note records go into folder bundles (no-op once done).
    enrich_store.bundle(vault)
    state = tw._read_json(state_path)
    task, connections = load_task(vault)
    requested = tw._read_json(vault / "_system/enrich/run-request.json").get("requested_at")
    force = bool(requested) and requested != state.get("last_run_request")
    if any((vault / "_system/enrich/fill/requests").glob("*.json")):
        # "Fill info" is an explicit request: answer it whatever the schedule.
        try:
            fill_worker.process(vault, chat or make_chat(task, connections))
        except Exception as error:
            print(f"fill: {error}")
    if not due(task, state, now, force):
        return 0
    chat = chat or make_chat(task, connections)
    index = read_index(vault)
    entities = known_entities(index, base_kinds(vault))
    domain_types = domain_mention_types(vault)
    markers = load_markers(vault, task, index)
    failures = state.setdefault("failures", {})
    reviewed = reviewed_shas(vault)
    done = 0
    # Older days only on "process now": a full backfill is ~80 s per note on a
    # 35b model, about a day of compute for a few years of journal.
    oldest = (now.astimezone().date() - timedelta(days=since_days)).isoformat()
    notes = [note for note in sorted((vault / "daily").glob("*/*/*.typ"), reverse=True)
             if force or note.stem >= oldest]  # newest day first
    # Voice notes (transcripts) join the journal: speech is where mentions hide.
    notes += [path for path in sorted((vault / "notes").glob("Audio *.typ"))
              if 'kind: "audio"' in path.read_text(encoding="utf-8")[:800] and path not in notes]
    # Screenshots (OCR text + description), newest first, after the journal.
    notes += sorted((vault / "screenshots").rglob("shot-*.typ"), reverse=True)
    if include_notes:
        # Pages (Logseq imports included) after the journal. Articles are
        # machine text about other people: never enriched.
        notes += [path for path in sorted((vault / "notes").rglob("*.typ")) if path not in notes]
    for note in notes:
        if done >= limit:
            break
        if clock() - note.stat().st_mtime < SETTLE_SECONDS:
            continue  # still being typed
        text = note.read_text(encoding="utf-8")
        sha = content_sha(text)
        relative = note.relative_to(vault).as_posix()
        # A failure (server down, timeout) waits for the note to change or for
        # tomorrow: retrying every run would hammer a broken server.
        today = now.astimezone().date().isoformat()
        previous = enrich_store.read(vault, relative)
        if (previous.get("content_sha") == sha and previous.get("prompt") == PROMPT_VERSION) \
                or failures.get(relative) == [sha, today]:
            continue
        lines = body_lines(text)
        try:
            if lines:
                candidates = select_candidates(lines, entities,
                                               recent_entity_ids(vault, index, note.stem))
                messages = build_messages(lines, candidates, markers, domain_types)
                request = request_sha(messages)
                reply, model, connection = chat(messages)
                mentions, keywords, marked, loans = parse_reply(reply, lines, markers, domain_types)
            else:
                mentions, keywords, marked, loans, model, connection = [], [], [], [], None, None
                request = None
        except Exception as error:
            failures[relative] = [sha, today]
            print(f"enrich: {relative}: {error}", file=sys.stderr)
            done += 1
            continue
        failures.pop(relative, None)
        result = {"schema": 1, "prompt": PROMPT_VERSION, "note": relative, "content_sha": sha,
                  "extracted_at": now.astimezone(timezone.utc).isoformat(),
                  # Cache hits stay keyed on content_sha + prompt (no backfill when an
                  # entity appears); request_sha + model make the record replayable.
                  "model": model, "connection": connection, "request_sha": request,
                  "host": host_name(),
                  "mentions": mentions, "keywords": keywords, "markers": marked, "loans": loans}
        # A record a decision was made on is kept, write-once, before it is replaced.
        if previous.get("request_sha") in reviewed:
            kept = vault / "_system/enrich/reviewed" / f"{previous['request_sha']}.json"
            if not kept.exists():
                kept.parent.mkdir(parents=True, exist_ok=True)
                kept.write_text(json.dumps(previous, ensure_ascii=False, indent=2) + "\n",
                                encoding="utf-8")
        enrich_store.write(vault, relative, result)
        done += 1
    if force:
        state["last_run_request"] = requested
    if task.get("mode") == "schedule" and done < limit:
        state["last_scheduled_date"] = now.astimezone().date().isoformat()
    _write_json_atomic(state_path, state)
    return done


_URL = re.compile(r'https?://[^\s<>\]\)"]+')
# Pages that are never articles: sign-ins, searches, access errors, images.
_NOT_ARTICLES = re.compile(
    r"//(?:login|accounts|auth)\.|google\.[a-z.]+/search|/_layouts/|AccessDenied"
    r"|\.(?:png|jpe?g|gif|webp|svg|zip)(?:[?#]|$)", re.IGNORECASE)
LINK_DAYS = 7  # the automatic link collector looks this far back


def _unescape(text):
    """Same as unescapeMarkup in anthorum_core: job ids must agree with the app's."""
    return re.sub(r"\\([\\#$*_`<>@\[\]~=\-+/])", r"\1", text)


def bare_links(text):
    """Web links typed as plain text (not in a call or on a comment line)."""
    urls = []
    for line in text.splitlines():
        if line.lstrip().startswith("//"):
            continue
        for match in _URL.finditer(line):
            before = line[:match.start()]
            call = before.rfind("#")
            if call >= 0 and re.match(r"#[\w.-]+[(\[]", before[call:]) and "]" not in before[call:]:
                continue
            urls.append(_unescape(re.sub(r"[.,;:!?]+$", "", match.group(0))))
    return urls


def _recent_article_links(vault, now, clock):
    oldest = (now.astimezone().date() - timedelta(days=LINK_DAYS)).isoformat()
    for note in sorted((vault / "daily").glob("*/*/*.typ"), reverse=True):
        if note.stem < oldest:
            break
        if clock() - note.stat().st_mtime < SETTLE_SECONDS:
            continue
        for url in bare_links(note.read_text(encoding="utf-8")):
            if not _NOT_ARTICLES.search(url):
                yield note, url


def _note_articles_off(vault, now, clock=time.time):
    marker = vault / "_system/enrich/articles-off.json"
    links = {url for _, url in _recent_article_links(vault, now, clock)}
    if links:
        _write_json_atomic(marker, {"mode": "off", "links": len(links)})
    else:
        marker.unlink(missing_ok=True)


def collect_links(vault, now=None, state=None, clock=time.time):
    """Queue the bare links of recent days as article jobs, when
    tasks.articles.mode says so (watch: soon after writing; schedule: nightly).

    Writes only job files; the app turns each link into a link to its article
    once the article pipeline is done.
    """
    vault = Path(vault).resolve()
    now = now or datetime.now(timezone.utc)
    state = {} if state is None else state
    settings = tw._read_json(tw._settings_path_for(vault / "_system/settings/ai.json"))
    tasks = settings.get("tasks") if isinstance(settings.get("tasks"), dict) else {}
    task = tasks.get("articles") if isinstance(tasks.get("articles"), dict) else {}
    links_state = state.setdefault("links", {})
    if not due(task, links_state, now):
        if task.get("mode", "off") == "off":
            _note_articles_off(vault, now, clock)
        return 0
    (vault / "_system/enrich/articles-off.json").unlink(missing_ok=True)
    jobs = vault / "_system/jobs/articles"
    queued = 0
    for note, url in _recent_article_links(vault, now, clock):
        path = jobs / (hashlib.sha1(url.encode("utf-8")).hexdigest() + ".json")
        if path.exists():
            continue
        jobs.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps({
            "url": url, "shared_at": now.astimezone(timezone.utc).isoformat(),
            "status": "queued", "origin": note.relative_to(vault).as_posix()}) + "\n",
            encoding="utf-8")
        queued += 1
    if task.get("mode") == "schedule":
        links_state["last_scheduled_date"] = now.astimezone().date().isoformat()
    return queued


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--vault", required=True, type=Path)
    parser.add_argument("--once", required=True, action="store_true")
    parser.add_argument("--limit", type=int, default=20, help="Notes per run (bounds backfill cost)")
    parser.add_argument("--since-days", type=int, default=90,
                        help="Days covered without a process-now request")
    parser.add_argument("--state", type=Path, default=None)
    parser.add_argument("--wait", action="store_true",
                        help="Wait for a running worker instead of exiting (manual backfill)")
    parser.add_argument("--include-notes", action="store_true",
                        help="Also read notes/ (pages, Logseq imports) after the journal")
    args = parser.parse_args(argv)
    # One worker per Mac: a manual backfill and the LaunchAgent would
    # otherwise pay the model twice for the same notes.
    args.state = args.state or app_paths.workers_dir() / "enrich-state.json"
    lock_path = app_paths.workers_dir() / "enrich.lock"
    lock_path.parent.mkdir(parents=True, exist_ok=True)
    with open(lock_path, "w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | (0 if args.wait else fcntl.LOCK_NB))
        except BlockingIOError:
            return
        state = tw._read_json(args.state)
        collect_links(args.vault, state=state)
        _write_json_atomic(args.state, state)
        run_once(args.vault, state_path=args.state, limit=args.limit, since_days=args.since_days,
                 include_notes=args.include_notes)


if __name__ == "__main__":
    main()
