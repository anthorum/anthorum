#!/bin/bash
# Opens a real Zed (Linux) with this extension on a made-up page and waits until the
# server has started and answered. Needs: the extension built (cargo build --release
# --target wasm32-wasip2), xvfb and a software Vulkan driver.
#
#   editors/zed/test/run.sh /path/to/zed [/folder/with/anthorum]
#
# Without the second one the extension has to download the last release itself.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
zed=$1
home=$(mktemp -d)
export HOME=$home XDG_DATA_HOME=$home/data XDG_CONFIG_HOME=$home/config XDG_CACHE_HOME=$home/cache
[ -z "${2:-}" ] || export PATH="$2:$PATH"
from=${2:-$home}  # where this run's server has to come from, not one left by another run
into=$XDG_DATA_HOME/zed/extensions/installed/anthorum-lsp
mkdir -p "$into" "$XDG_CONFIG_HOME/zed" "$home/vault/.anthorum" "$home/vault/notes"
cp "$here/target/wasm32-wasip2/release/anthorum_lsp.wasm" "$into/extension.wasm"
# What Zed's own builder adds to the manifest.
version=$(sed -n 's/^zed_extension_api = "\(.*\)"/\1/p' "$here/Cargo.toml")
{ cat "$here/extension.toml"; printf '\n[lib]\nkind = "Rust"\nversion = "%s"\n' "$version"; } > "$into/extension.toml"
cat > "$XDG_CONFIG_HOME/zed/settings.json" <<'S'
{
  "auto_install_extensions": { "typst": true },
  "languages": { "Typst": { "language_servers": ["anthorum", "!tinymist"] } },
  "session": { "trust_all_worktrees": true },
  "telemetry": { "diagnostics": false, "metrics": false },
  "auto_update": false
}
S
echo '{}' > "$home/vault/.anthorum/settings.json"
echo 'A link to #anthorum.ref-note("ship")[Ship].' > "$home/vault/notes/Trip.typ"
log=$XDG_DATA_HOME/zed/logs/Zed.log
ZED_ALLOW_EMULATED_GPU=1 xvfb-run -a "$zed" "$home/vault" "$home/vault/notes/Trip.typ" > "$home/out.txt" 2>&1 &
trap 'pkill -P $! 2>/dev/null || true; kill $! 2>/dev/null || true' EXIT
for _ in $(seq 90); do
  sleep 2
  kill -0 $! 2> /dev/null || break  # Zed ended
  # The engine is a child of the server, started once the server has read the vault.
  if pgrep -f "$from.*/anthorum lsp" > /dev/null && pgrep -f "$from.*/anthorum-engine" > /dev/null; then
    echo "Zed runs: $(pgrep -af "$from.*/anthorum lsp")"
    exit 0
  fi
done
echo "Zed did not start the server"
for file in "$log" "$home/out.txt"; do
  echo "== $file"
  tail -n 60 "$file" || true
done
ps -eo args | grep -i -e zed -e anthorum || true
exit 1
