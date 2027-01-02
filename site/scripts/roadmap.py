#!/usr/bin/env python3
"""Write what the website shows of the plan and of the releases.

Runs before every site build (.github/workflows/site.yml), so nobody types a
state by hand:

- Now and Next are the tasks that stand in Now and Next on the roadmap board,
  docs/roadmap/anthorum-roadmap-board.typ (the repo copy of the vault's board);
- Later is each public goal with open tasks, and how many of them are done;
- Shipped is the goals that are done and the newest releases on GitHub;
- each release whose notes start with "In short:" gets a blog post.

site/roadmap-public.toml says which goals are public and gives a task or goal
friendlier words. It holds no state.
"""
import json
import os
import re
import sys
import tomllib
import urllib.request
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BOARD = ROOT / "docs/roadmap/anthorum-roadmap-board.typ"
PUBLIC = ROOT / "site/roadmap-public.toml"
OUT = ROOT / "site/data/roadmap.json"
BLOG = ROOT / "site/release-posts"  # site/hugo.toml shows it as part of the blog
RELEASES = "https://api.github.com/repos/anthorum/anthorum/releases?per_page=50"

TASK = re.compile(r"#tylog\.task\((.*?)\n\)", re.S)
GOAL = re.compile(r"g\d+")


def field(block, name):
    m = re.search(rf'\b{name}:\s*"((?:[^"\\]|\\.)*)"', block)
    return m.group(1).replace('\\"', '"') if m else ""


def board_tasks(text):
    """The tasks and goals of the board, in its order."""
    tasks = []
    for m in TASK.finditer(text):
        b = m.group(1)
        tags = re.search(r"^\s*tags:\s*\((.*?)\)", b, re.M | re.S)
        tasks.append({"id": field(b, "id"), "title": field(b, "text"),
                      "status": field(b, "status") or "todo", "list": field(b, "column"),
                      "left": field(b, "left"),
                      "tags": re.findall(r'"([^"]+)"', tags.group(1)) if tags else []})
    return [t for t in tasks if t["id"]]


def words(title):
    """A task's title for a visitor: no brackets, no cut-off end, and a vault is a box."""
    title = title.split(" (")[0]
    if title.endswith("..."):  # the copy cuts long titles: end at the last whole part
        title = re.sub(r"[,;:.][^,;:.]*$", "", title[:-3]) or title
    title = re.sub(r"\bvault", "box", title)
    return title[:1].upper() + title[1:]


def state(task):
    if task["left"].startswith("built"):
        return "Built, being tested"
    return "Partly built" if task["left"].startswith("partly built") else ""


def is_public(task, cfg):
    """Tasks of a public goal, and tasks of no goal unless their section is hidden."""
    if "private" in task["tags"] or GOAL.fullmatch(task["id"]):
        return False
    goals = [t for t in task["tags"] if GOAL.fullmatch(t)]
    if goals:
        return any(g in cfg["show"] for g in goals)
    return task["id"].split(".")[0] not in cfg.get("hide", [])


def section(body, name):
    m = re.search(rf"^### {name}\s*$(.*?)(?=^#|\Z)", body, re.S | re.M)
    return re.findall(r"^- (.+)$", m.group(1), re.M) if m else []


def releases(raw):
    """The published releases, newest first, without the drafts and the files of a build."""
    out = []
    for r in raw:
        m = re.match(r"v(\d+\.\d+\.\d+)", r["tag_name"])
        if not m or r["draft"] or r["prerelease"]:
            continue
        body = (r["body"] or "").replace("\r", "").replace("{{", "{ {")  # Hugo runs {{< >}} in a post
        short = re.search(r"^In short: (.+)$", body, re.M)
        after = re.search(r"^After the update: (.+)$", body, re.M)
        short = short.group(1) if short else ""
        out.append({"version": m.group(1), "date": r["published_at"], "url": r["html_url"],
                    "short": short[:1].upper() + short[1:],
                    "after": after.group(1) if after else "",
                    "added": [first_sentence(a) for a in section(body, "Added")],
                    "changed": [first_sentence(a) for a in section(body, "(?:Changed|Fixed)")]})
    return sorted(out, key=lambda r: r["date"], reverse=True)


