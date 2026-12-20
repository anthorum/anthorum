#!/usr/bin/env python3
"""W47.5 shadow reranker: for each resolved enrich mention that had 2+ candidate pages, ask the Studio reranker
(POST <url>, Qwen3-Reranker-0.6B, `{query, documents}` -> `{results:[{index, relevance_score}]}`) in both document
orders and record whether its top pick agrees with the resolver. Writes tier-0 HealRecord lines (heal_record.dart
shape, status 'proposed', no edits) to <vault>/_system/heal/shadow/<date>.jsonl. Never writes a .typ file; the Dart
ledger only reads _system/heal/*.jsonl, so shadow/ stays out of it.
    tool/shadow_rerank.py <vault> [--url http://desktop-vdsrh2e:8890/v1/rerank] [--date YYYY-MM-DD] [--limit N]
"""
import argparse, gzip, hashlib, json, sys, unicodedata, urllib.request
from datetime import datetime, timezone
from pathlib import Path

import enrich_store

DETECTOR = "shadow-rerank"


def fold(text):
    return "".join(c for c in unicodedata.normalize("NFKD", text.casefold()) if not unicodedata.combining(c))


def read_index(vault):
    try:
        raw = (vault / "_index/index.json").read_bytes()
        return json.loads(gzip.decompress(raw) if raw[:2] == b"\x1f\x8b" else raw)
    except (OSError, ValueError):
        return {}


def candidates(surface, notes):
    """Pages whose title or alias shares a whole word with the surface (the same loose net the resolver casts)."""
    words = {w for w in fold(surface).split() if len(w) >= 3}
    return [n for n in notes if words & {w for name in (n["title"], *(n.get("aliases") or [])) for w in fold(name).split()}]


def rerank(url, query, documents):
    req = urllib.request.Request(url, data=json.dumps({"query": query, "documents": documents}).encode(), headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=120) as r:
        return {x["index"]: x["relevance_score"] for x in json.load(r)["results"]}


def top_pick(url, query, titles):
    """Best title index over the two document orders (score averaged), so position bias cancels."""
    forward = rerank(url, query, titles)
    backward = rerank(url, query, titles[::-1])
    n = len(titles)
    return max(range(n), key=lambda i: forward[i] + backward[n - 1 - i])


def run(vault, url, date, limit=None):
    vault = Path(vault)
    notes = [n for n in read_index(vault).get("notes", []) if n.get("id") and n.get("title")]
    out, now = [], datetime.now(timezone.utc).isoformat(timespec="seconds")
    for rel, record in enrich_store.items(vault):
        try:
            mentions = record.get("mentions", [])
            text = (vault / rel).read_text(encoding="utf-8").split("\n")
        except (OSError, ValueError):
            continue
        for m in mentions:
            if not isinstance(m, dict) or not m.get("entity") or not m.get("surface"):
                continue
            cands = candidates(m["surface"], notes)
            ids = [c["id"] for c in cands]
            if len(cands) < 2 or m["entity"] not in ids:
                continue
            line = text[m["line"] - 1] if isinstance(m.get("line"), int) and 0 < m["line"] <= len(text) else ""
            pick = cands[top_pick(url, f'{m["surface"]}\n{line[:400]}'.strip(), [c["title"] for c in cands])]["id"]
            key = f'{m.get("line")}:{m["surface"]}'
            out.append({"id": hashlib.sha1(f"{DETECTOR}\n{rel}\n{key}\n".encode()).hexdigest()[:16], "detector": DETECTOR, "tier": 0,
                        "status": "proposed", "at": now, "device": "shadow", "subject": rel, "edits": [], "sha_before": {},
                        "sha_after": {}, "evidence": {"target": key, "resolver": m["entity"], "rerank": pick,
                                                      "agree": pick == m["entity"], "candidates": len(cands)}})
            if limit and len(out) >= limit:
                break
        if limit and len(out) >= limit:
            break
    folder = vault / "_system/heal/shadow"
    folder.mkdir(parents=True, exist_ok=True)
    (folder / f"{date}.jsonl").write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in out), encoding="utf-8")
    return out


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("vault"); ap.add_argument("--url", default="http://desktop-vdsrh2e:8890/v1/rerank")
    ap.add_argument("--date", default=datetime.now().strftime("%Y-%m-%d")); ap.add_argument("--limit", type=int)
    a = ap.parse_args()
    rows = run(a.vault, a.url, a.date, a.limit)
    print(f"{len(rows)} records, {sum(r['evidence']['agree'] for r in rows)} agree with the resolver")
