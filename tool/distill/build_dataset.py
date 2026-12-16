#!/usr/bin/env python3
"""Build the distillation pairs from Ornith's mentions files. Counts only on stdout; rows go to <app folder>/dev/gold/distill.

    uv run --no-project python tool/distill/build_dataset.py [--vault ~/Nextcloud/TyLogVault]

Splits: held-out = newest HOLDOUT daily days (by date) that are not check days; check = the 10 E10 days plus days
with a user decision in _system/enrich/feedback; train = every other labelled note (daily, notes, screenshots).
projects/thesis is never read. Notes edited since labelling are kept only if every mention still sits in its line; too long ones are skipped.
"""
import argparse, json, os, random, re, sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
sys.path.insert(0, str(Path(__file__).resolve().parent))
import enrich_worker as enrich  # noqa: E402
from common import DATA, SYSTEM, target  # noqa: E402

HOLDOUT, MAX_CHARS = 200, 6000
E10_DAYS = {f"2026-{m:02d}-{d:02d}" for m, d in [(10, 31), *[(11, d) for d in range(1, 10)]]}


def day_of(note):
    match = re.fullmatch(r"daily/\d{4}/\d{2}/(\d{4}-\d{2}-\d{2})\.typ", note)
    return match.group(1) if match else None


def split(days, check, holdout=HOLDOUT):
    """days: iterable of daily dates. -> (held-out dates, check dates among days). Newest first, check days excluded."""
    days = sorted(set(days))
    rest = [d for d in days if d not in check]
    return set(rest[-holdout:]) if holdout else set(), set(days) & set(check)


def still_there(mention, by_number):
    line = by_number.get(mention["line"])
    return line is not None and enrich._fold(mention["surface"]) in enrich._fold(line)


def messages(lines):
    numbered = enrich._numbered_lines(lines)
    return [{"role": "system", "content": SYSTEM}, {"role": "user", "content": numbered}]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--vault", default=str(Path.home() / "Nextcloud/TyLogVault"))
    vault = Path(ap.parse_args().vault)
    rows, skipped = [], {"thesis": 0, "missing": 0, "stale": 0, "empty": 0, "long": 0}
    for path in sorted((vault / "_system/enrich/mentions").rglob("*.json")):
        data = json.loads(path.read_text(encoding="utf-8"))
        note = data["note"]
        if note.startswith("projects/thesis"):
            skipped["thesis"] += 1
            continue
        source = vault / note
        if not source.is_file():
            skipped["missing"] += 1
            continue
        text = source.read_text(encoding="utf-8")
        lines = enrich.body_lines(text)
        stale = enrich.content_sha(text) != data.get("content_sha")
        # shortcut: an edited note keeps its labels only if every mention still sits in its line; new unlabelled lines add noise
        if stale and not all(still_there(m, dict(lines)) for m in data["mentions"]):
            skipped["stale"] += 1
            continue
        if not lines:
            skipped["empty"] += 1
            continue
        msgs = messages(lines)
        if len(msgs[1]["content"]) > MAX_CHARS:
            skipped["long"] += 1
            continue
        rows.append({"note": note, "stale": stale, "day": day_of(note), "messages": msgs, "lines": {str(n): t for n, t in lines},
                     "gold": data["mentions"], "answer": target(data["mentions"], data.get("keywords") or [])})
    decided = set()
    for ledger in (vault / "_system/enrich/feedback").glob("*.jsonl"):
        for row in ledger.read_text(encoding="utf-8").splitlines():
            if day := day_of(json.loads(row).get("note", "")):
                decided.add(day)
    daily = {r["day"] for r in rows if r["day"]}
    held, check_days = split(daily, E10_DAYS | decided)
    parts = {"train": [], "heldout": [], "check": []}
    for r in rows:
        parts["check" if r["day"] in check_days else "heldout" if r["day"] in held else "train"].append(r)
    random.Random(7).shuffle(parts["train"])
    DATA.mkdir(parents=True, exist_ok=True, mode=0o700)
    os.chmod(DATA, 0o700)
    for name, part in parts.items():
        out = DATA / f"{name}.jsonl"
        out.write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in part), encoding="utf-8")
        os.chmod(out, 0o600)
        print(name, len(part), "notes,", sum(len(r["gold"]) for r in part), "mentions,",
              sum(bool(r["day"]) for r in part), "daily,", sum(r["stale"] for r in part), "edited-since")
    print("skipped", skipped, "| decision days", len(decided), "| E10 days present", len(E10_DAYS & daily))


if __name__ == "__main__":
    main()
