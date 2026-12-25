#!/usr/bin/env python3
"""RSS and Atom feeds as notes in a vault of their own; an item you accept in Anthorum is copied into your notes.

    python3 tool/feeds_worker.py add FEEDS URL [--name NAME] [--tag TAG]... [--waiting N]
    python3 tool/feeds_worker.py import FEEDS subscriptions.opml
    python3 tool/feeds_worker.py run FEEDS [--notes VAULT]
    python3 tool/feeds_worker.py keep FEEDS ITEM_OR_LINK
    python3 tool/feeds_worker.py list FEEDS

FEEDS is a folder this script makes and owns; connect it in Anthorum with Settings > Extensions > News desk > Add bot vault.
VAULT is your own vault: `run` only ever adds new pages there, one per accepted item. Run it from a timer; each feed
has its own next time, so a run with nothing due makes no request. Contract: docs/modules/workers/feeds.md.
"""
import argparse
import hashlib
import html
import json
import re
import sys
import xml.etree.ElementTree as ET
import zlib
from datetime import datetime, timedelta, timezone
from email.utils import parsedate_to_datetime
from html.parser import HTMLParser
from http.client import HTTPException
from pathlib import Path
from urllib.error import HTTPError
from urllib.parse import urljoin, urlsplit
from urllib.request import Request, urlopen

import vault_files
from typst_text import breaks, mark, string, strings

OWNER = "feeds"
MANIFEST = "bot-vault.json"
CONFIG = "feeds.json"
STATE = ".anthorum/feeds-state.json"  # sync leaves .anthorum alone: only this machine needs it
OUTBOX = "outbox/decisions.jsonl"

INTERVAL = 60  # minutes between two requests to one feed
LONGEST = 24 * 60  # the longest wait a server or a failure can ask for
WAITING = 5  # items of one feed that wait for a decision
KEEP_DAYS = 30  # then an item nobody kept is deleted
FIRST = 10  # items taken from a feed seen for the first time
MOST_BYTES = 10_000_000
MOST_TEXT = 20_000

ATOM = "{http://www.w3.org/2005/Atom}"
RSS1 = "{http://purl.org/rss/1.0/}"
DC = "{http://purl.org/dc/elements/1.1/}"
CONTENT = "{http://purl.org/rss/1.0/modules/content/}"
BLOCKS = {"p", "div", "section", "article", "header", "footer", "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "li",
          "blockquote", "pre", "table", "tr", "figure", "figcaption", "hr"}
HIDDEN = {"script", "style", "template"}


# Reading a feed

class _Text(HTMLParser):
    def __init__(self):
        super().__init__()
        self.out, self.hidden = [], 0

    def handle_starttag(self, tag, attrs):
        tag = tag.split(":")[-1]
        if tag in HIDDEN:
            self.hidden += 1
        elif tag == "br":
            self.out.append("\n")
        elif tag in BLOCKS:
            self.out.append("\n\n• " if tag == "li" else "\n\n")

    def handle_startendtag(self, tag, attrs):
        if tag.split(":")[-1] not in HIDDEN:
            self.handle_starttag(tag, attrs)

    def handle_endtag(self, tag):
        tag = tag.split(":")[-1]
        if tag in HIDDEN:
            self.hidden = max(0, self.hidden - 1)
        elif tag in BLOCKS:
            self.out.append("\n\n")

    def handle_data(self, data):
        if not self.hidden:
            # A line break in the source is a space; only tags break lines.
            self.out.append(re.sub(r"\s+", " ", data))


def plain(markup):
    """HTML as plain text: paragraphs apart, scripts and pictures left out."""
    parser = _Text()
    parser.feed(markup)
    parser.close()
    lines = [" ".join(line.split()) for line in "".join(parser.out).split("\n")]
    return re.sub(r"\n{3,}", "\n\n", "\n".join(lines)).strip()


def _line(text):
    """One line without control characters, for a title or a property."""
    return " ".join(re.sub(r"[\x00-\x1f\x7f-\x9f\u2028\u2029]", " ", text or "").split())


def _when(text):
    text = (text or "").strip()
    try:
        found = parsedate_to_datetime(text)
    except (TypeError, ValueError, IndexError):
        try:
            found = datetime.fromisoformat(re.sub(r"[Zz]$", "+00:00", text))
        except ValueError:
            return None
    try:
        found = (found if found.tzinfo else found.replace(tzinfo=timezone.utc)).astimezone(timezone.utc)
        return found if found.year >= 1900 else None  # "no date" is often written as year 1
    except OverflowError:
        return None


