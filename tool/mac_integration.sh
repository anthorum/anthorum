#!/usr/bin/env bash
# Feature: ci
# The integration tests that need a Mac, on GitHub's (integration.yml) and on
# our own (tool/mac_release.py). Every file runs, also after a failure.
set -uo pipefail
cd "$(dirname "$0")/.."
status=0
# The one core test that needs a Mac: the name a repair is signed with.
(cd packages/anthorum_core && dart test test/heal/heal_host_test.dart) || status=1
for t in integration_test/ci/*_test.dart; do
  echo "::group::$t"
  # One hung test must not eat the whole job (10 min each).
  if ! perl -e 'alarm shift; exec @ARGV' 600 flutter test "$t" -d macos -r expanded; then
    echo "::error::$t failed"; status=1
  fi
  echo "::endgroup::"
done
exit $status
