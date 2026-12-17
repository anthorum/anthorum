#!/bin/bash
# Gates for Wave 50 tasks (run by tool/wave_loop.sh 50, outside the codex sandbox).
#   tf-core <test>    test-first, anthorum_core: analyze clean, the test FAILS on an
#                     assertion or the UnimplementedError stub, and it compiles
#   core <test>...    anthorum_core: analyze clean, the given tests pass
#   tf <test>         test-first, app: same rule as tf-core with flutter
#   app <test>...     app: analyze clean; given tests + test/w50 + test/w49 +
#                     rich_editor_test pass
set -u
cd "$(dirname "$0")/.." || exit 1
mkdir -p .w50-logs
log="$PWD/.w50-logs/_gate.txt"
mode="${1:?mode}"
shift

fails_first() {
  if "$@" > "$log" 2>&1; then
    echo "FAIL: the new test passes before the fix (it proves nothing)"
    return 1
  fi
  if grep -qE "Failed to load|Compilation failed|Error: " "$log" && ! grep -qE "Expected:|UnimplementedError" "$log"; then
    echo "FAIL: the test does not compile:"
    grep -E "Error|error" "$log" | head -15
    return 1
  fi
  if ! grep -qE "Expected:|UnimplementedError" "$log"; then
    echo "FAIL: the test fails for another reason:"
    tail -25 "$log"
    return 1
  fi
  echo "ok: test fails first as intended"
  grep -m3 -E "Expected:|UnimplementedError" "$log"
}

case "$mode" in
  tf-core)
    (cd packages/anthorum_core && dart analyze lib test) || exit 1
    (cd packages/anthorum_core && fails_first dart test "$@") ;;
  core)
    (cd packages/anthorum_core && dart analyze lib test && dart test "$@") ;;
  tf)
    flutter analyze lib test || exit 1
    fails_first flutter test "$@" ;;
  app)
    flutter analyze lib test &&
      flutter test "$@" test/w50 test/w49 test/rich_editor_test.dart ;;
  *)
    echo "unknown mode $mode" >&2
    exit 1 ;;
esac