def _web(base, link):
    """An absolute http(s) address, or ""."""
    try:
        link = urljoin(base, (link or "").strip())
        return link if urlsplit(link).scheme in ("http", "https") and not re.search(r"[\s\x00-\x1f]", link) else ""
    except ValueError:
        return ""


def _first(element, *tags):
    for tag in tags:
        found = element.find(tag)
        if found is not None and (found.text or "").strip():
            return found.text.strip()
    return ""


def _atom_text(element):
    if element is None:
        return ""
    if element.get("type") == "xhtml":
        return plain(ET.tostring(element, encoding="unicode"))
    text = element.text or ""
    return plain(text) if element.get("type") in ("html", "text/html") else text.strip()


def _atom_link(element):
    links = element.findall(f"{ATOM}link")
    return next((link.get("href") for link in links if link.get("rel", "alternate") == "alternate"), "")


def parse(data, url):
    """RSS 0.9x, 1.0, 2.0 or Atom -> {"title", "website", "entries"}; ValueError when it is none of them."""
    if b"<!ENTITY" in data:
        raise ValueError("the feed declares entities")
    try:
        root = ET.fromstring(data.lstrip())
    except ET.ParseError as error:
        raise ValueError(f"not valid XML: {error}") from None
    entries = []
    if root.tag == f"{ATOM}feed":
        head, title, website = root, _atom_text(root.find(f"{ATOM}title")), _atom_link(root)
        for entry in root.findall(f"{ATOM}entry"):
            entries.append({
                "key": _first(entry, f"{ATOM}id"), "link": _atom_link(entry),
                "title": _atom_text(entry.find(f"{ATOM}title")),
                "author": _first(entry, f"{ATOM}author/{ATOM}name"),
                "published": _when(_first(entry, f"{ATOM}published", f"{ATOM}updated")),
                "text": _atom_text(entry.find(f"{ATOM}content")) or _atom_text(entry.find(f"{ATOM}summary"))})
    else:
        old = root.tag.endswith("}RDF")
        head = root.find(f"{RSS1}channel" if old else "channel")
        if head is None:
            raise ValueError("not an RSS or Atom feed")
        ns = RSS1 if old else ""
        title, website = html.unescape(_first(head, f"{ns}title")), _first(head, f"{ns}link")
        for item in (root if old else head).findall(f"{ns}item"):
            guid = item.find("guid")
            key = _first(item, "guid")
            address = key if guid is not None and guid.get("isPermaLink", "true") == "true" else ""
            entries.append({
                "key": key, "link": _first(item, f"{ns}link") or (address if "://" in address else ""),
                "title": html.unescape(_first(item, f"{ns}title")),
                "author": _first(item, f"{DC}creator", "author"),
                "published": _when(_first(item, "pubDate", f"{DC}date")),
                "text": plain(_first(item, f"{CONTENT}encoded", f"{ns}description"))})
    found = []
    for entry in entries:
        entry["link"] = _web(url, entry["link"]) if entry["link"] else ""
        entry["key"] = entry["key"] or entry["link"]
        if not entry["key"]:
            continue  # nothing to know it by on the next run
        text = re.sub(r"[^\S\n]", " ", re.sub(r"[\x00-\x08\x0b-\x1f\x7f-\x9f]", "", entry["text"]))
        entry["text"] = text if len(text) <= MOST_TEXT else text[:MOST_TEXT].rstrip() + " …"
        entry["title"] = _line(entry["title"]) or _line(text)[:80] or _line(entry["key"])
        entry["author"] = _line(entry["author"])
        found.append(entry)
    return {"title": _line(title) or urlsplit(url).hostname, "website": _web(url, website) if website else "",
            "entries": found}


