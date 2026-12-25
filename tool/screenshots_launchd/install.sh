#!/bin/bash
# Installs the screenshot job: copies the wrapper, runs one pass, then loads org.anthorum.screenshots if it passed.
# Undo: launchctl bootout gui/$UID/org.anthorum.screenshots, then move the plist out of ~/Library/LaunchAgents.
set -euo pipefail
SRC="$(cd "$(dirname "$0")" && pwd)"; DEST="$HOME/Library/Application Support/org.anthorum.app/workers"
PLIST="$HOME/Library/LaunchAgents/org.anthorum.screenshots.plist"
[ -e "$PLIST" ] && { echo "already installed: $PLIST"; exit 1; }
mkdir -p "$DEST" "$HOME/Library/Logs/Anthorum"
cp "$SRC/run_once.sh" "$DEST/screenshots_run_once.sh"
/bin/bash "$DEST/screenshots_run_once.sh"
sed "s#@HOME@#$HOME#g" "$SRC/org.anthorum.screenshots.plist" > "$PLIST"
launchctl bootstrap "gui/$UID" "$PLIST"
launchctl list | grep org.anthorum.screenshots
