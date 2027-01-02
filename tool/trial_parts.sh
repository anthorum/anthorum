#!/usr/bin/env bash
# One-off trial of tool/parts_check.py on the Mac (WT.12); removed before the merge.
cd "$(git rev-parse --show-toplevel)" || exit 1
env -i HOME="$HOME" USER="$USER" TMPDIR="$TMPDIR" PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:"$HOME/.local/bin":"$(dirname "$(command -v codex)")" \
  ANTHORUM_ROADMAP_JOB=/tmp/parts-trial3 python3 - <<'P'
import sys; sys.path.insert(0,'tool')
import parts_check as p
p.publish=lambda *a,**k: None
print("exit", p.main(["read","_system/group","_system/decisions","habits","calendar_feeds","_system/theme","_system/jobs"]))
p.main(["faults"])
P
du -sh "$HOME"/.cache/anthorum-worker/parts-* | tail -3
python3 - <<'P'
import glob,json,os,re
d=max(glob.glob(os.path.expanduser("~/.cache/anthorum-worker/parts-*")))
for f in sorted(glob.glob(d+"/**/*.log",recursive=True)):
    u=[json.loads(l) for l in open(f,errors="replace") if l.startswith("{") and '"usage"' in l]
    u=[x for x in u if "result" in x or x.get("type","").startswith("turn")]
    print(f[len(d):], [x.get("usage") and {k:v for k,v in x["usage"].items() if isinstance(v,int) and v} for x in u][-1:])
P