def http_get(url, headers):
    """(status, headers with lower-case names, body). A refusal is an answer; no connection raises OSError."""
    request = Request(url, headers={"User-Agent": "feeds-worker/1", "Accept-Encoding": "gzip",
                                    "Accept": "application/atom+xml, application/rss+xml, application/xml, text/xml, */*;q=0.5",
                                    **headers})
    try:
        response = urlopen(request, timeout=30)
    except HTTPError as error:
        response = error
    except HTTPException as error:
        raise OSError(f"not a web answer: {error}") from None
    with response:
        try:
            body = response.read(MOST_BYTES + 1) if response.status == 200 else b""
        except HTTPException as error:
            raise OSError(f"the answer broke off: {error}") from None
        answer = {key.lower(): value for key, value in response.headers.items()}
    if answer.get("content-encoding", "").lower() == "gzip":
        try:
            body = zlib.decompressobj(31).decompress(body, MOST_BYTES + 1)
        except zlib.error as error:
            raise OSError(f"broken gzip: {error}") from None
    if len(body) > MOST_BYTES:
        raise OSError("the feed is over 10 MB")
    return response.status, answer, body


# The feeds vault

_write = vault_files.write_text


def _json(path, data):
    vault_files.write_json(path, data, indent=1)


def _checked(feeds):
    """Refuses a folder that is not this worker's own."""
    try:
        manifest = json.loads((feeds / MANIFEST).read_text("utf-8"))
    except (OSError, ValueError):
        manifest = None
    if not isinstance(manifest, dict) or manifest.get("schema") != 1 or manifest.get("bot") != OWNER:
        raise SystemExit(f"{feeds} is not a feeds vault")


def config_of(feeds):
    _checked(feeds)
    config = json.loads((feeds / CONFIG).read_text("utf-8"))
    if config.get("schema") != 1:
        raise SystemExit(f"{CONFIG} needs a newer feeds worker")
    return config


def _address(url):
    try:
        return urlsplit(url).scheme in ("http", "https") and bool(urlsplit(url).hostname)
    except ValueError:  # "http://[broken"
        return False


def add(feeds, url, name=None, tags=(), waiting=None):
    """Adds a feed, and makes the vault on the first one; False when the feed is there already."""
    if not _address(url):
        raise SystemExit(f"Not a web address: {url}")
    if not (feeds / MANIFEST).exists():
        if feeds.exists() and any(p.name != ".DS_Store" for p in feeds.iterdir()):
            raise SystemExit(f"{feeds} is not empty: give the feeds their own folder")
        _json(feeds / CONFIG, {"schema": 1, "feeds": []})
        _json(feeds / MANIFEST, {"schema": 1, "bot": OWNER})
    config = config_of(feeds)
    if any(feed["url"] == url for feed in config["feeds"]):
        return False
    config["feeds"].append({"url": url, **({"name": name} if name else {}), **({"tags": list(tags)} if tags else {}),
                            **({"waiting": waiting} if waiting is not None else {})})
    _json(feeds / CONFIG, config)
    return True


def import_opml(feeds, file):
    """Adds every feed of an OPML file; the folders it is in become its tags. An entry that is no web address
    is named and left out."""
    added = 0

    def walk(element, tags):
        nonlocal added
        for outline in element.findall("outline"):
            name = _line(outline.get("text") or outline.get("title"))
            if url := (outline.get("xmlUrl") or "").strip():
                if _address(url):
                    added += add(feeds, url, name, tags)
                else:
                    print(f"left out, not a web address: {url}", file=sys.stderr)
            else:
                walk(outline, [*tags, name] if name else tags)

    walk(ET.fromstring(Path(file).read_bytes().lstrip()).find("body"), [])
    return added


def _sha(text):
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def _header(id, title, kind, date, tags, properties, helper="tylog"):
    fields = "".join(f"{string(key)}: {strings(value) if isinstance(value, list) else string(value)}, "
                     for key, value in properties if value)
    return (f'#import "/_system/{helper}.typ" as {helper}\n\n#show: {helper}.note.with(\n  id: {string(id)},\n'
            f"  title: {string(title)},\n  kind: {string(kind)},\n  date: {string(date) if date else 'none'},\n"
            f"  tags: {strings(tags)},\n  aliases: (),\n  project: none,\n  properties: ({fields or ':'}),\n)\n\n")


def item_note(entry, feed, source, now):
    published = min(entry["published"] or now, now)
    properties = [("owner", OWNER), ("status", "waiting"), ("feed", f"[[{source['id']}|{source['title']}]]"),
                  ("link", entry["link"]), ("author", entry["author"]), ("published", _iso(published)), ("fetched_at", _iso(now))]
    body = "\n\n".join(breaks(mark(part)) for part in entry["text"].split("\n\n") if part.strip())
    link = f"#link({string(entry['link'])})[Open the original]\n" if entry["link"] else ""
    return _header(item_id(entry), entry["title"], "feed-item", _iso(published)[:10],
                   feed.get("tags", []), properties) + (body + "\n\n" if body else "") + link


