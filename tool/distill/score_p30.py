"""Score the P30 outputs (pulled to ~/Documents/gemma-bench/d4/out) against Ornith's mentions; numbers only."""
import json, re, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
from common import score
G = Path.home() / "Documents/gemma-bench"
tot = dict(gold=0, found=0, kept=0, invented=0, matched=0, valid=0, days=0); secs = []; gen = []
for g in sorted((G / "days_short").glob("*.gold.json")):
    day = g.name[:10]; d = json.loads(g.read_text()); out = G / "d4/out"
    reply = (out / f"{day}.json").read_text(errors="replace").replace("[end of text]", "")
    s = score(d["gold"], reply, {int(k): v for k, v in d["lines"].items()})
    for k in ("gold", "found", "kept", "invented", "matched"): tot[k] += s[k]
    tot["valid"] += s["valid_json"]; tot["days"] += 1
    log = (out / f"{day}.log").read_text(errors="replace")
    t = re.search(r"total time =\s*([\d.]+) ms", log); secs.append(float(t.group(1)) / 1000 if t else float("nan"))
    e = re.search(r"\beval time =\s*([\d.]+) ms /\s*(\d+) runs", log); gen.append(int(e.group(2)) if e else 0)
rss = [int(x.split("=")[1]) for x in (G / "d4/out/rss.txt").read_text().split() if x.startswith("peak_rss_kb")]
print(json.dumps({"days": tot["days"], "recall": round(tot["found"] / max(tot["gold"], 1), 3), "precision": round(tot["matched"] / max(tot["kept"] + tot["invented"], 1), 3),
  "valid_json": round(tot["valid"] / tot["days"], 3), "invented_per_day": round(tot["invented"] / tot["days"], 2), "gold": tot["gold"], "found": tot["found"],
  "s_per_day_mean": round(sum(secs) / len(secs), 1), "s_per_day_max": round(max(secs), 1), "gen_tokens_mean": round(sum(gen) / len(gen)), "peak_rss_gb": round(max(rss) / 1e6, 2)}))
