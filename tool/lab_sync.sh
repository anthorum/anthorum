#!/bin/bash
# W36.25: lab catalogue into the vault, then confirmed Anthorum loans into OLT (ADR 0003).
# Dry run by default (prints only). Writes only with: lab_sync.sh --apply --staff-id N
# Usage: lab_sync.sh [--apply --staff-id N]   env: ANTHORUM_VAULT, OLT_REPO
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
vault="${ANTHORUM_VAULT:-$HOME/Documents/Anthorum/Vault}"
olt="${OLT_REPO:-$HOME/Documents/GitHub/openlabtwin}"
uv="$(command -v uv || echo /opt/homebrew/bin/uv)"
tylog="$(command -v anthorum || echo "$HOME/.local/bin/anthorum")"
# shortcut: the installed CLI is shared with org.anthorum.indexer; rebuild it with `make install-indexer` when a phase ships.
"$tylog" 2>&1 | grep -q "anthorum loans" || { echo "lab_sync: $tylog has no 'loans' command; run make install-indexer" >&2; exit 2; }
apply=0; for a in "$@"; do [ "$a" = --apply ] && apply=1; done
tmp="$(mktemp -d)"; loans="$tmp/loans.jsonl"   # outside the vault, as `tylog loans --jsonl` requires
trap 'rm -rf "$tmp"' EXIT
echo "lab_sync $(date -u +%FT%TZ) apply=$apply"
# The export reads SUPABASE_URL/SUPABASE_SERVICE_KEY from the environment: hand it the OLT .env.
# By a relative path: uv splits UV_ENV_FILE at spaces, and "Application Support" has one.
unset UV_ENV_FILE
if [ $apply = 1 ]; then (cd "$olt" && UV_ENV_FILE=.env nice -n 10 "$uv" run python scripts/export_tylog.py --vault "$vault")
else (cd "$olt" && UV_ENV_FILE=.env nice -n 10 "$uv" run python scripts/export_tylog.py); fi
nice -n 10 "$tylog" loans "$vault" --jsonl "$loans" >/dev/null
nice -n 10 "$uv" run python "$repo/tool/lab_bridge.py" --jsonl "$loans" --vault "$vault" --env-file "$olt/.env" "$@"
