#!/bin/bash
# Claude Code SessionEnd hook: when the agent did not log its work to TyLog
# (save_conversation), write a short entry from the session's commits and PRs
# into the vault, linked from today's daily page. Best effort: never fails.
#
# Vault: $TYLOG_VAULT_DIR, else ~/Nextcloud/TyLogVault, a Nextcloud folder in
# ~/Library/CloudStorage, or ~/Documents/TyLogVault. No vault: does nothing.
# CLI: $TYLOG_BIN, else `tylog` on PATH or ~/.local/bin/tylog; when that build
# is older than `session-log`, the repo's source via `dart run`.
# Project: $TYLOG_PROJECT (note ID), else the project note titled TyLog.
input=$(cat)
field() {
  printf '%s' "$input" | tr -d '\n' |
    sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" |
    sed 's/\\\\/\\/g'
}
transcript=$(field transcript_path)
repo=${CLAUDE_PROJECT_DIR:-$(field cwd)}
[ -n "$transcript" ] && [ -f "$transcript" ] || exit 0
[ -n "$repo" ] || exit 0

vault=${TYLOG_VAULT_DIR:-}
if [ -z "$vault" ]; then
  home=${HOME:-$USERPROFILE}
  for candidate in "$home/Nextcloud/TyLogVault" \
    "$home"/Library/CloudStorage/*[Nn]extcloud*/TyLogVault \
    "$home/Documents/TyLogVault"; do
    if [ -f "$candidate/.tylog/settings.json" ]; then vault=$candidate; break; fi
  done
fi
[ -n "$vault" ] && [ -d "$vault" ] || exit 0

args=(session-log "$vault" --repo "$repo" --transcript "$transcript")
if [ -n "${TYLOG_PROJECT:-}" ]; then
  args+=(--project "$TYLOG_PROJECT")
else
  args+=(--project-title "${TYLOG_PROJECT_TITLE:-TyLog}")
fi

tylog=${TYLOG_BIN:-$(command -v tylog || true)}
[ -z "$tylog" ] && [ -x "$HOME/.local/bin/tylog" ] && tylog=$HOME/.local/bin/tylog
if [ -n "$tylog" ]; then
  "$tylog" "${args[@]}"
  status=$?
  [ "$status" -ne 64 ] && exit 0 # 64: this build has no session-log yet
fi
if command -v dart >/dev/null && [ -f "$repo/packages/tylog_core/bin/tylog.dart" ]; then
  (cd "$repo/packages/tylog_core" && dart run bin/tylog.dart "${args[@]}")
fi
exit 0
