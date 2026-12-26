#!/usr/bin/env python3
"""A contact book from the introductions in a Telegram group: one person page per member who introduced themselves.

    python3 tool/contact_book.py import EXPORT VAULT [--limit N] [--dry-run]
    python3 tool/contact_book.py pdf VAULT [--title TITLE] [--not-asked]
    python3 tool/contact_book.py tags VAULT
    python3 tool/contact_book.py remove VAULT TELEGRAM_ID

EXPORT is Telegram Desktop's result.json, its folder, or a folder of ChatExport_* folders (the newest export of
the chat already in the vault is read). VAULT is a vault of its own: these are other people's data, so the script refuses a folder that
holds anything else. The introduction stays word for word; a local model (Ollama) only picks which message it is and
lists area, keywords, city, what the person looks for and is open to.

Run it again on a newer export and it adds only new people. It never changes a page it wrote, except to add the photo
an earlier export left out. A page deleted in the vault, or removed with `remove`, does not come back.

Area and keywords are written as tags too, because the app's graph joins pages by tag. `tags` adds them to pages that
an older version wrote; it only adds, and changes nothing else on the page.
"""
import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
from collections import Counter
from pathlib import Path
from urllib.request import Request, urlopen

import vault_files
from typst_text import breaks as _breaks, mark as _mark, string as _string, strings as _list

URL = os.environ.get("CONTACT_BOOK_URL", "http://127.0.0.1:11434")
MODEL = os.environ.get("CONTACT_BOOK_MODEL", "gemma4:12b")
STATE = "_system/contact-book/people.json"
ONTOLOGY = "_system/settings/ontology/contact-book.json"
REPO = Path(__file__).resolve().parents[1]

FIRST = 5  # a member's first messages are looked at whatever they say
LATER = 3  # and this many later ones that read like an introduction
SHORT = 25  # characters; "Всем привет!" says nothing about a person
PHOTO_SECONDS = 600  # a photo sent this soon after the introduction belongs to it
GREETING = re.compile(
    r"меня зовут|мене звати|о себе|обо мне|представ|познаком|знакомств|занимаюсь|my name|about me|i am |i['’]m |"
    r"chamo-me|meu nome|eu sou|(?:^|[.!?,)\n]\s*)я\s*(?:[-–—]\s*)?(?!не\b|уже\b|бы\b|тоже\b|так\b|только\b)[^\W\d_]{3,}", re.I)
# A link to somebody else (the person who invited them) or to a place is not the member's own page.
NOT_OWN = re.compile(r"://(?:t\.me|telegram\.me)/|://(?:maps\.|goo\.gl/maps|(?:www\.)?google\.[a-z.]+/maps)", re.I)

AREAS = ["музыка", "фото", "видео и кино", "дизайн", "живопись и иллюстрация", "театр и перформанс", "танец", "тексты",
         "мода", "ремесло", "тату", "ивенты", "ИТ и игры", "маркетинг", "обучение", "красота и здоровье", "другое"]
OPEN_TO = ["платная работа", "совместные проекты", "знакомства", "помощь другим"]
WORDS = {"type": "array", "items": {"type": "string"}, "maxItems": 8}
SCHEMA = {
    "type": "object",
    "properties": {
        "intro": {"type": "array", "items": {"type": "integer"}},
        "name": {"type": "string"},
        "area": {"type": "array", "items": {"type": "string", "enum": AREAS}, "maxItems": 3},
        "keywords": WORDS,
        "looking_for": {**WORDS, "maxItems": 5},
        "open_to": {"type": "array", "items": {"type": "string", "enum": OPEN_TO}},
        "city": {"type": "string"},
    },
    "required": ["intro", "name", "area", "keywords", "looking_for", "open_to", "city"],
}
PROMPT = """You read the first messages of ONE member of a Telegram group of creative people in and around Lisbon.
New members are asked to say a few words about themselves. Reply with JSON only.

intro: the ids of the messages where the member introduces THEMSELVES (who they are, what they do). Usually one id,
more only when the introduction continues in the next message. A question, a request, a greeting with nothing about
the person, an answer to somebody, or an advert for somebody else's event is NOT an introduction. When there is no
introduction, an advert of the member's OWN work that shows what they do counts as one. Neither: [].
name: the member's own first name or full name as they give it, else "". Not a profession, not a greeting, not the
name of somebody they thank or mention.
area: 1 to 3 areas from the list, only what the member does. "дизайн" only for a designer, "ивенты" only for somebody
who organises events (a musician who performs is "музыка"); painting, drawing and comics are "живопись и иллюстрация".
keywords: 3 to 8 short keywords in Russian, lower case, nominative, professions in the masculine form: professions,
skills, instruments, styles, tools that the member HAS. Not what they look for in others. Never guess. Not "Лиссабон",
not "творчество". Keep a brand or tool name as written. When a keyword of the list below means the same, use it
exactly as it is there.
looking_for: whom or what they say they look for, short, in Russian; [] when they do not say.
open_to: [] unless they say it in words. "платная работа" = they offer services or take orders.
city: the city they live in NOW, in Russian, only if they name it, else "". Not a country, not where they come from."""

