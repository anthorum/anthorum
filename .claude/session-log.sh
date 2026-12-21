#!/bin/bash
# Claude Code SessionEnd hook: when the agent did not log its work to Anthorum
# (save_conversation), write a short entry from the session's commits and PRs
# into the vault, linked from today's daily page. Best effort: never fails.
#
# Vault: $ANTHORUM_VAULT_DIR, else ~/Documents/Anthorum/Vault, ~/Documents/TyLogVault,
# or a Nextcloud folder in ~/Library/CloudStorage. No vault: does nothing.
# CLI: $ANTHORUM_BIN, else `anthorum` on PATH or ~/.local/bin/anthorum; when that build
# is older than `session-log`, the repo's source via `dart run`.
# Project: $ANTHORUM_PROJECT (note ID), else the project note titled TyLog.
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

vault=${ANTHORUM_VAULT_DIR:-}
if [ -z "$vault" ]; then
  home=${HOME:-$USERPROFILE}
  for candidate in "$home/Documents/Anthorum/Vault" \
    "$home/Documents/TyLogVault" \
    "$home"/Library/CloudStorage/*[Nn]extcloud*/TyLogVault; do
    # a vault has notes/; the unsynced ~/Nextcloud/TyLogVault leftover has only settings
    if [ -d "$candidate/notes" ] && { [ -f "$candidate/.anthorum/settings.json" ] || [ -f "$candidate/.tylog/settings.json" ]; }; then vault=$candidate; break; fi
  done
fi
[ -n "$vault" ] && [ -d "$vault" ] || exit 0

args=(session-log "$vault" --repo "$repo" --transcript "$transcript")
if [ -n "${ANTHORUM_PROJECT:-}" ]; then
  args+=(--project "$ANTHORUM_PROJECT")
else
  args+=(--project-title "${ANTHORUM_PROJECT_TITLE:-TyLog}")
fi

cli=${ANTHORUM_BIN:-$(command -v anthorum || true)}
[ -z "$cli" ] && [ -x "$HOME/.local/bin/anthorum" ] && cli=$HOME/.local/bin/anthorum
if [ -n "$cli" ]; then
  "$cli" "${args[@]}"
  status=$?
  [ "$status" -ne 64 ] && exit 0 # 64: this build has no session-log yet
fi
if command -v dart >/dev/null && [ -f "$repo/packages/anthorum_core/bin/anthorum.dart" ]; then
  (cd "$repo/packages/anthorum_core" && dart run bin/anthorum.dart "${args[@]}")
fi
exit 0
