#!/bin/zsh
# Persona fleet, layer 3: one read-only Codex reviewer per lens (from FlowGroove's
# app-audit dispatch). Run from the repo root on the Mac:
#   tool/persona_audit/dispatch.sh <run-dir> <lens> [persona-id]
# <run-dir>/audit_set.txt lists the screenshots (one path per line, image N = line N).
# <lens>: heuristics | ux-laws | visual-design | design-system | flows-states |
#         accessibility | persona (needs persona-id: test/personas/<id>.yaml)
# Writes <run-dir>/findings-<lens or persona-id>.json; merge with tool/app_audit/merge.py.
set -eu
R=$1; L=$2; P=${3:-}
[[ -f $R/PRIVATE ]] && { echo "$R shows real notes: local reviewers only"; exit 2; }
LENS=tool/persona_audit/lenses
[[ -f $LENS/$L.md ]] || { echo "no lens $L"; exit 2; }
OUT=$L; EXTRA=""
if [[ $L == persona ]]; then
  [[ -f test/personas/$P.yaml ]] || { echo "no persona $P"; exit 2; }
  OUT=$P; EXTRA="The persona is test/personas/$P.yaml. Layer-1 findings for it, if any: $R/findings-l1-$P.json."
fi
IMGS=(); for f in $(cat $R/audit_set.txt); do IMGS+=(-i $f); done
codex exec -m ${CODEX_MODEL:-gpt-6.1-terra} --sandbox read-only -o $R/findings-$OUT.json "${IMGS[@]}" -- "You are a UX/UI auditor.
The attached images are the screenshots listed in $R/audit_set.txt, in that order (image N = line N).
Read $LENS/$L.md (and $LENS/heuristics.md for the 0-4 severity scale). $EXTRA
Inputs where present: $R/screens.md (screen -> how reached), $R/measurements.json, $R/flows-results.json.
Return ONLY a JSON array of findings, no prose, no code fence:
{\"criterion\": \"<ID from the lens file>\", \"screen\": \"...\", \"severity\": 0-4, \"evidence\": \"...\", \"screenshot\": \"screens/....png\", \"measurement\": \"... or null\", \"recommendation\": \"...\"}
Report only real violations with severity >= 1. Ignore OS chrome (status bar, navigation bar).
These findings are hypotheses for a person to confirm. Do not modify any file." < /dev/null > $R/findings-$OUT.log 2>&1
echo "done $OUT exit=$?"