FIELDS = {
    "area": {"options": AREAS, "label": "Area"},
    "keywords": {"options": [], "label": "Keywords"},
    "looking_for": {"options": [], "label": "Looking for"},
    "open_to": {"options": OPEN_TO, "label": "Open to"},
    "city": {"type": "string", "label": "City"},
    "link": {"type": "url", "label": "Link"},
    "intro_link": {"type": "url", "label": "Message in Telegram"},
    "introduced": {"type": "date", "label": "Introduced"},
    # Whether the person agreed to be shown outside the vault, and what. Set by hand; nothing publishes yet.
    "publish": {"options": ["not asked", "yes", "no"], "max": 1, "label": "May be published"},
    "publish_fields": {"options": ["introduction", "area", "keywords", "looking_for", "open_to", "city", "link", "pictures"],
                       "label": "Fields that may be published"},
}


def text_of(message):
    return "".join(part.get("text", "") for part in message.get("text_entities") or [])


def find_export(path, chat=None):
    """The newest export under `path`, of the group `chat` when the vault already belongs to one."""
    path = Path(path)
    if path.is_file():
        files = [path]
    else:
        files = [path / "result.json", *path.glob("ChatExport_*/result.json")]
        files = sorted((f for f in files if f.is_file()), key=lambda f: f.stat().st_mtime, reverse=True)
    for file in files:
        try:
            data = json.loads(file.read_text("utf-8"))
        except ValueError:  # Telegram is still writing it
            print(f"{file.parent.name} is not a finished export, skipped", file=sys.stderr)
            continue
        if "group" in str(data.get("type")) and chat in (None, data.get("id")):
            return data, file.parent
    raise SystemExit(f"No export of this group in {path}")


def by_member(data):
    members = {}
    for message in data["messages"]:
        if message.get("type") == "message" and str(message.get("from_id", "")).startswith("user"):
            members.setdefault(message["from_id"][4:], []).append(message)
    return members


def candidates(messages):
    """The messages that may be the introduction: the first ones, and later ones that read like one."""
    own = [m for m in messages if not m.get("forwarded_from") and len(text_of(m)) >= SHORT]
    later = [m for m in own[FIRST:] if GREETING.search(text_of(m))]
    return own[:FIRST] + later[:LATER]


def ask_model(messages, keywords=()):
    """The local model's answer about one member. `keywords` are the book's own, so one skill keeps one spelling."""
    lines = [{"id": m["id"], "answers_somebody": "reply_to_message_id" in m, "text": text_of(m)[:3000]}
             for m in messages]
    payload = {"model": MODEL, "stream": False, "think": False, "format": SCHEMA,
               "options": {"temperature": 0, "num_ctx": 12288},
               "messages": [{"role": "system", "content": PROMPT + "\n\nKeywords in use: " + ", ".join(keywords)},
                            {"role": "user", "content": json.dumps(lines, ensure_ascii=False)}]}
    request = Request(URL.rstrip("/") + "/api/chat", data=json.dumps(payload).encode(),
                      headers={"Content-Type": "application/json"})
    with urlopen(request, timeout=300) as response:
        return json.loads(json.load(response)["message"]["content"])


def _words(values, allowed=None):
    seen = {}
    for value in values if isinstance(values, list) else []:
        value = " ".join(str(value).split()).strip(" .,;")
        if value and (allowed is None or value in allowed):
            seen.setdefault(value.casefold(), value)
    return list(seen.values())


