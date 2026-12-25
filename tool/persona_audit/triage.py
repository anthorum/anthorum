#!/usr/bin/env python3
"""Product owner (test/personas/team/product_owner.yaml): one ranked fix list from a night's raw
findings. No model: the same problem is the same screen and criterion, so it is grouped by those.

  python3 tool/persona_audit/triage.py <night-dir> [--top 40]

Reads every findings-*.json under <night-dir>/r*-f*/<persona>/ and <night-dir>/explore/ (the
local model on the explorer's states), and the chaos monkey and
cold-start results (r*-monkey.json, r*-perf.json). Writes <night-dir>/triage.md and triage.json.
Score = highest severity x (1 + roles that saw it) x (share of rounds it came back in), core
screens first (PO-CORE). Findings that appear in one round only are listed as noise counts,
not items (the explorer's count: it walks once a night, in no round): a person reads the top of the list, not 26,000 lines.
"""
import json, re, sys
from collections import defaultdict
from pathlib import Path

# screen-name words of the core app (Journal, pages, people, tasks, calendar, search, sync,
# audio, screenshots, boards); anything else is an extension screen
CORE = ("today", "journal", "daily", "library", "notes", "tasks", "calendar", "search", "page",
        "person", "people", "audio", "screenshot", "board", "table", "more", "settings", "capture")


def screen_key(name: str) -> str:
    """mama_01_today and student_light_01_today are the same screen: drop persona, step and
    failure prefixes so roles and personas meet."""
    name = re.sub(r"^FAIL-", "", name)
    name = re.sub(r"^[a-z]+(?:_[a-z]+)*?_\d+_", "", name)
    return name.lower()


def role_of(path: Path) -> str:
    stem = path.stem.removeprefix("findings-")
    return stem.removeprefix("team-")


def main():
    night = Path(sys.argv[1])
    top = int(sys.argv[sys.argv.index("--top") + 1]) if "--top" in sys.argv else 40
    rounds = sorted({p.name.split("-f")[0] for p in night.glob("r*-f*") if p.is_dir()})
    groups = defaultdict(lambda: {"roles": set(), "personas": set(), "rounds": set(), "severity": 0,
                                  "count": 0, "evidence": [], "recommendation": "", "explored": False})
    raw = 0
    explored = sorted(night.glob("explore/findings-*.json"))  # the local model on the explorer's states
    for f in sorted(night.glob("r*-f*/*/findings-*.json")) + explored:
        if f in explored:
            rnd, persona, role = "", "explorer", "explorer/" + role_of(f)
        else:
            rnd, persona, role = f.parts[-3].split("-f")[0], f.parts[-2], role_of(f)
        if role == persona:
            role = "persona"
        try:
            items = json.loads(f.read_text(encoding="utf-8"))
        except ValueError:
            continue
        for item in items:
            if not isinstance(item, dict):
                continue
            raw += 1
            try:
                sev = int(str(item.get("severity", 1)).strip()[:1])
            except ValueError:
                sev = 1
            if sev <= 0:
                continue
            key = (screen_key(str(item.get("screen", ""))), str(item.get("criterion", "?")).upper())
            g = groups[key]
            g["roles"].add(role)
            g["personas"].add(persona)
            if f in explored:
                g["explored"] = True  # once a night, in no round
            else:
                g["rounds"].add(rnd)
            g["severity"] = max(g["severity"], sev)
            g["count"] += 1
            if len(g["evidence"]) < 3 and item.get("evidence"):
                g["evidence"].append(str(item["evidence"])[:200])
            if not g["recommendation"] and item.get("recommendation"):
                g["recommendation"] = str(item["recommendation"])[:200]
    n_rounds = max(len(rounds), 1)
    items, noise = [], 0
    for (screen, criterion), g in groups.items():
        # The explorer walks once a night: "in one round only" says nothing about what it saw.
        if n_rounds > 1 and len(g["rounds"]) < 2 and not g["explored"]:
            noise += g["count"]
            continue
        core = any(w in screen for w in CORE)
        share = 1 if g["explored"] else len(g["rounds"]) / n_rounds
        score = g["severity"] * (1 + len(g["roles"])) * share * (1.5 if core else 1)
        items.append({"screen": screen, "criterion": criterion, "severity": g["severity"],
                      "roles": sorted(g["roles"]), "personas": sorted(g["personas"]),
                      "rounds": max(len(g["rounds"]), 1), "count": g["count"], "core": core,
                      "score": round(score, 2), "evidence": g["evidence"],
                      "recommendation": g["recommendation"]})
    items.sort(key=lambda i: (-i["score"], i["screen"], i["criterion"]))
    extra = []
    for name in ("monkey", "perf", "sync"):
        for f in sorted(night.glob(f"r*-{name}.json")):
            extra.append((f.stem, json.loads(f.read_text(encoding="utf-8"))))
    cov = night / "explore" / "coverage.json"
    if cov.is_file():
        c = json.loads(cov.read_text(encoding="utf-8"))
        extra.append(("explorer", {"summary": f"{c.get('coverage_pct', 0)}% pressed over "
                                              f"{len(c['states'])} states, {len(c['crashes'])} crashes, "
                                              f"{len(c['left_app'])} left the app (explore/explore.md)"}))
    (night / "triage.json").write_text(json.dumps({"rounds": n_rounds, "raw": raw, "noise": noise,
                                                   "items": items, "checks": dict(extra)},
                                                  indent=1, ensure_ascii=False), encoding="utf-8")
    lines = [f"# Fix list (product owner)\n",
             (f"{raw} raw findings over {n_rounds} rounds; {len(items)} items came back in 2 or more "
              f"rounds, {noise} findings seen in one round only are left out as noise. "
              if n_rounds > 1 else f"{raw} raw findings in 1 round, {len(items)} items. ") +
             "Hypotheses until a person confirms them on a screenshot.\n",
             "| # | Sev | Screen | Criterion | Roles | Rounds | Core | Recommendation |",
             "|---|---|---|---|---|---|---|---|"]
    for n, i in enumerate(items[:top], 1):
        lines.append(f"| {n} | {i['severity']} | {i['screen']} | {i['criterion']} | "
                     f"{', '.join(i['roles'])} | {i['rounds']}/{n_rounds} | {'yes' if i['core'] else ''} | "
                     f"{i['recommendation'].replace('|', '/')} |")
    # the top of one list is mostly what many roles agree on; a designer's or the desktop tester's
    # own finds sink below it (desktop round 2026-12-17: 2,035 findings, top 10 had no designer)
    by_role = defaultdict(list)
    for i in items:
        for r in i["roles"]:
            by_role[r].append(i)
    if by_role:
        lines += ["", "## Top 3 per role", "", "| Role | Sev | Screen | Criterion | Recommendation |",
                  "|---|---|---|---|---|"]
        for role in sorted(by_role):
            for i in sorted(by_role[role], key=lambda i: (-i["severity"], -i["score"]))[:3]:
                lines.append(f"| {role} | {i['severity']} | {i['screen']} | {i['criterion']} | "
                             f"{i['recommendation'].replace('|', '/')} |")
    if extra:
        lines += ["", "## Crashes and speed", "", "| Run | Result |", "|---|---|"]
        for stem, data in extra:
            lines.append(f"| {stem} | {data.get('summary', '')} |")
    (night / "triage.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"triage: {len(items)} items from {raw} raw findings -> {night / 'triage.md'}")


if __name__ == "__main__":
    main()
