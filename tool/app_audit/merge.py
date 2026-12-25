#!/usr/bin/env python3
"""Merge per-dimension findings into one list. merge.py <run_dir> list | build [--app "Anthorum 0.51.0, commit abc"]
[--platform android] [--device "Huawei P30, Android 10"] [--date 2026-12-25]

list : print every raw finding, one line each, grouped by screen (to choose merges by hand)
build: apply <run_dir>/merge-map.json {"drop":[idx,...], "merge":[[keep, dup, ...], ...], "sev":{"idx": n}},
       write findings.json (ids F-001.. by severity) and print a compact table
"""
import argparse, datetime, json, sys, re
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
parser.add_argument("run", type=Path)
parser.add_argument("what", choices=("list", "build"))
# What was tested is written into findings.json; what nobody said is "not given", never an earlier run's.
parser.add_argument("--app", default="not given")
parser.add_argument("--platform", default="not given")
parser.add_argument("--device", default="not given")
parser.add_argument("--date", default=None, help="day of the run; default: the day its newest finding was written")
args = parser.parse_args()
run = args.run
DIMS = ["heuristics", "ux-laws", "visual-design", "design-system", "flows-states"]
# persona fleet (tool/persona_audit): accessibility and one lens per persona join in
DIMS += sorted(p.stem[len("findings-"):] for p in run.glob("findings-*.json")
               if p.stem[len("findings-"):] not in DIMS)


def load():
    out = []
    for d in DIMS:
        p = run / f"findings-{d}.json"
        if not p.exists():
            print(f"MISSING {p.name}", file=sys.stderr)
            continue
        txt = p.read_text()
        arr = json.loads(txt[txt.index("["): txt.rindex("]") + 1])
        for f in arr:
            f["dimension"] = d
            f["severity"] = int(f.get("severity", 0))
            shot = str(f.get("screenshot", "")).replace("screens-small/", "screens/")
            f["screenshot"] = shot
            # traceability rule: criterion + existing screenshot file, else dropped
            f["_ok"] = bool(f.get("criterion")) and (run / shot).is_file() and f["severity"] >= 1
            out.append(f)
    return out


raw = load()
if args.what == "list":
    for i, f in sorted(enumerate(raw), key=lambda t: (t[1].get("screen", ""), -t[1]["severity"])):
        ev = re.sub(r"\s+", " ", f.get("evidence", ""))[:150]
        print(f"{i:3} {'' if f['_ok'] else 'UNTRACEABLE '}s{f['severity']} {f.get('criterion', '?'):14} {f.get('screen', '?')[:34]:34} {ev}")
    print(len(raw), "raw;", sum(not f["_ok"] for f in raw), "untraceable")
else:
    mm = json.loads((run / "merge-map.json").read_text()) if (run / "merge-map.json").exists() else {}
    drop = set(mm.get("drop", []))
    for i, s in mm.get("sev", {}).items():
        raw[int(i)]["severity"] = s
    for keep, *dups in mm.get("merge", []):
        also = sorted({raw[d]["criterion"] for d in dups if raw[d]["criterion"] != raw[keep]["criterion"]})
        shots = sorted({raw[d]["screenshot"] for d in dups if raw[d]["screenshot"] != raw[keep]["screenshot"]})
        extra = (f" Also matches: {', '.join(also)}." if also else "") + (f" Also seen in: {', '.join(shots)}." if shots else "")
        raw[keep]["evidence"] = raw[keep]["evidence"].rstrip() + extra
        raw[keep]["severity"] = max(raw[keep]["severity"], *(raw[d]["severity"] for d in dups))
        drop.update(dups)
    for i, t in mm.get("evidence", {}).items():
        raw[int(i)]["evidence"] = t
    kept = [f for i, f in enumerate(raw) if i not in drop and f["_ok"]]
    kept.sort(key=lambda f: (-f["severity"], f["criterion"], f.get("screen", "")))
    findings = [{"id": f"F-{n:03}", "criterion": f["criterion"], "screen": f.get("screen", ""), "severity": f["severity"],
                 "evidence": f.get("evidence", ""), "screenshot": f["screenshot"],
                 "measurement": f.get("measurement"), "recommendation": f.get("recommendation", ""),
                 "dimension": f["dimension"]} for n, f in enumerate(kept, 1)]
    flows = json.loads((run / "flows-results.json").read_text())
    screens = len(list((run / "hierarchy").glob("*.json")))
    newest = max((p.stat().st_mtime for p in run.glob("findings-*.json")), default=run.stat().st_mtime)
    (run / "findings.json").write_text(json.dumps({
        "app": args.app, "platform": args.platform, "device": args.device,
        "date": args.date or datetime.date.fromtimestamp(newest).isoformat(),
        "screens_audited": screens, "flows": flows, "findings": findings}, indent=1, ensure_ascii=False))
    by = {s: sum(f["severity"] == s for f in findings) for s in (4, 3, 2, 1)}
    print(f"{len(findings)} findings {by}; dropped {len(raw) - len(findings)}; screens {screens}")
    for f in findings:
        print(f"{f['id']} s{f['severity']} {f['criterion']:14} {f['screen'][:30]:30} {re.sub(chr(10), ' ', f['evidence'])[:110]}")