def checked(reply, messages, display):
    """The model's answer with everything the messages do not support left out; None when there is no introduction."""
    chosen = set(reply.get("intro") or [])
    intro = [m for m in messages if m["id"] in chosen]
    if not intro:
        return None
    said = "\n".join(text_of(m) for m in intro).casefold()
    name = " ".join(str(reply.get("name") or "").split())
    if not name or len(name) > 60 or any(word.casefold() not in said for word in name.split()):
        name = ""
    # A one-word name is what half the group is called: the name in Telegram says more.
    if display and (not name or (" " not in name and name.casefold() in display.casefold())):
        name = display
    city = " ".join(str(reply.get("city") or "").split())
    latin = {"лисс": "lisb", "порт": "port", "каск": "casc", "синт": "sint", "сету": "set"}
    stem = city.casefold()[:4]
    if stem not in said and latin.get(stem, stem) not in said:
        city = ""
    return {"intro": intro, "name": name or "Без имени", "city": city,
            "area": _words(reply.get("area"), AREAS), "keywords": _words(reply.get("keywords"))[:8],
            "looking_for": _words(reply.get("looking_for"))[:5], "open_to": _words(reply.get("open_to"), OPEN_TO)}


def _url(part):
    kind, text = part.get("type"), part.get("text", "")
    if kind == "text_link":
        return part.get("href") or None
    if kind == "link":
        return text if "://" in text else "https://" + text
    if kind == "mention":
        return "https://t.me/" + text.lstrip("@")
    return "mailto:" + text if kind == "email" else None


def original(message):
    """The message as written, with its links kept (Telegram hides some behind a word)."""
    out = []
    for part in message.get("text_entities") or []:
        text, url = part.get("text", ""), _url(part)
        if url and text.strip():
            core = text.strip()
            start = text.index(core)
            out += [_mark(text[:start]), f"#link({_string(url)})[{_mark(core)}]", _mark(text[start + len(core):])]
        else:
            out.append(_mark(text))
    # `;` right after a call would end it silently.
    return re.sub(r"\];", r"]\\;", _breaks("".join(out))).strip()


def photo_of(member, intro, folder):
    """The photo sent with the introduction or right after it, when the export has the file."""
    last = int(intro[-1]["date_unixtime"])
    ids = {m["id"] for m in intro}
    for message in member:
        near = message["id"] in ids or 0 <= int(message["date_unixtime"]) - last <= PHOTO_SECONDS
        photo = message.get("photo")
        if near and photo and not message.get("forwarded_from"):
            file = (folder / photo).resolve()
            if file.is_file() and folder.resolve() in file.parents:
                return file
    return None


def save_photo(vault, file):
    data = file.read_bytes()
    path = f"assets/people/{hashlib.sha256(data).hexdigest()[:16]}{file.suffix.lower() or '.jpg'}"
    (vault / path).parent.mkdir(parents=True, exist_ok=True)
    (vault / path).write_bytes(data)
    return path


def page(uid, person, chat, aliases, picture):
    intro = person["intro"]
    links = [url for m in intro for part in m.get("text_entities") or [] if (url := _url(part))
             and url.startswith("http")]
    own = [url for url in links if not NOT_OWN.search(url)]
    message = f"https://t.me/c/{chat}/{intro[0]['id']}"
    fields = [(key, _list(person[key])) for key in ("area", "keywords", "looking_for", "open_to") if person[key]]
    fields += [(key, _string(value)) for key, value in (
        ("city", person["city"]), ("link", own[0] if own else ""), ("intro_link", message),
        ("introduced", intro[0]["date"][:10]), ("pictures", picture or ""), ("publish", "not asked")) if value]
    return (
        '#import "/_system/tylog.typ" as tylog\n\n'
        "#show: tylog.note.with(\n"
        f"  id: {_string('tg-' + uid)},\n"
        f"  title: {_string(person['name'])},\n"
        '  kind: "person",\n'
        f"  date: {_string(intro[0]['date'][:10])},\n"
        f"  tags: {_list(dict.fromkeys(['person', *person['area'], *person['keywords']]))},\n"
        f"  aliases: {_list(aliases)},\n"
        "  project: none,\n"
        "  properties: (" + "".join(f"{_string(key)}: {value}, " for key, value in fields) + "),\n"
        ")\n\n"
        "== In their own words\n\n"
        + "\n\n".join(original(m) for m in intro)
        + f"\n\n#link({_string(message)})[Open in Telegram]\n")