def first_sentence(text):
    return re.split(r"(?<=[.!?])\s", text)[0]


def plain(md):
    return re.sub(r"[*`]", "", re.sub(r"\[([^\]]+)\]\([^)]*\)", r"\1", md))


def post(release):
    """The blog post of a release: its own words, short, with a link to the whole list."""
    lines = ["---", f'title: "Anthorum {release["version"]}"', f'date: {release["date"]}',
             f'description: {json.dumps(plain(first_sentence(release["short"])), ensure_ascii=False)}',
             "---", "", release["short"], ""]
    if release["added"]:
        lines += ["## New in this version", ""] + [f"- {a}" for a in release["added"][:6]] + [""]
    if release["after"]:
        after = release["after"]
        lines += ["## After the update", "", after[:1].upper() + after[1:], ""]
    return "\n".join(lines + [f'[Download and the full list of changes]({release["url"]})', ""])


def build(board, cfg, shipped, today):
    tasks = board_tasks(board)
    titles, texts = cfg.get("titles", {}), cfg.get("texts", {})
    lists, later, done = {"now": [], "next": []}, [], []
    for t in tasks:
        if t["status"] in ("done", "cancelled") or not is_public(t, cfg):
            continue
        name = "now" if t["status"] == "doing" else t["list"]
        if name in lists:
            lists[name].append({"title": titles.get(t["id"]) or words(t["title"]), "version": state(t)})
    goals = {t["id"]: t for t in tasks}
    for goal in cfg["show"]:
        if goal not in goals:
            continue
        of = [t["status"] for t in tasks if goal in t["tags"] and t["status"] != "cancelled"]
        ended, card = of.count("done"), {"title": titles[goal], "text": texts[goal]}
        if goals[goal]["status"] == "done":
            done.append(card)
        elif len(of) > ended:
            later.append(card | {"done": ended, "all": len(of), "percent": round(100 * ended / len(of))})
    for r in shipped[:cfg["releases"]]:
        text = plain(first_sentence(r["short"] or (r["added"] + r["changed"] + [""])[0]))
        done.append({"title": f'Anthorum {r["version"]}', "text": text, "version": day(r["date"][:10]),
                     "link": f'blog/release-{r["version"]}/' if r["short"] else r["url"]})
    return {"updated": day(today), "columns": [
        {"name": "Now", "cards": lists["now"]},
        {"name": "Next", "cards": lists["next"]},
        {"name": "Later", "note": "Goals, and how far each one is", "cards": later},
        {"name": "Shipped", "note": "Recent releases", "cards": done},
    ]}


def day(iso):
    d = date.fromisoformat(iso)
    return f"{d.day} {d:%b %Y}"


def fetch():
    """The releases from GitHub. Without an answer the build fails and the site stays as it is."""
    request = urllib.request.Request(RELEASES, headers={"User-Agent": "anthorum-site"})
    if os.environ.get("GITHUB_TOKEN"):
        request.add_header("Authorization", f'Bearer {os.environ["GITHUB_TOKEN"]}')
    with urllib.request.urlopen(request, timeout=30) as answer:
        return json.load(answer)


def main():
    shipped = releases(fetch())
    if not shipped:
        sys.exit("no releases: the site is not built")
    data = build(BOARD.read_text(encoding="utf-8"), tomllib.loads(PUBLIC.read_text(encoding="utf-8")),
                 shipped, date.today().isoformat())
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(data, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
    BLOG.mkdir(exist_ok=True)
    for old in BLOG.glob("release-*.md"):
        old.unlink()
    posts = [r for r in shipped if r["short"]]
    for r in posts:
        (BLOG / f'release-{r["version"]}.md').write_text(post(r), encoding="utf-8")
    print("roadmap:", {c["name"]: len(c["cards"]) for c in data["columns"]}, "release posts:", len(posts))


if __name__ == "__main__":
    main()
