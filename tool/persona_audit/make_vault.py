#!/usr/bin/env python3
"""A big made-up vault for the test roles: lists, search, calendar and boards behave differently with
a thousand notes than with twenty. Everything is invented, so reviewers may see it.

  uv run --no-project --with pillow python tool/persona_audit/make_vault.py <folder> [--scale 1.0] [--onto]

It starts from the seed vault (test/personas/seed), so its journeys still work, and adds notes, journal days,
people with parents, places, articles, projects with tasks and boards, events, screenshots, recordings and an archive of scans:
about 4,000 files at scale 1. --onto adds it to a made-up vault that is already in the folder (its files stay). The same scale always gives the same vault. Keep the folder out of the
repository; use it as ANTHORUM_SEED_VAULT, with `night.py --group-content`. The marker file .made-up in it tells
explorer.py that the run is not private.
"""
import datetime as dt
import json
import random
import shutil
import sys
from pathlib import Path

SEED = Path(__file__).resolve().parents[2] / "test/personas/seed"
TODAY = dt.date(2026, 12, 23)
FIRST = "Alma Bruno Clara Dario Edda Fabio Greta Hugo Irma Jonas Kaia Leo Mira Nils Olga Pavel Runa Sven Tilda Uwe Vera Wim".split()
LAST = "Ashdown Birkel Corvo Dunmore Elvas Fennick Garrido Holm Ivarsen Junco".split()
THING = "garden harbour staircase lantern kettle bridge orchard bicycle window clock bakery tram river tower library umbrella".split()
VERB = "Repair Draw Measure Paint Move Clean Photograph Describe Order Return Sort Plant".split()
TRAIT = "old small quiet broken green borrowed northern wooden forgotten narrow".split()
SAY = ["The light was low and the street was empty.", "It took longer than planned, but it works now.",
       "Two people asked about it this week.", "The second one is better than the first.",
       "I should compare this with last year.", "Nobody knows who built it.", "Rain all day, so we stayed inside."]
APPS = ["Browser", "Maps", "Reader", "Mail"]


def quote(text):
    return json.dumps(text, ensure_ascii=False)


class Vault:
    def __init__(self, root):
        self.root = root

    def note(self, path, id, title, kind, body, date=None, tags=(), props=None):
        file = self.root / path
        if file.exists():
            return
        head = [f"id: {quote(id)}", f"title: {quote(title)}", f"kind: {quote(kind)}"]
        if date:
            head.append(f"date: {quote(date)}")
        if tags:
            head.append("tags: (" + "".join(f"{quote(t)}, " for t in tags) + ")")
        head.append("properties: (" + ("".join(f"{quote(k)}: {v}, " for k, v in props.items()) if props else ":") + ")")
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text('#import "/_system/tylog.typ" as tylog\n\n#show: tylog.note.with(\n  ' + ",\n  ".join(head)
                        + f",\n)\n\n{body if kind == 'screenshot' else f'= {title}' + chr(10) * 2 + body}\n", encoding="utf-8")


def task(id, text, status, **fields):
    return f"#tylog.task(id: {quote(id)}, text: {quote(text)}, status: {quote(status)}" + "".join(
        f", {k}: {v if k == 'properties' else quote(v)}" for k, v in fields.items()) + ")"


def picture(path, lines, colour):
    from PIL import Image, ImageDraw, ImageFont
    image = Image.new("RGB", (540, 1200), "white")
    draw = ImageDraw.Draw(image)
    draw.rectangle((0, 0, 540, 420), fill=colour)
    for i, line in enumerate(lines):
        draw.text((36, 320 + i * 120), line, fill="white" if i == 0 else "#222", font=ImageFont.load_default(30))
    path.parent.mkdir(parents=True, exist_ok=True)
    image.save(path, quality=60)