def prepare(vault):
    """Makes the vault, or refuses a folder that is not this script's own."""
    state = vault / STATE
    if not state.exists():
        if vault.exists() and any(p.name != ".DS_Store" for p in vault.iterdir()):
            raise SystemExit(f"{vault} is not empty and not a contact book: give the contact book its own folder")
        for name in ("notes", "assets/people", ".anthorum", "_system/contact-book", "_system/settings/ontology"):
            (vault / name).mkdir(parents=True, exist_ok=True)
        for name in ("tylog.typ", "theme.typ", "export.typ"):
            (vault / "_system" / name).write_bytes((REPO / "typst/vault" / name).read_bytes())
        (vault / ".anthorum/settings.json").write_text(json.dumps({"name": "Anthorum", "version": 5}))
        _write(vault / ONTOLOGY, {
            "schema": 1, "id": "contact-book",
            "classes": {"person": {"is_a": "thing", "fields": list(FIELDS)}},
            "slots": {key: {**{k: v for k, v in slot.items() if k != "options" or v}, "domain": ["person"]}
                      for key, slot in FIELDS.items()}})
        _write(state, {"schema": 1, "chat": None, "people": {}})
    return json.loads(state.read_text("utf-8"))


def _write(path, data):
    vault_files.write_json(path, data, indent=1)


def pages(vault):
    """Telegram id -> page, by the id in the header: a page may be renamed or moved in the app."""
    found = {}
    for file in (vault / "notes").rglob("*.typ"):
        match = re.search(r'^  id: "tg-(\d+)"', file.read_text("utf-8"), re.M)
        if match:
            found[match.group(1)] = file
    return found


def _file(vault, name):
    stem = re.sub(r'[\x00-\x1f<>:"/\\|?*]', "_", name).strip(". ")[:80] or "person"
    path, number = vault / "notes" / f"{stem}.typ", 2
    while path.exists():
        path, number = vault / "notes" / f"{stem} {number}.typ", number + 1
    return path


def keywords_in(vault, most=400):
    """The keywords on the pages, most used first."""
    count = Counter()
    for file in pages(vault).values():
        match = re.search(r'"keywords": \((.*?), \)', file.read_text("utf-8"))
        count.update(re.findall(r'"((?:[^"\\]|\\.)+)"', match.group(1)) if match else [])
    return [word for word, _ in count.most_common(most)]


def add_tags(vault):
    """Adds area and keywords to the tags of the pages that lack them; returns how many pages changed."""
    strings = re.compile(r'"(?:[^"\\]|\\.)*"')  # still quoted and escaped, as they stand in the file
    changed = 0
    for file in pages(Path(vault).expanduser()).values():
        source = file.read_text("utf-8")
        line = re.search(r"^  tags: \((.*)\),$", source, re.M)
        if not line:
            continue
        words = [word for key in ("area", "keywords") for match in [re.search(rf'"{key}": \((.*?), \)', source)] if match
                 for word in strings.findall(match.group(1))]
        old = strings.findall(line.group(1))
        tags = list(dict.fromkeys(old + words))
        if tags != old:
            vault_files.write_text(file, source[:line.start()] + f"  tags: ({''.join(tag + ', ' for tag in tags)}),"
                                   + source[line.end():])
            changed += 1
    return changed