def item_id(entry):
    return "item-" + _sha(entry["link"] or entry["key"])


def _iso(moment):
    return moment.strftime("%Y-%m-%dT%H:%M:%SZ")


STRING = r'"(?:[^"\\]|\\.)*"'


def _field(source, name):
    """A string of a note this worker wrote, still quoted and escaped; None when it has none."""
    found = re.search(rf'(?:^  {name}: |[( ]"{name}": )({STRING})', source.split("\n)\n")[0], re.M)
    return found and found.group(1)


def _value(source, name):
    return re.sub(r"\\(.)", r"\1", (_field(source, name) or '""')[1:-1])


def _set(source, status, **more):
    """`source` with another status; a quote in a title or text is escaped, so only the header can match."""
    extra = "".join(f', "{key}": {string(value)}' for key, value in more.items())
    return re.sub(r'(?<!\\)"status": "\w+"', lambda _: f'"status": "{status}"{extra}', source, count=1)


def _items(feeds, folder):
    return sorted((feeds / folder).glob("item-*.typ"))


# Decisions

def decisions(feeds):
    """Item -> its first decision. A line that is not complete yet is read on a later run."""
    try:
        lines = (feeds / OUTBOX).read_bytes().split(b"\n")[:-1]
    except FileNotFoundError:
        return {}
    first = {}
    for line in lines:
        try:
            row = json.loads(line)
        except ValueError:
            continue
        if (isinstance(row, dict) and row.get("schema") == 1 and row.get("action") in ("accepted", "rejected", "dismissed")
                and all(isinstance(row.get(key), str) and row[key] for key in ("id", "at", "item_id"))
                and re.fullmatch(r"item-[0-9a-f]{64}", row["item_id"])):
            first.setdefault(row["item_id"], row)
    return first


def keep(feeds, item, **more):
    """Marks an item as kept and moves it out of the waiting ones; False when there is no such item."""
    for folder in ("items", "older"):
        file = feeds / folder / f"{item}.typ"
        if file.is_file():
            source = file.read_text("utf-8")
            if _value(source, "status") != "kept":
                source = _set(source, "kept", **more)
            _write(feeds / "older" / file.name, source)
            if folder == "items":
                file.unlink()
            return True
    return False


def apply_decisions(feeds):
    kept = dropped = 0
    for item, row in decisions(feeds).items():
        if row["action"] == "accepted":
            waiting = [f for f in (feeds / "items" / f"{item}.typ", feeds / "older" / f"{item}.typ") if f.is_file()]
            if waiting and _value(waiting[0].read_text("utf-8"), "status") != "kept":
                kept += keep(feeds, item, decision_id=row["id"], decided_at=row["at"])
        else:
            for folder in ("items", "older"):
                file = feeds / folder / f"{item}.typ"
                if file.is_file() and _value(file.read_text("utf-8"), "status") != "kept":
                    file.unlink()
                    dropped += 1
    return kept, dropped


def copy_kept(feeds, vault, now):
    """Writes a page in the user's own notes for each kept item that has none yet. The page is theirs from then on."""
    todo = [(file, source) for file in _items(feeds, "older")
            if _value(source := file.read_text("utf-8"), "status") == "kept" and not _field(source, "kept_as")]
    if not todo:
        return 0
    if not (vault / "notes").is_dir():
        raise SystemExit(f"{vault} has no notes folder: give --notes your own vault")
    try:
        setting = json.loads((vault / "_system/settings/helper.json").read_text("utf-8"))
    except (OSError, ValueError):
        setting = None
    helper = "anthorum" if isinstance(setting, dict) and setting.get("name") == "anthorum" else "tylog"
    # A run that stopped between the page and the mark left the page: do not write it twice.
    there = {found.group(1) for file in (vault / "notes").rglob("*.typ")
             if (found := re.search(r'^  id: "(kept-[0-9a-f]{16})"', file.read_text("utf-8", "replace"), re.M))}
    written = 0
    for file, source in todo:
        id = f"kept-{file.stem[5:21]}"
        if id not in there:
            title = _value(source, "title")
            tags = re.search(r"^  tags: (.*),$", source, re.M).group(1)
            feed = re.sub(r"^\[\[[^|]*\||\]\]$", "", _value(source, "feed"))
            note = _header(id, title, "note", _iso(now)[:10], [], [
                ("link", _value(source, "link")), ("source", feed), ("author", _value(source, "author")),
                ("published", _value(source, "published"))], helper).replace("  tags: (),", f"  tags: {tags},", 1)
            _new_file(vault / "notes", title, note + source.split("\n)\n\n", 1)[1])
            written += 1
        _write(file, _set(source, "kept", kept_as=id))
    return written


