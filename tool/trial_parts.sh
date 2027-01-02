#!/usr/bin/env bash
# One-off trial of tool/parts_check.py on the Mac (WT.12); removed before the merge.
set -u
cd "$(git rev-parse --show-toplevel)" || exit 1
export PATH="$PATH:$HOME/.local/bin"
cp packages/anthorum_core/lib/src/project_vault.dart /tmp/pv.dart; cp lib/saved_searches.dart /tmp/ss.dart
python3 - <<'P'
p='packages/anthorum_core/lib/src/project_vault.dart'; s=open(p).read(); assert "'searches'," in s
open(p,'w').write(s.replace("'searches',","'items',",1))
p='lib/saved_searches.dart'; s=open(p).read(); a="return inWriteTurn(storage, _path, () async {"; assert a in s
s=s.replace(a,"",1).replace("      return next;\n    });\n","      return next;\n",1); open(p,'w').write(s)
P
echo "== planted"
ANTHORUM_ROADMAP_JOB=/tmp/parts-trial python3 - <<'P'
import sys,json,datetime; sys.path.insert(0,'tool')
import parts_check as p
p.publish=lambda *a,**k: None
sys.exit(p.main(["read","_system/saved-searches"]))
P
ANTHORUM_ROADMAP_JOB=/tmp/parts-trial python3 tool/parts_check.py faults
cp /tmp/pv.dart packages/anthorum_core/lib/src/project_vault.dart; cp /tmp/ss.dart lib/saved_searches.dart
git status --short
echo "== as it is"
ANTHORUM_ROADMAP_JOB=/tmp/parts-trial2 python3 - <<'P'
import sys; sys.path.insert(0,'tool')
import parts_check as p
p.publish=lambda *a,**k: None
sys.exit(p.main(["read","_system/saved-searches","_system/decisions","_system/favorites","calendar_feeds","habits","_system/jobs"]))
P
ANTHORUM_ROADMAP_JOB=/tmp/parts-trial2 python3 tool/parts_check.py faults
python3 -c "import json;print(json.dumps({k:v.get('no') for k,v in json.load(open('/tmp/parts-trial2/parts.json'))['parts'].items()},indent=1))"
which claude codex; tail -3 "$HOME/Library/Logs/Anthorum/roadmap-sync.log"
