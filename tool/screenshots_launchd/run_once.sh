#!/bin/bash
# One screenshot pass on the Mac, started by launchd (org.anthorum.screenshots) every 15 minutes.
# Runs only while the vault has ai.local.json: deleting that file hands the job back to the PC.
set -uo pipefail
export VAULT_ROOT="$HOME/Documents/Anthorum/Vault"
STAMP="$HOME/Library/Application Support/org.anthorum.app/jobs/screenshots.stamp"
cd "$HOME/Nextcloud/InstantUpload/Screenshots" || exit 1
[ -f "$VAULT_ROOT/_system/settings/ai.local.json" ] || { echo "$(date '+%F %T') no ai.local.json: skipped"; exit 0; }
# Every pass rewrites status.json in the synced vault, so run only with work to do: a new image (ctime: Nextcloud
# keeps the phone's mtime), a Process-now request, or a day since the last pass (retries failed images).
if [ -f "$STAMP" ] && [ -z "$(find "$STAMP" -mtime +0)" ] &&
   [ -z "$(find . -maxdepth 1 -type f -newercm "$STAMP" \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.webp' \))" ] &&
   ! ls "$VAULT_ROOT"/_system/screenshots/run-request*.json >/dev/null 2>&1; then exit 0; fi
curl -sf -m 5 http://127.0.0.1:11434/api/version >/dev/null || { echo "$(date '+%F %T') Ollama is down: skipped"; exit 0; }
if pgrep -f 'persona_audit/|persona-night/' >/dev/null; then echo "$(date '+%F %T') persona run active: skipped"; exit 0; fi
for _ in $(seq 30); do pgrep -f 'bin/anthorum (index|heal) ' >/dev/null || break; sleep 10; done
if pgrep -f 'bin/anthorum (index|heal) ' >/dev/null; then echo "$(date '+%F %T') indexer active: skipped"; exit 0; fi
mkdir -p "$(dirname "$STAMP")"; touch "$STAMP.next"   # taken before the pass, so an image arriving during it counts as new
start=$(date +%s); echo "$(date '+%F %T') start"
# backfill.py holds .screenshots.lock, so a manual run and this one never overlap.
# --only-new leaves the old images with cached text alone; ollama_ocr.py also answers a Process-now request.
out=$(uv run python ollama_ocr.py --only-new 2>&1); rc=$?
printf '%s\n' "$out" | grep -v 'batch complete'
case "$out" in *"watch pass failed"*) rc=1;; esac   # it prints a failed pass and still exits 0
[ "$rc" -eq 0 ] && mv "$STAMP.next" "$STAMP"
echo "$(date '+%F %T') done rc=$rc in $(( $(date +%s) - start ))s"
exit "$rc"
