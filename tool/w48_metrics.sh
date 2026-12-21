#!/usr/bin/env bash
set -u

cd "$(dirname "$0")/.."

VAULT="${VAULT:-$HOME/Documents/Anthorum/Vault}"

# bad_names: paths under VAULT (skip .git and _system/index) whose name segment
# contains illegal chars, ends in a dot/space, or is a DOS reserved name.
bad_names=$(find "$VAULT" -type d \( -name '.git' -o -path '*/_system/index' \) -prune -o -type f -print0 2>/dev/null \
  | python3 -I -c '
import sys
reserved = {"CON","PRN","AUX","NUL","COM1","COM2","COM3","COM4","COM5","COM6","COM7","COM8","COM9","LPT1","LPT2","LPT3","LPT4","LPT5","LPT6","LPT7","LPT8","LPT9"}
bad = 0
for b in sys.stdin.buffer.read().split(b"\x00"):
    if not b:
        continue
    segs = [s for s in b.decode("utf-8","surrogateescape").split("/") if s and s not in (".","..")]
    for seg in segs:
        if any(c in seg for c in "<>:\"|?*"):
            bad += 1
            break
        if seg.endswith(".") or seg.endswith(" "):
            bad += 1
            break
        if seg.split(".")[0].upper() in reserved:
            bad += 1
            break
print(bad)
')

# escaped_bullets: lines starting with optional whitespace then "\- " (an escaped dash)
escaped_bullets=0
for d in "$VAULT/daily" "$VAULT/notes"; do
  if [ -d "$d" ]; then
    n=$(grep -rE '^[[:space:]]*\\- ' "$d" 2>/dev/null | wc -l)
    escaped_bullets=$((escaped_bullets + n))
  fi
done

# safe_name_callers: how many of the 9 files reference safeNoteFileName
safe=0
for f in \
  lib/vault.dart \
  lib/workspace_controller.dart \
  lib/workspace_note_rename.dart \
  lib/audio/audio_note_actions.dart \
  lib/app_mobile.dart \
  lib/app_mobile/navigation_flow.dart \
  packages/anthorum_core/lib/src/report.dart \
  lib/app_mobile/share_flow.dart \
  lib/markdown_article_import.dart; do
  if [ -f "$f" ] && grep -q 'safeNoteFileName' "$f"; then
    safe=$((safe + 1))
  fi
done

# manual_topics: how many documented strings appear in the user manual
manual=0
for s in "Indent" "Outdent" "Enter on an empty" "- bullet" "# opens" "skipped on this computer"; do
  if grep -qiF -- "$s" USER_MANUAL.md 2>/dev/null; then
    manual=$((manual + 1))
  fi
done

echo "bad_names ${bad_names} (target 0)"
echo "escaped_bullets ${escaped_bullets} (target 0)"
echo "safe_name_callers ${safe}/9 (target 9/9)"
echo "manual_topics ${manual}/6 (target 6/6)"