def archive(root, v, r, some, say):
    """Collections of scans in every status, as packages/anthorum_core/lib/src/scan_archive.dart keeps them."""
    dump = lambda path, data: path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")  # noqa: E731
    form = [{"key": "plant", "label": "Plant", "kind": "text"}, {"key": "seen_on", "label": "Seen on", "kind": "date"},
            {"key": "height_cm", "label": "Height in cm", "kind": "number"}, {"key": "colours", "label": "Colours", "kind": "list"}]
    pages = root / "assets/scans"
    for slug, name, kind, count in [("garden-tool-loans", "Garden tool loans", "loan-form", 400),
                                    ("plant-cards", "Plant cards", "form", 80), ("old-letters", "Old letters", "paper", 40)]:
        (pages / slug).mkdir(parents=True, exist_ok=True)
        record = {"id": slug, "name": name, "type": kind, "description": "Made-up papers."}
        dump(pages / slug / "collection.json", record | ({"fields": form} if kind == "form" else {}))
        v.note(f"collections/{slug}.typ", f"collection-{slug}", name, "collection", "Made-up papers.",
               props={"collection": quote(slug), "collection_type": quote(kind)})
        for n in some(count):
            created = dt.datetime.combine(TODAY - dt.timedelta(days=r.randint(0, 900)), dt.time(r.randint(8, 19), r.randint(0, 59), r.randint(0, 59)))
            id = f"{created:%Y%m%d-%H%M%S}-{n:04x}"
            folder, status = pages / slug / id, r.choice(["new", "read", "read", "reviewed", "reviewed", "sent"])
            who = f"{r.choice(FIRST)} {r.choice(LAST)}"
            out = created.date() - dt.timedelta(days=r.randint(1, 30))
            fields = {"loan-form": {"out_on": out.isoformat(), "back_on": (out + dt.timedelta(days=r.randint(1, 20))).isoformat() if n % 4 else None,
                                    "name": who, "student_number": f"{r.randint(0, 99999):05}", "course": r.choice(["Garden year 1", "Garden year 2", "Drawing"]),
                                    "lines": [{"qty": r.randint(1, 3), "text": f"{r.choice(TRAIT)} {t}"} for t in r.sample(THING, r.randint(1, 4))]},
                      "form": {"plant": f"{r.choice(TRAIT)} fern", "seen_on": out.isoformat(), "height_cm": r.randint(3, 240),
                               "colours": r.sample(["green", "red", "yellow", "white"], r.randint(1, 3))}, "paper": {}}[kind]
            text = say(4) if kind == "paper" else None
            scan = {"id": id, "collection": slug, "created": created.isoformat(), "status": status,
                    "fields": {} if status == "new" else fields}
            if text and status != "new":
                scan["text"] = text
            if n % 15 == 0:
                scan |= {"skip": "blank page", "status": "new", "fields": {}}
            if scan["status"] in ("reviewed", "sent"):
                changed = r.sample(["name", "course", "lines"], n % 3) if kind == "loan-form" else []
                scan |= {"reviewed_at": f"{TODAY}T09:00:00", "corrections": {"checked": 6 if kind == "loan-form" else 4, "changed": changed}}
            if scan["status"] == "sent":
                scan["sent_at"] = f"{TODAY}T09:30:00"
            colour = r.choice(["#1f4d3a", "#8a4b20", "#234a80"])
            picture(folder / "page.jpg", [name, who, id], colour)
            shutil.copyfile(folder / "page.jpg", folder / "original.jpg")
            dump(folder / "scan.json", scan)
            if scan["status"] != "new":
                dump(folder / "reading.json", {"fields": fields, "text": text, "model": "made-up", "confidence": {"name": 0.6 if n % 3 else 0.95}})
            props = {"part_of": quote(f"collection-{slug}"), "collection": quote(slug), "scan_status": quote(scan["status"])}
            if "skip" in scan:
                props["skip"] = quote(scan["skip"])
            for key, value in scan["fields"].items():
                if value is not None and key != "lines":
                    props[key] = "(" + "".join(f"{quote(x)}, " for x in value) + ")" if isinstance(value, list) else quote(str(value))
            lines = "\n".join(f"- {x['qty']} × {x['text']}" for x in scan["fields"].get("lines", []))
            title = " · ".join([name, *([scan["fields"]["name"]] if "name" in scan["fields"] else []), id])
            v.note(f"scans/{slug}/{id}.typ", f"scan-{id}", title, "scan",
                   f'#image("/assets/scans/{slug}/{id}/page.jpg", width: 100%)\n\n{lines}{scan.get("text", "")}',
                   date=created.date().isoformat(), props=props)


