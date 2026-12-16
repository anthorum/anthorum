#!/bin/bash
# Drive an isolated Anthorum Mac window: activate it, then a guarded HID click.
# usage: tool/mac_drive/mtap.sh <pid> <x> <y> [shot.png] [wait-seconds] [holdMs|r]
# x y are window points (= pixels/2 of a `screencapture -o -l<wid>` shot).
# hclick refuses when the window is off screen or another window covers the
# point, so a click never lands in another app. Per-PID posting (postToPid)
# no longer reaches Flutter windows (FR.M1, 2026-12-03).
set -u
D=$(cd "$(dirname "$0")" && pwd); B=${TMPDIR:-/tmp}/tylog-mac-drive
mkdir -p "$B"
for t in hclick wins; do
  [ "$B/$t" -nt "$D/$t.swift" ] || swiftc -O "$D/$t.swift" -o "$B/$t" || exit 1
done
P=$1
W=$("$B/wins" "$P" | awk '$3==1 && $6>100{print $1; exit}')
osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $P) to true" || exit 1
sleep 0.4
[ -n "$W" ] || W=$("$B/wins" "$P" | awk '$3==1 && $6>100{print $1; exit}')
[ -n "$W" ] || { echo "REFUSED: no on-screen window for pid $P"; exit 2; }
"$B/hclick" "$P" "$W" "$2" "$3" ${6:-} || exit 1
if [ -n "${4:-}" ]; then sleep "${5:-1.5}"; screencapture -x -o -l"$W" "$4"; fi
