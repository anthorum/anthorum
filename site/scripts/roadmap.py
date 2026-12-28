#!/usr/bin/env python3
"""Build site/data/roadmap.json from the roadmap board and CHANGELOG.md.

Runs before every site build (.github/workflows/site.yml), so the public
roadmap follows the app's roadmap board without hand edits:

- docs/roadmap/anthorum-roadmap-board.typ is the repo copy of the vault's
  "Anthorum roadmap board" note (the board the app shows as a Gantt chart);
- goals listed in site/roadmap-public.toml `show` become cards: a goal
  with a task in the board's Now is in Now, another open goal in Next, a done
  one in Shipped; their dates draw the timeline;
- Later lists the public items from roadmap-public.toml;
- Shipped also lists the newest releases from CHANGELOG.md.
"""
import calendar
import json
import re
import sys
import tomllib
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BOARD = ROOT / "docs/roadmap/anthorum-roadmap-board.typ"
CHANGELOG = ROOT / "CHANGELOG.md"
PUBLIC = ROOT / "site/roadmap-public.toml"
OUT = ROOT / "site/data/roadmap.json"


def plain(md):
    """Markdown cell -> plain text without bold, code or links."""
    md = re.sub(r"\[([^\]]+)\]\([^)]*\)", r"\1", md)
    return re.sub(r"[*`~]", "", md).strip()


TASK = re.compile(r"#tylog\.task\((.*?)\n\)", re.S)


def field(block, name):
    m = re.search(rf'^\s*{name}:\s*"((?:[^"\\]|\\.)*)"', block, re.M)
    return m.group(1).replace('\\"', '"') if m else None


def board_tasks(text):
    """Tasks of the vault's roadmap board note (tylog.task calls)."""
    tasks = {}
    for m in TASK.finditer(text):
        b = m.group(1)
        tid = field(b, "id")
        if not tid:
            continue
        start, due = field(b, "scheduled"), field(b, "due")
        title = re.sub(r"^G\d+\s+", "", field(b, "text") or tid)
        title = re.sub(r"\s*\([^)]*\)\s*$", "", title)
        exit_m = re.search(r'exit:\s*"((?:[^"\\]|\\.)*)"', b)
        tasks[tid] = {"id": tid, "title": title, "status": field(b, "status") or "todo",
                      "start": date.fromisoformat(start) if start else None,
                      "due": date.fromisoformat(due) if due else None,
                      "text": exit_m.group(1).replace('\\"', '"') if exit_m else ""}
    return tasks


def goals_now(text):
    """The goal tags of the open tasks that are being built (tool/roadmap.py, `list_of`)."""
    goals = set()
    for m in TASK.finditer(text):
        b, status = m.group(1), field(m.group(1), "status") or "todo"
        if status == "doing" or status == "todo" and re.search(r'\bcolumn:\s*"now"', b):
            tags = re.search(r"^\s*tags:\s*\((.*?)\)", b, re.M | re.S)
            goals |= set(re.findall(r'"(g\d+)"', tags.group(1))) if tags else set()
    return goals


def releases(text, n):
    out = []
    for m in re.finditer(r"^## (\d+\.\d+\.\d+)(?:\+\d+)?\s*$(.*?)(?=^## |\Z)", text, re.S | re.M):
        version, body = m.group(1), m.group(2)
        added = re.search(r"^### Added\s*$(.*?)(?=^### |\Z)", body, re.S | re.M)
        first = re.search(r"^- (.+)$", added.group(1) if added else body, re.M)
        line = plain(first.group(1)) if first else ""
        line = re.split(r"(?<=\.)\s", line)[0].rstrip(".")
        if len(line) > 110:
            line = line[:107].rsplit(" ", 1)[0] + "..."
        out.append({"title": f"Anthorum {version}", "text": line, "version": version,
                    "link": f"https://github.com/anthorum/anthorum/blob/main/CHANGELOG.md"})
        if len(out) == n:
            break
    return out


def build(today):
    cfg = tomllib.loads(PUBLIC.read_text(encoding="utf-8"))
    board = BOARD.read_text(encoding="utf-8")
    tasks, current = board_tasks(board), goals_now(board)
    now, nxt, done, gantt = [], [], [], []
    for tid in cfg.get("show", []):
        t = tasks.get(tid)
        if not t:
            continue
        if t["status"] != "done":
            t["status"] = "doing" if tid in current else "todo"
        title = cfg.get("titles", {}).get(tid, t["title"])
        when = " - ".join(d.strftime("%-d %b %Y") for d in (t["start"], t["due"]) if d)
        card = {"title": title, "text": cfg.get("texts", {}).get(tid, t["text"]), "version": when}
        if t["status"] == "done":
            done.append(card)
        elif t["status"] == "doing":
            now.append(card)
        else:
            nxt.append(card)
        if t["start"] and t["due"]:
            gantt.append({"title": title, "start": t["start"].isoformat(), "due": t["due"].isoformat(),
                          "status": t["status"]})
    later = [{"title": t} for t in cfg.get("later", [])]
    shipped = done + releases(CHANGELOG.read_text(encoding="utf-8"), cfg.get("releases", 6))
    return {"updated": today.isoformat(), "gantt": timeline(gantt, today), "columns": [
        {"name": "Now", "cards": now},
        {"name": "Next", "cards": nxt},
        {"name": "Later", "cards": later},
        {"name": "Shipped", "note": "Recent releases", "cards": shipped},
    ]}


def timeline(bars, today):
    """Bars as percentages of the span from the first start to the last due."""
    if not bars:
        return None
    lo = min(date.fromisoformat(b["start"]) for b in bars).replace(day=1)
    hi = max(date.fromisoformat(b["due"]) for b in bars)
    hi = date(hi.year, hi.month, calendar.monthrange(hi.year, hi.month)[1])
    span = (hi - lo).days + 1

    def pct(d):
        return round(100 * (d - lo).days / span, 2)

    months, d = [], lo
    while d <= hi:
        months.append({"label": d.strftime("%b"), "left": pct(d)})
        d = date(d.year + (d.month == 12), d.month % 12 + 1, 1)
    for b in bars:
        s, e = date.fromisoformat(b["start"]), date.fromisoformat(b["due"])
        b["left"], b["width"] = pct(s), round(100 * ((e - s).days + 1) / span, 2)
        b["dates"] = f'{s.strftime("%-d %b")} - {e.strftime("%-d %b")}'
    today_pct = pct(today) if lo <= today <= hi else None
    return {"months": months, "bars": bars, "today": today_pct}


def main():
    today = date.fromisoformat(sys.argv[1]) if len(sys.argv) > 1 else date.today()
    data = build(today)
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(data, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
    print("roadmap:", {c["name"]: len(c["cards"]) for c in data["columns"]})


if __name__ == "__main__":
    main()