def build(root, scale=1.0):
    r = random.Random(7)
    v = Vault(root)
    shutil.copytree(SEED, root, dirs_exist_ok=True)
    (root / "README.md").unlink(missing_ok=True)
    (root / ".made-up").write_text("made by tool/persona_audit/make_vault.py: nothing here is real\n", encoding="utf-8")

    def some(n):
        return range(1, max(2, round(n * scale)) + 1)

    def day(back=700, ahead=0):
        return TODAY + dt.timedelta(days=r.randint(-back, ahead))

    def say(n):
        return " ".join(r.choice(SAY) for _ in range(n))

    people = []
    for n in some(80):
        name, id = f"{FIRST[n % len(FIRST)]} {LAST[n // len(FIRST) % len(LAST)]}", f"role-person-{n}"
        parents = [quote(p) for p, _ in people[max(0, n - 24):n - 20]][:2]
        v.note(f"notes/{id}.typ", id, name, "person", say(1), props={"parents": f"({', '.join(parents)},)"} if parents else None)
        people.append((id, name))
    for n in some(40):
        kind = ["place", "organization", "equipment", "website"][n % 4]
        v.note(f"notes/role-{kind}-{n}.typ", f"role-{kind}-{n}", f"The {r.choice(TRAIT)} {r.choice(THING)} {n}", kind, say(1))
    notes = []
    for n in some(500):
        id, title = f"role-note-{n}", f"{r.choice(TRAIT).capitalize()} {r.choice(THING)} {n}"
        person, body = r.choice(people), [say(r.randint(1, 6))]
        if notes:
            body.append("See #tylog.ref-note(%s)[%s] and #tylog.ref-note(%s)[%s]." % (
                quote(notes[-1][0]), notes[-1][1], quote(person[0]), person[1]))
        if n % 5 == 0:
            body.append("== List\n\n" + "\n".join(f"- {r.choice(TRAIT)} {t}" for t in r.sample(THING, 5)))
        if n % 6 == 0:
            body.append(task(f"{id}-task", f"{r.choice(VERB)} the {r.choice(THING)} {n}", r.choice(["todo", "todo", "done"]),
                             due=day(60, 60).isoformat()))
        if n % 50 == 0:  # a long page now and then
            body += [f"== Part {i}\n\n{say(12)}" for i in range(1, 25)]
        v.note(f"notes/{id}.typ", id, title, "idea" if n % 12 == 0 else "note", "\n\n".join(body), tags=r.sample(THING, n % 3))
        notes.append((id, title))
    for n in some(365):
        date = (TODAY - dt.timedelta(days=n)).isoformat()
        lines = [f"- {h:02}:{r.randint(0, 59):02} {r.choice(SAY)}" for h in sorted(r.sample(range(7, 23), r.randint(1, 5)))]
        v.note(f"daily/{date[:4]}/{date[5:7]}/{date}.typ", date, date, "daily", "\n".join(lines))
    for n in some(120):
        title = f"How the {r.choice(TRAIT)} {r.choice(THING)} came back, part {n}"
        v.note(f"articles/role-article-{n}.typ", f"role-article-{n}", title, "article", "\n\n".join(say(6) for _ in range(6)),
               date=day().isoformat(), props={"url": quote(f"https://example.org/{n}")})
    for n in some(12):
        id, title, body, earlier = f"role-project-{n}", f"{r.choice(VERB)} the {r.choice(TRAIT)} {r.choice(THING)} {n}", [say(2)], []
        for t in range(1, r.randint(8, 40)):
            start, fields = day(60, 90), {"priority": r.choice(["low", "normal", "normal", "high"]), "project": id}
            if t % 4:
                fields |= {"scheduled": start.isoformat(), "due": (start + dt.timedelta(days=r.randint(1, 14))).isoformat()}
            if earlier and t % 5 == 0:
                fields["properties"] = f'("parent": {quote(r.choice(earlier))})'
            elif t % 5:
                earlier.append(f"{id}-{t}")
            body.append(task(f"{id}-{t}", f"{r.choice(VERB)} the {r.choice(TRAIT)} {r.choice(THING)}",
                             r.choice(["todo", "todo", "doing", "done", "done", "cancelled"]), **fields))
        v.note(f"projects/{id}.typ", id, title, "project", "\n\n".join(body), date=day(200).isoformat())
        board = {"schema": 2, "id": id, "title": title, "layout": "columns", "scope": {"entity": id},
                 "columns": {"field": "status", "values": ["todo", "doing", "done"], "showCancelled": False},
                 "order": {}, "cards": [], "frames": [], "edges": [], "viewport": {"x": 0, "y": 0, "zoom": 1}}
        (root / f"boards/{id}.board.json").write_text(json.dumps(board, indent=2) + "\n", encoding="utf-8")
    for n in some(100):
        date, id = day(120, 120).isoformat(), f"role-event-{n}"
        v.note(f"events/{date[:4]}/{date[5:7]}/{id}.typ", id, f"{r.choice(THING).capitalize()} evening {n}", "event", say(1), date=date,
               props={"start": quote(f"{date}T{r.randint(8, 21):02}:30"), "place": quote(f"The {r.choice(THING)}")})
    for n in some(150):
        date, id = day(300).isoformat(), f"shot-{n:016x}"
        title, folder = f"{r.choice(TRAIT).capitalize()} {r.choice(THING)} page {n}", f"screenshots/{date[:4]}/{date[5:7]}"
        picture(root / f"assets/{folder}/{id}.webp", [title, r.choice(SAY)[:30]], r.choice(["#1f4d3a", "#8a4b20", "#234a80", "#6b2545"]))
        v.note(f"{folder}/{id}.typ", id, title, "screenshot",
               f'#image("/assets/{folder}/{id}.webp", width: 100%)\n\n== Description\n\n{say(1)}\n\n== Text\n\n{title}', date=date,
               props={"status": quote(r.choice(["inbox", "inbox", "kept", "acted", "archived"])), "source_app": quote(r.choice(APPS)),
                      "keywords": "(" + "".join(f"{quote(t)}, " for t in r.sample(THING, 2)) + ")",
                      "captured_at": quote(f"{date}T{r.randint(7, 22):02}:15:00"), "category": quote(r.choice(["recipe", "travel", "event"]))})
    tones = sorted((SEED / "assets/audio").glob("*.m4a"))
    for n in some(30):
        stamp = f"{day(300):%Y%m%d}-{r.randint(7, 22):02}{n % 60:02}00"
        asset = f"assets/audio/{stamp}.m4a"
        shutil.copyfile(tones[n % len(tones)], root / asset)
        v.note(f"notes/audio-{stamp}.typ", f"audio-{stamp}", f"Audio {stamp}", "audio",
               f'#tylog.attachment("/{asset}", kind: "audio")[{stamp}.m4a]\n\n== Comments\n')
    archive(root, v, r, some, say)
    return sum(1 for f in root.rglob("*") if f.is_file())


if __name__ == "__main__":
    target = Path(sys.argv[1]).expanduser().resolve()
    if target.is_relative_to(SEED.parents[2]):
        sys.exit("choose a folder outside the repository")
    if target.exists() and any(target.iterdir()):
        # --onto too: it writes the seed over what is there and marks the folder, so the next run would empty it.
        if not (target / ".made-up").is_file():
            sys.exit(f"{target} exists and is not a made-up vault: choose another folder")
        if "--onto" not in sys.argv:
            shutil.rmtree(target)
    size = float(sys.argv[sys.argv.index("--scale") + 1]) if "--scale" in sys.argv else 1.0
    print(f"{build(target, size)} files in {target}")