def run(export, vault, *, ask=None, limit=None, dry_run=False, log=print):
    vault = Path(vault).expanduser()
    known = json.loads((vault / STATE).read_text("utf-8")) if (vault / STATE).exists() else None
    data, folder = find_export(Path(export).expanduser(), known and known["chat"])
    if dry_run:
        members = by_member(data)
        waiting = sum(1 for uid, m in members.items() if candidates(m) and uid not in (known or {}).get("people", {}))
        log(f"{len(members)} members wrote, {waiting} to read")
        return {"waiting": waiting}
    state = prepare(vault)
    if state["chat"] not in (None, data["id"]):
        raise SystemExit("This contact book belongs to another group")
    state["chat"] = data["id"]
    log(f"Group: {data.get('name')}")
    people, written = state["people"], pages(vault)
    counts = {"added": 0, "no intro": 0, "photos": 0, "removed": 0, "failed": 0}
    asked = 0
    for uid, member in by_member(data).items():
        entry = people.get(uid)
        if entry and entry["status"] == "removed":
            continue
        if entry and entry["status"] == "added":
            if uid not in written:
                drop_photo(vault, entry.get("photo"))
                people[uid] = {"status": "removed"}
                counts["removed"] += 1
                continue
            source = written[uid].read_text("utf-8")
            if "photo" not in entry and (shown := re.search(r"assets/people/[\w.-]+", source)):
                entry["photo"] = shown.group()
            photo = None if '"pictures":' in source or "pictures:" in source.split("\n)\n")[0] else photo_of(
                member, [m for m in member if m["id"] in entry["intro"]] or member[:1], folder)
            if photo and "  properties: (" in source:
                picture = entry["photo"] = save_photo(vault, photo)
                vault_files.write_text(written[uid], source.replace(
                    "  properties: (", f'  properties: ("pictures": {_string(picture)}, ', 1))
                counts["photos"] += 1
            continue
        found = candidates(member)
        if not found or (entry and found[-1]["id"] <= entry["seen"]):
            continue
        if limit is not None and asked >= limit:
            break
        asked += 1
        display = " ".join((member[-1].get("from") or "").split())
        try:
            person = checked(ask(found) if ask else ask_model(found, keywords_in(vault)), found, display)
        except Exception as error:  # the next run asks again
            counts["failed"] += 1
            log(f"message {found[0]['id']}: {type(error).__name__}: {str(error)[:120]}")
            continue
        if person is None:
            people[uid] = {"status": "no intro", "seen": found[-1]["id"]}
            counts["no intro"] += 1
        else:
            photo = photo_of(member, person["intro"], folder)
            aliases = [display] if display and display != person["name"] else []
            picture = photo and save_photo(vault, photo)
            vault_files.write_text(_file(vault, person["name"]), page(uid, person, data["id"], aliases, picture))
            people[uid] = {"status": "added", "intro": [m["id"] for m in person["intro"]],
                           **({"photo": picture} if picture else {})}
            counts["added"] += 1
            counts["photos"] += bool(photo)
        _write(vault / STATE, state)
        if asked % 20 == 0:
            log(f"{asked} read, {counts['added']} added")
    _write(vault / STATE, state)
    log(", ".join(f"{value} {key}" for key, value in counts.items()))
    return counts


def drop_photo(vault, path):
    """Deletes a removed person's photo, unless another page shows it."""
    if path and not any(path in p.read_text("utf-8") for p in (vault / "notes").rglob("*.typ")):
        (vault / path).unlink(missing_ok=True)


def remove(vault, uid):
    """Deletes a person's page and photo, and keeps only the id so the next import skips them."""
    vault = Path(vault).expanduser()
    state = json.loads((vault / STATE).read_text("utf-8"))
    file = pages(vault).get(uid)
    photos = {state["people"].get(uid, {}).get("photo")}
    if file:
        photos.update(re.findall(r"assets/people/[\w.-]+", file.read_text("utf-8")))
        file.unlink()
    for photo in photos:
        drop_photo(vault, photo)
    state["people"][uid] = {"status": "removed"}
    _write(vault / STATE, state)
    return bool(file)


def _header(source, key):
    match = re.search(rf'"{key}": (\((?:"(?:[^"\\]|\\.)*"(?:, )?)*\)|"(?:[^"\\]|\\.)*")', source.split("\n)\n")[0])
    values = [re.sub(r"\\(.)", r"\1", v) for v in re.findall(r'"((?:[^"\\]|\\.)*)"', match.group(1))] if match else []
    return values if match and match.group(1).startswith("(") else (values or [""])[0]