def _new_file(folder, title, text):
    stem = re.sub(r'[\x00-\x1f<>:"/\\|?*]', "_", title).strip(". ")[:80]
    # A file name holds 255 bytes: 80 emoji are more.
    stem = stem.encode("utf-8")[:200].decode("utf-8", "ignore").strip(". ") or "Kept"
    number = 1
    while True:
        try:
            with open(folder / f"{stem}{f' {number}' if number > 1 else ''}.typ", "xb") as file:
                file.write(text.encode("utf-8"))
            return
        except FileExistsError:
            number += 1


# One run

def _wait(headers, interval, now):
    """Minutes until the next request: the feed's own interval, or longer when the server asks for it."""
    age = re.search(r"max-age=(\d+)", headers.get("cache-control", ""))
    after = headers.get("retry-after", "").strip()
    asked = int(after) / 60 if after.isascii() and after.isdigit() else 0
    if after and not asked and (until := _when(after)):
        asked = (until - now).total_seconds() / 60
    return min(LONGEST, max(interval, int(age.group(1)) / 60 if age else 0, asked))


def fetch(feeds, feed, state, now, get, decided):
    """Asks one feed and writes its new items; returns how many. Raises OSError or ValueError when it fails."""
    url, interval = feed["url"], max(15, feed.get("interval", INTERVAL))
    headers = {name: state[key] for name, key in (("If-None-Match", "etag"), ("If-Modified-Since", "modified")) if state.get(key)}
    status, answer, body = get(url, headers)
    wait = _wait(answer, interval, now)
    if status == 304:
        state.update(failures=0, next=_iso(now + timedelta(minutes=wait)))
        return 0
    if status != 200:
        state["next"] = _iso(now + timedelta(minutes=wait))
        if status == 410:
            state["gone"] = True
        raise OSError("the feed is gone (410), not asked again" if status == 410 else f"HTTP {status}")
    parsed = parse(body, url)
    # The first title stays: a feed that renames itself must not become a second source.
    title = _line(feed.get("name")) or state.get("title") or parsed["title"]
    source = {"id": "source-" + _sha(title), "title": re.sub(r"[\[\]|]", " ", title)}
    page = feeds / "entities" / f"{source['id']}.typ"
    if not page.exists():
        _write(page, _header(source["id"], title, "website", None, feed.get("tags", []),
                             [("owner", OWNER), ("website", parsed["website"])]))
    known = "seen" in state
    seen = set(state.get("seen", []))
    entries = sorted(parsed["entries"], key=lambda e: e["published"] or now, reverse=True)
    fresh = {}
    for entry in entries:
        id = item_id(entry)
        if (_sha(entry["key"])[:16] not in seen and id not in decided
                and not any((feeds / folder / f"{id}.typ").exists() for folder in ("items", "older"))):
            fresh.setdefault(id, entry)
    chosen = list(fresh.items())[:None if known else FIRST]
    for id, entry in chosen:
        _write(feeds / "items" / f"{id}.typ", item_note(entry, feed, source, now))
    # Only now: a run that stops half way finds the rest again.
    keys = [_sha(entry["key"])[:16] for entry in entries]
    state["seen"] = (keys + [k for k in state.get("seen", []) if k not in set(keys)])[:max(1000, 2 * len(keys))]
    state.update(failures=0, source=source["id"], title=title, next=_iso(now + timedelta(minutes=wait)),
                 etag=answer.get("etag", ""), modified=answer.get("last-modified", ""))
    return len(chosen)


