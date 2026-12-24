#!/usr/bin/env bash
# Run a long command and print little: the result when it passes, everything
# that matters when it fails. The full output goes to a file.
#
#   tool/quiet.sh flutter test test/foo_test.dart
#
# Exits with the command's own status. Logs: $QUIET_DIR, else $TMPDIR/anthorum-quiet.
[ $# -gt 0 ] || { echo "usage: tool/quiet.sh <command> [args...]" >&2; exit 2; }

dir=${QUIET_DIR:-${TMPDIR:-/tmp}/anthorum-quiet}
mkdir -p "$dir" || exit 2
log=$dir/$(date +%Y%m%d-%H%M%S)-$$.log

start=$SECONDS
"$@" >"$log" 2>&1
status=$?
took=$((SECONDS - start))
lines=$(($(wc -l <"$log")))

# Test runners redraw one line with \r.
plain() { tr '\r' '\n' <"$log"; }

if [ "$status" -eq 0 ]; then
  plain | grep -v '^[[:space:]]*$' | tail -n 3
  echo "quiet: passed in ${took}s, $lines lines in $log"
else
  # Only the progress lines of `flutter test` and `dart test` that report no
  # failure are left out. The last one stays: it holds the totals.
  plain | awk '
    /^([0-9]+:)?[0-9][0-9]:[0-9][0-9] \+[0-9]+( ~[0-9]+)?( -[0-9]+)?: / && !/\[E\]/ { held = $0; next }
    { print; if (/\[E\]/) held = "" }
    END { if (held != "") print held }
  '
  echo "quiet: FAILED (exit $status) in ${took}s, $lines lines in $log"
fi
for told in nearby thread_size; do python3 "$(dirname "$0")/$told.py" 2>/dev/null; done
exit "$status"