def people_of(vault, not_asked=False):
    """What the PDF shows of each page: only people who said yes to it. `not_asked` adds those nobody asked yet;
    a no, and any answer this script does not know, stays out either way."""
    people, wanted = [], ("yes", "not asked") if not_asked else ("yes",)
    for uid, file in pages(vault).items():
        source = file.read_text("utf-8")
        body = re.search(r"\n== In their own words\n(.*?)\n#link\([^\n]*\)\[Open in Telegram\]", source, re.S)
        said = _header(source, "publish")  # a list when the app saved the field as one
        said = said if isinstance(said, list) else [said]
        if not body or not said or not all(answer in wanted for answer in said):
            continue
        name = re.sub(r"\\(.)", r"\1", re.search(r'^  title: "((?:[^"\\]|\\.)*)"', source, re.M).group(1))
        photo = _header(source, "pictures").split(",")[0].strip() if _header(source, "pictures") else ""
        people.append({
            "id": uid, "name": name, "text": body.group(1).strip(), "message": _header(source, "intro_link"),
            "photo": photo if photo and (vault / photo).is_file() else "", "city": _header(source, "city"),
            **{key: _header(source, key) or [] for key in ("area", "keywords", "looking_for", "open_to")}})
        shown = _header(source, "publish_fields")
        for field, key, empty in (("introduction", "text", ""), ("pictures", "photo", ""), ("city", "city", ""),
                                  *((k, k, []) for k in ("area", "keywords", "looking_for", "open_to"))):
            if shown and field not in shown:
                people[-1][key] = empty
        people[-1]["area"] = people[-1]["area"] or ["другое"]
    return sorted(people, key=lambda p: p["name"].casefold())


BOOK = r"""#set document(title: TITLE)
#set page(width: 110mm, height: 190mm, margin: (x: 8mm, top: 9mm, bottom: 12mm), numbering: "1")
#set text(size: 9.5pt, lang: "ru", font: (
  // Emoji from one font, or a combined emoji falls apart; the last font has the decorative letters some names use.
  (name: "Apple Color Emoji", covers: regex("[\p{Emoji_Presentation}\p{Extended_Pictographic}\u{200D}\u{FE0F}]")),
  "Helvetica Neue", "Arial", "Noto Sans", "DejaVu Sans", "New Computer Modern Math"))
#set par(leading: 0.6em, spacing: 0.9em)
#show link: set text(fill: rgb("#1f5fa8"))
#show heading.where(level: 1): it => { pagebreak(weak: true); block(below: 1em, text(17pt, it.body)) }
#show heading.where(level: 2): it => text(12pt, it.body)
#let face(name, photo, color) = box(width: 15mm, height: 15mm, radius: 50%, clip: true, fill: color,
  if photo != none { image(photo, width: 15mm, height: 15mm, fit: "cover") }
  else { align(center + horizon, text(14pt, white, weight: "bold", name)) })
#let chips(words) = words.map(w => box(fill: luma(236), inset: (x: 1.6mm, y: 0.9mm), radius: 1.5mm, text(8pt, w))).join(" ")
#let fact(name, value) = block(spacing: 0.7em, text(8.5pt)[#text(luma(90))[#name:] #value])
#let person(id, name, initials, photo, color, facts, words, message, body) = [
  #block(breakable: false, sticky: true, below: 1.1em)[#grid(columns: (15mm, 1fr), gutter: 3.5mm, align: horizon,
    face(initials, photo, color), [#heading(level: 2, name) #label(id)
    #if words.len() > 0 { block(above: 0.6em, par(leading: 0.95em, chips(words))) }])
  #v(0.2em) #for (name, value) in facts { fact(name, value) }
  #text(8.5pt, link(message)[Открыть сообщение в Telegram])]
  #body
  #block(above: 3mm, below: 4mm, line(length: 100%, stroke: 0.4pt + luma(205)))
]
"""


