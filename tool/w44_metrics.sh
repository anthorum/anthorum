#!/bin/bash
# Wave 44 audit metrics, plain grep, no LLM.
set -u
cd "$(dirname "$0")/.." || exit 1

# topics FILE PATTERN... -> "found/total"
# found = how many of the fixed strings occur in FILE (grep -qiF per pattern;
# a missing file counts 0).
topics() {
  local file="$1"; shift
  local total=$# found=0 p
  if [[ -f "$file" ]]; then
    for p in "$@"; do
      grep -qiF -- "$p" "$file" && found=$((found + 1))
    done
  fi
  printf '%s/%s' "$found" "$total"
}

echo "$(printf '%-24s %-10s (target %s)\n' 'manual_topics' "$(topics USER_MANUAL.md 'Typst project' 'paper page' 'Marked passages' 'Text view' 'Note link' '[[Page#' 'Cited in' 'Draft note' 'Build PDF')" '9/9')"
echo "$(printf '%-24s %-10s (target %s)\n' 'vault_format_topics' "$(topics docs/vault-format.md 'typst-projects.json' 'project file' 'citekey' 'tylog.passage' 'label:')" '5/5')"

ver=$(grep -E '^[[:space:]]*version[[:space:]]*=' typst/tylog/typst.toml | head -n1 | sed -E 's/.*version[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/')
if [[ -n "$ver" ]] && grep -qiF -- "$ver" typst/tylog/README.md; then
  readme_ver="ok"
else
  readme_ver="stale"
fi
echo "$(printf '%-24s %-10s (target %s)\n' 'helper_readme_version' "$readme_ver" 'ok')"

echo "$(printf '%-24s %-10s (target %s)\n' 'helper_readme_topics' "$(topics typst/tylog/README.md 'passage' 'label:')" '2/2')"
echo "$(printf '%-24s %-10s (target %s)\n' 'spec_topics' "$(topics spec/tylog-format-v1.md 'passage' 'label')" '2/2')"

if [[ -f .codex-runs/w44-flaky-result.txt ]]; then
  flaky=$(cat .codex-runs/w44-flaky-result.txt)
else
  flaky="unmeasured"
fi
echo "$(printf '%-24s %-10s (target %s)\n' 'flaky_worker_test' "$flaky" '0/30')"

awk -F'\t' '
  NR > 1 {
    if (!($2 in seen)) { seen[$2] = 1; order[++n] = $2 }
    runs[$2]++
    if ($8 == "pass") pass[$2]++
  }
  END {
    for (i = 1; i <= n; i++) {
      m = order[i]
      printf "%s %d %d\n", m, pass[m] + 0, runs[m]
    }
  }
' docs/plans/w44-runs.tsv | while read -r model p r; do
  echo "$(printf '%-24s %-10s (target %s)\n' "runs_$model" "$p/$r pass" '-')"
done

# Dead links per group from an index (default: the measuring copy).
idx="${W44_INDEX:-$HOME/Library/Application Support/org.anthorum.app/dev/w44-vault/_index/index.json}"
if [[ -f "$idx" ]]; then
  python3 -I tool/dead_links.py "$idx" --json | python3 -I -c '
import json, sys
r = json.load(sys.stdin)
print("%-24s %-10s (target %s)" % ("dead_links_total", "%d/%d" % (r["total_refs"], r["unique_targets"]), "plain names the user skipped"))
for g, d in r["groups"].items():
    print("%-24s %-10s (target %s)" % ("dead_" + g, d["refs"], "user-skipped only" if g == "plain_name" else "0"))
'
fi
