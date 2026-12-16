"""W47.6: gold mentions scored by the Studio reranker vs the stored candidate order (the resolver's order at labelling time).
Private inputs under <app folder>/dev/gold (tool/app_paths.py); per-mention output .../gold/rerank/ (700). Prints counts only.
  python3 rerank_eval.py http://desktop-vdsrh2e:8890/v1/rerank"""
import json, os, sys, unicodedata, urllib.request
from pathlib import Path
import app_paths
G = app_paths.dev_dir("gold")
url = sys.argv[1]
def load(f): return [json.loads(l) for l in open(G / f)]
def fold(t): return "".join(c for c in unicodedata.normalize("NFKD", t.casefold()) if not unicodedata.combining(c))
rows = {}
for f in ("gold-all-draft.jsonl", "gold2-draft-2026-11-23.jsonl", "gold-draft-2026-11-23.jsonl"):
    for r in load(f):
        rows.setdefault((r["note"], r["surface"]), r)
titles = json.load(open(G / "ids.json"))
lines = {}
for f in ("train", "heldout", "check"):
    for r in load(f"distill/{f}.jsonl"):
        lines[r["note"]] = r["lines"]
def context(note, surface):
    s = fold(surface)
    for t in (lines.get(note) or {}).values():
        if s in fold(t):
            return t[:400]
    return ""
def rerank(query, docs):
    req = urllib.request.Request(url, data=json.dumps({"query": query, "documents": docs}).encode(), headers={"Content-Type": "application/json"})
    return {r["index"]: r["relevance_score"] for r in json.load(urllib.request.urlopen(req, timeout=300))["results"]}
stats = {"mentions": len(rows), "with_candidates": 0, "accepted_in_candidates": 0, "multi": 0, "resolver_top1": 0, "rerank_top1": 0,
         "multi_resolver_top1": 0, "multi_rerank_top1": 0, "multi_with_context": 0, "no_titles": 0, "multi_fwd_only": 0, "multi_bwd_only": 0}
out = []
for (note, surface), r in rows.items():
    cands = [c for c in r["candidates"] if c in titles]
    if r["candidates"]: stats["with_candidates"] += 1
    if len(cands) < len(r["candidates"]): stats["no_titles"] += 1
    if r["entity"] not in cands: continue
    stats["accepted_in_candidates"] += 1
    ctx = context(note, surface)
    query = f"{surface}\n{ctx}" if ctx else surface
    docs, n = [titles[c] for c in cands], len(cands)
    if n > 1:
        f, b = rerank(query, docs), rerank(query, docs[::-1])   # both orders: position bias cancels
        both = max(range(n), key=lambda i: f[i] + b[n - 1 - i]); fwd = max(range(n), key=lambda i: f[i]); bwd = max(range(n), key=lambda i: b[n - 1 - i])
        stats["multi_fwd_only"] += cands[fwd] == r["entity"]; stats["multi_bwd_only"] += cands[bwd] == r["entity"]
    else:
        both = 0
    top_rr, top_res = cands[both], cands[0]
    stats["resolver_top1"] += top_res == r["entity"]; stats["rerank_top1"] += top_rr == r["entity"]
    if len(cands) > 1:
        stats["multi"] += 1; stats["multi_with_context"] += bool(ctx)
        stats["multi_resolver_top1"] += top_res == r["entity"]; stats["multi_rerank_top1"] += top_rr == r["entity"]
    out.append({"note": note, "surface": surface, "n": len(cands), "accepted": r["entity"], "resolver": top_res, "rerank": top_rr})
d = G / "rerank"; d.mkdir(mode=0o700, exist_ok=True); os.chmod(d, 0o700)
(d / "rerank-eval.jsonl").write_text("".join(json.dumps(o, ensure_ascii=False) + "\n" for o in out))
os.chmod(d / "rerank-eval.jsonl", 0o600)
print(json.dumps(stats))
