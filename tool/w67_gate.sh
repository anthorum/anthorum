#!/bin/bash
# Gates for Wave 67 tasks (run by tool/wave_loop.sh 67, outside the codex sandbox).
#   tf-core <test>    test-first, anthorum_core: analyze clean, the test FAILS on an
#                     assertion or the UnimplementedError stub, and it compiles;
#                     TF_ALSO=<pattern> in the row's gate also accepts a failure on
#                     an error the code throws on purpose (W64.14)
#   core <test>...    anthorum_core: analyze clean, the given tests + test/table pass
#   tf <test>         test-first, app: same rule as tf-core with flutter
#   check <test>      app: the given test passes as written (no fails-first)
#   typst             compile every typst/packages/anthorum-diagram/*/tests/*.typ with the CLI, then tool/diagram_goldens.sh
#   tf-py <cmd...>   test-first for a python test: <cmd> (e.g. python3 -m pytest f.py) FAILS on an assertion
#   py <cmd...>       python test as written: <cmd> passes
#   app <test>...     app: analyze clean; given tests + test/w49 test/w50 test/w52
#                     test/w53 + rich_editor_test pass
# Every mode starts with the free-space guard (tool/disk_guard.sh).
set -u
cd "$(dirname "$0")/.." || exit 1
bash tool/disk_guard.sh || { echo "FAIL: disk guard"; exit 1; }
mkdir -p .w67-logs
log="$PWD/.w67-logs/_gate.txt"
mode="${1:?mode}"
shift

# A hung test must not stall the lane: every test run is cut after GATE_TIMEOUT seconds.
limit() { perl -e 'alarm shift; exec @ARGV' "${GATE_TIMEOUT:-600}" "$@"; }
# One Flutter tree at a time across lanes and worktrees (the Mac must not overload).
LOCK=/tmp/tylog-flutter-gate.lock
case "$mode" in tf|check|app)
  until mkdir "$LOCK" 2>/dev/null; do sleep 5; done
  trap 'rmdir "$LOCK" 2>/dev/null' EXIT ;;
esac

fails_first() {
  if "$@" > "$log" 2>&1; then
    echo "FAIL: the new test passes before the fix (it proves nothing)"
    return 1
  fi
  if grep -qE "Failed to load|Compilation failed|Error: " "$log" && ! grep -qE "Expected:|UnimplementedError${TF_ALSO:+|$TF_ALSO}" "$log"; then
    echo "FAIL: the test does not compile:"
    grep -E "Error|error" "$log" | head -15
    return 1
  fi
  if ! grep -qE "Expected:|UnimplementedError${TF_ALSO:+|$TF_ALSO}" "$log"; then
    echo "FAIL: the test fails for another reason:"
    tail -25 "$log"
    return 1
  fi
  echo "ok: test fails first as intended"
  grep -m3 -E "Expected:|UnimplementedError${TF_ALSO:+|$TF_ALSO}" "$log"
}

case "$mode" in
  tf-py)
    if limit "$@" > "$log" 2>&1; then echo "FAIL: the new test passes before the fix (it proves nothing)"; exit 1; fi
    if grep -qE "AssertionError|^E +assert|NotImplementedError" "$log" && ! grep -qE "ModuleNotFoundError|ImportError|SyntaxError|NameError" "$log"; then
      echo "ok: test fails first as intended"; grep -m3 -E "AssertionError|^E +assert|NotImplementedError" "$log"
    else echo "FAIL: the test fails for another reason:"; tail -25 "$log"; exit 1; fi ;;
  py)
    limit "$@" ;;
  tf-core)
    (cd packages/anthorum_core && dart analyze lib test) || exit 1
    (cd packages/anthorum_core && fails_first limit dart test "$@") ;;
  core)
    (cd packages/anthorum_core && dart analyze lib test && limit dart test "$@" test/table) ;;
  tf)
    flutter analyze lib test || exit 1
    fails_first limit flutter test "$@" ;;
  check)
    # A check row: the test is expected to pass as written (it proves an
    # existing behaviour); a red result is a finding, not a failed worker.
    # W67.D3 passed check with an analyzer error in lib (broken import).
    flutter analyze lib test || exit 1
    limit flutter test "$@" ;;
  app)
    flutter analyze lib test &&
      limit flutter test "$@" test/w49 test/w50 test/w52 test/w53 test/w55 test/w56 $([ -d test/w57 ] && echo test/w57) test/w58 $([ -d test/w59 ] && echo test/w59) $([ -d test/w60 ] && echo test/w60) $([ -d test/w67 ] && echo test/w67) $([ -d test/design ] && echo test/design) test/rich_editor_test.dart ;;
  typst)
    rc=0
    for t in typst/packages/anthorum-diagram/*/tests/*.typ; do
      limit typst compile --root . "$t" "/tmp/w67-$(basename "$t" .typ).pdf" || { echo "FAIL: $t"; rc=1; }
    done
    bash tool/diagram_goldens.sh || rc=1
    exit $rc ;;
  *)
    echo "unknown mode $mode" >&2
    exit 1 ;;
esac
