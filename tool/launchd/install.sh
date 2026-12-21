#!/bin/bash
# Renders the launchd templates for this user into ~/Library/LaunchAgents.
# Does not load them: run `launchctl bootstrap gui/$(id -u) <plist>` yourself.
# Usage: install.sh [name ...]   (default: cluster enrich indexer)
# ANTHORUM_VAULT picks the vault (default ~/Documents/Anthorum/Vault). Paths: docs/app-folders.md.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
dest="$HOME/Library/LaunchAgents"
app="$HOME/Library/Application Support/org.anthorum.app"
vault="${ANTHORUM_VAULT:-$HOME/Documents/Anthorum/Vault}"
mkdir -p "$dest" "$HOME/Library/Logs/Anthorum" "$app"
names=("$@"); [ ${#names[@]} -gt 0 ] || names=(cluster enrich indexer)
for n in "${names[@]}"; do
  sed -e "s#@REPO@#$repo#g" -e "s#@APP@#$app#g" -e "s#@VAULT@#$vault#g" -e "s#@HOME@#$HOME#g" "$here/org.anthorum.$n.plist.template" > "$dest/org.anthorum.$n.plist"
  plutil -lint "$dest/org.anthorum.$n.plist" >/dev/null
  echo "wrote $dest/org.anthorum.$n.plist"
done
