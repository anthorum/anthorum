#!/bin/bash
# SC.7 / W36.25: installs the lab sync (OLT export into the vault, then Anthorum loans into OLT) to the app folder (workers/lab) and
# loads org.anthorum.lab (every 30 min, --apply). Run again after changing lab_sync.sh, lab_bridge.py, the OLT
# export scripts or the OLT key.
#   tool/install_lab.sh --staff-id N      N = people.id of the staff member the movements are recorded by
# Why copies: ~/Documents is a protected folder and launchd jobs reading it fail with "Operation not permitted"
# (same as install_worker.sh). Off: launchctl bootout gui/$UID/org.anthorum.lab; rm the plist and the workers/lab folder.
set -euo pipefail
SRC="$(cd "$(dirname "$0")" && pwd)"; DEST="$HOME/Library/Application Support/org.anthorum.app/workers/lab"
olt="${OLT_REPO:-$HOME/Documents/GitHub/openlabtwin}"
vault="${ANTHORUM_VAULT:-$HOME/Documents/Anthorum/Vault}"
staff=""; while [ $# -gt 0 ]; do case "$1" in --staff-id) staff="$2"; shift 2;; *) echo "unknown: $1" >&2; exit 2;; esac; done
[[ "$staff" =~ ^[0-9]+$ ]] || { echo "usage: tool/install_lab.sh --staff-id N" >&2; exit 2; }
"$HOME/.local/bin/anthorum" 2>&1 | grep -q "anthorum loans" || { echo "run make install-indexer first" >&2; exit 2; }
python3 -m py_compile "$SRC/lab_bridge.py" "$SRC/vault_files.py" "$olt/scripts/export_tylog.py" "$olt/scripts/db.py"
mkdir -p "$DEST/tool" "$DEST/olt/scripts"
cp "$SRC/lab_sync.sh" "$SRC/lab_bridge.py" "$SRC/vault_files.py" "$DEST/tool/"
cp "$olt/scripts/export_tylog.py" "$olt/scripts/db.py" "$DEST/olt/scripts/"
install -m 600 "$olt/.env" "$DEST/olt/.env"
plist="$HOME/Library/LaunchAgents/org.anthorum.lab.plist"
sed -e "s#@REPO@/tool/lab_sync.sh</string>#$DEST/tool/lab_sync.sh</string><string>--apply</string><string>--staff-id</string><string>$staff</string>#" \
    -e "s#@HOME@#$HOME#g" \
    -e "s#<key>StartInterval</key>#<key>EnvironmentVariables</key><dict><key>ANTHORUM_VAULT</key><string>$vault</string><key>OLT_REPO</key><string>$DEST/olt</string><key>UV_ENV_FILE</key><string>$DEST/olt/.env</string><key>PATH</key><string>/opt/homebrew/bin:$HOME/.local/bin:/usr/bin:/bin</string></dict><key>StartInterval</key>#" \
    "$SRC/launchd/org.anthorum.lab.plist.template" > "$plist"
plutil -lint "$plist" >/dev/null
launchctl bootout "gui/$UID/org.anthorum.lab" 2>/dev/null || true
while launchctl print "gui/$UID/org.anthorum.lab" >/dev/null 2>&1; do sleep 1; done
launchctl bootstrap "gui/$UID" "$plist"
rm -rf "$HOME/.tylog/lab"   # old place (before docs/app-folders.md)
rmdir "$HOME/.tylog" 2>/dev/null || true
echo "installed to $DEST (staff $staff): $(git -C "$SRC" rev-parse --short HEAD 2>/dev/null || echo '?'); log ~/Library/Logs/Anthorum/lab.log"