def book(vault, title, not_asked=False):
    """The contact book as one Typst source: contents, people by area, keyword index."""
    people = people_of(vault, not_asked)
    if not people:
        raise SystemExit("Nobody's page says publish: \"yes\", so there is nobody to show. --not-asked adds the people "
                         "nobody asked yet, for a copy you keep to yourself.")
    colors = dict(zip(AREAS, ["#7a4fb5", "#2f6f9f", "#a8453a", "#b5762a", "#3d8a5f", "#8c3f6d", "#c0563f", "#4b6a8a", "#9a5b8f",
                              "#7d6a3a", "#444a55", "#b0563f", "#2d7d7d", "#5f7f2f", "#4f63b0", "#b04a6f", "#6b6b6b"]))
    areas = sorted({a for p in people for a in p["area"]}, key=lambda a: (a == "другое", AREAS.index(a)))
    out = [BOOK.replace("TITLE", _string(title))]

    count = Counter(p["name"].casefold() for p in people)

    def names(some):
        # Two people called the same are told apart by what they do.
        return ", ".join(f"#link(<p{p['id']}>)[{_mark(p['name'])}]" + (
            f" ({_mark(p['keywords'][0])})" if count[p["name"].casefold()] > 1 and p["keywords"] else "") for p in some)

    out.append(f"#v(14mm)\n#text(24pt, weight: \"bold\")[{_mark(title)}]\n\n"
               f"Контакты участников чата, по их собственным рассказам о себе. Людей: {len(people)}.\n\n"
               "Нажмите на раздел или имя, чтобы перейти. Чтобы написать человеку, откройте его сообщение в Telegram.\n\n#v(3mm)")
    for number, area in enumerate(areas):
        number_in = sum(area in p["area"] for p in people)
        out.append(f"#block(spacing: 0.75em)[#link(<a{number}>)[{_mark(area.capitalize() if area[0].islower() else area)}] "
                   f"#h(1fr) {number_in}]")
    out.append("#block(spacing: 0.75em)[#link(<words>)[Ключевые слова]]")
    for number, area in enumerate(areas):
        inside = [p for p in people if area in p["area"]]
        out.append(f"= {_mark(area[0].upper() + area[1:])} <a{number}>\n\n{names(inside)}\n\n#v(2mm) #line(length: 100%) #v(2mm)")
        for p in inside:
            if p["area"][0] != area:
                continue  # printed once, under the first area; the list above links to it
            initials = "".join(w[0] for w in re.findall(r"[^\W\d_]+", p["name"])[:2]).upper() or "•"
            facts = [(label, value) for label, value in (
                ("Области", ", ".join(p["area"]) if len(p["area"]) > 1 else ""), ("Город", p["city"]),
                ("Ищет", ", ".join(p["looking_for"])), ("Готов к", ", ".join(p["open_to"]))) if value]
            pairs = "(" + "".join(f"({_string(a)}, {_string(b)}), " for a, b in facts) + ")"
            photo = _string("/" + p["photo"]) if p["photo"] else "none"
            out.append(f"#person({_string('p' + p['id'])}, {_string(p['name'])}, {_string(initials)}, {photo}, "
                       f"rgb({_string(colors[area])}), {pairs}, {_list(p['keywords'])}, {_string(p['message'])})[\n{p['text']}\n]")
    words = {}
    for p in people:
        for word in p["keywords"]:
            words.setdefault(word, []).append(p)
    out.append("= Ключевые слова <words>\n\nСлова, которые есть хотя бы у двух человек.\n")
    out += [f"*{_mark(word)}*: {names(some)}\n" for word, some in sorted(words.items()) if len(some) > 1]
    return "\n".join(out) + "\n"


def pdf(vault, title=None, not_asked=False):
    """Writes outputs/<title>.pdf in the vault with the `typst` command and returns its path."""
    vault = Path(vault).expanduser()
    title = title or vault.name
    source = vault / "_system/contact-book/book.typ"
    target = vault / "outputs" / (re.sub(r'[<>:"/\\|?*]', "_", title) + ".pdf")
    text = book(vault, title, not_asked)
    target.parent.mkdir(exist_ok=True)
    vault_files.write_text(source, text)
    try:
        subprocess.run(["typst", "compile", "--root", str(vault), str(source), str(target)], check=True)
    finally:
        source.unlink()
    return target


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    one = commands.add_parser("import")
    one.add_argument("export")
    one.add_argument("vault")
    one.add_argument("--limit", type=int)
    one.add_argument("--dry-run", action="store_true")
    three = commands.add_parser("pdf")
    three.add_argument("vault")
    three.add_argument("--title")
    three.add_argument("--not-asked", action="store_true",
                       help="also people who were not asked yet: for yourself, not to share")
    four = commands.add_parser("tags")
    four.add_argument("vault")
    two = commands.add_parser("remove")
    two.add_argument("vault")
    two.add_argument("telegram_id")
    args = parser.parse_args()
    if args.command == "import":
        counts = run(args.export, args.vault, limit=args.limit, dry_run=args.dry_run)
        sys.exit(1 if counts.get("failed") else 0)
    if args.command == "pdf":
        print(pdf(args.vault, args.title, args.not_asked))
        return
    if args.command == "tags":
        print(f"{add_tags(args.vault)} pages got tags")
        return
    print("removed" if remove(args.vault, args.telegram_id) else "no page; the import will skip this person")


if __name__ == "__main__":
    main()