def tidy(feeds, config, states, now):
    """Leaves each feed's newest items waiting, moves the others to older/ and deletes what nobody kept in time."""
    room = {states[f["url"]]["source"]: f.get("waiting", WAITING) for f in config["feeds"]
            if states.get(f["url"], {}).get("source")}
    waiting = [(_value(source, "published"), file, source) for file in _items(feeds, "items")
               for source in [file.read_text("utf-8")]]
    for _, file, source in sorted(waiting, key=lambda row: (row[0], row[1].name), reverse=True):
        feed = _value(source, "feed")[2:].split("|")[0]
        if room.get(feed, 0) > 0:
            room[feed] -= 1
        else:
            _write(feeds / "older" / file.name, _set(source, "older"))
            file.unlink()
    days = config.get("keep_days", KEEP_DAYS)
    oldest = _iso(now - timedelta(days=days))
    for file in _items(feeds, "older") if days else []:
        source = file.read_text("utf-8")
        if _value(source, "status") != "kept" and _value(source, "fetched_at") < oldest:
            file.unlink()


def state_of(feeds):
    try:
        state = json.loads((feeds / STATE).read_text("utf-8"))
        return state if state.get("schema") == 1 else {"schema": 1, "feeds": {}}
    except (OSError, ValueError, AttributeError):
        return {"schema": 1, "feeds": {}}


def run(feeds, notes=None, *, get=http_get, now=None, log=print):
    now = now or datetime.now(timezone.utc)
    config, state = config_of(feeds), state_of(feeds)
    counts = {"new": 0, "failed": 0}
    counts["kept"], counts["dropped"] = apply_decisions(feeds)
    counts["copied"] = copy_kept(feeds, notes, now) if notes else 0
    decided, states = decisions(feeds), state["feeds"]
    for feed in config["feeds"]:
        one = states.setdefault(feed["url"], {})
        # A time further off than any wait was written by a clock that ran ahead.
        if one.get("gone") or _iso(now) < one.get("next", "") <= _iso(now + timedelta(minutes=LONGEST)):
            continue
        # The address can hold a private key: only the host is printed.
        name = feed.get("name") or urlsplit(feed["url"]).hostname
        try:
            counts["new"] += fetch(feeds, feed, one, now, get, decided)
            one.pop("error", None)
        except Exception as error:  # one broken feed (an unknown encoding, say) must not stop the run
            counts["failed"] += 1
            one["failures"] = one.get("failures", 0) + 1
            one["error"] = str(error)[:200]
            later = min(LONGEST, max(15, feed.get("interval", INTERVAL)) * 2 ** min(one["failures"] - 1, 10))
            # A longer wait the server asked for stays.
            asked = one.get("next", "") if one.get("next", "") <= _iso(now + timedelta(minutes=LONGEST)) else ""
            one["next"] = max(asked, _iso(now + timedelta(minutes=later)))
            log(f"{name}: {one['error']}")
        _json(feeds / STATE, state)
    tidy(feeds, config, states, now)
    log(", ".join(f"{value} {key}" for key, value in counts.items()))
    return counts


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("add", "import", "run", "keep", "list"):
        commands.add_parser(name).add_argument("feeds", type=lambda path: Path(path).expanduser())
    choice = commands.choices
    choice["add"].add_argument("url")
    choice["add"].add_argument("--name")
    choice["add"].add_argument("--tag", action="append", default=[])
    choice["add"].add_argument("--waiting", type=int, help="items that wait for a decision (default 5; 0: search only)")
    choice["import"].add_argument("file", type=lambda path: Path(path).expanduser())
    choice["run"].add_argument("--notes", type=lambda path: Path(path).expanduser())
    choice["keep"].add_argument("item")
    args = parser.parse_args()
    if args.command == "add":
        print("added" if add(args.feeds, args.url, args.name, args.tag, args.waiting) else "already there")
    elif args.command == "import":
        print(f"{import_opml(args.feeds, args.file)} feeds added")
    elif args.command == "run":
        run(args.feeds, args.notes)
    elif args.command == "keep":
        _checked(args.feeds)
        item = args.item if re.fullmatch(r"item-[0-9a-f]{64}", args.item) else "item-" + _sha(args.item)
        if not keep(args.feeds, item, decided_at=_iso(datetime.now(timezone.utc))):
            sys.exit("No such item")
        print("kept; the next run with --notes copies it into your notes")
    else:
        states = state_of(args.feeds)["feeds"]
        for feed in config_of(args.feeds)["feeds"]:
            one = states.get(feed["url"], {})
            print(f"{feed.get('name') or urlsplit(feed['url']).hostname}: "
                  f"{one.get('error') or 'ok'}, next {'never' if one.get('gone') else one.get('next', 'now')}")


if __name__ == "__main__":
    main()
