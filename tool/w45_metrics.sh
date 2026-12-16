#!/bin/bash
# Wave 45 metrics (prevention at source), no LLM. Optional: W45_INDEX=<index.json> for dead-link groups.
set -u
cd "$(dirname "$0")/.." || exit 1

row() { printf '%-26s %-12s (target %s)\n' "$1" "$2" "$3"; }
pass() { "$@" >/dev/null 2>&1 && echo pass || echo FAIL; }

corpus=spec/fixtures/links/cases.jsonl
row corpus_rows "$(grep -c . "$corpus")" '>=30'
row corpus_known "$(grep -c '"known": true' "$corpus")" 'listed in W45.17a'
row corpus_todo "$(grep -c '"todo"' "$corpus")" '0'
row rust_link_fixtures "$(pass cargo test -q --manifest-path packages/anthorum_import_core/Cargo.toml link_fixtures)" pass
row rust_header_parity "$(pass cargo test -q --manifest-path packages/anthorum_import_core/Cargo.toml header_fixture_parity)" pass
row dart_link_fixtures "$(cd packages/anthorum_core && pass dart test test/link_fixtures_test.dart)" pass
row dart_header_fixture "$(cd packages/anthorum_core && pass dart test test/header_fixture_test.dart)" pass
row redirect_writers "$(grep -l redirectDecisionSource lib/workspace_controller.dart lib/workspace_note_merge.dart lib/workspace_note_rename.dart packages/anthorum_core/bin/anthorum.dart 2>/dev/null | wc -l | tr -d ' ')/4" '4/4'
row doc_topics "$(for p in 'tylog:auto-related' 'source: "redirect"'; do grep -qF -- "$p" docs/vault-format.md && echo x; done | wc -l | tr -d ' ')/2" '2/2'
if [[ -n "${W45_INDEX:-}" ]]; then
  uv run --no-project python tool/dead_links.py "$W45_INDEX" --top 0
fi
