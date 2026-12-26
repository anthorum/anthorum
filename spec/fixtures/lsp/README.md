# Language server fixtures (LSP.17)

`vault/` is a small made-up Anthorum vault. Each line of `cases.jsonl` is one
request to `anthorum lsp` against it (zero-based `line`, UTF-16 `character`);
`snapshots/<name>.json` is the recorded answer, with file URIs written as
`vault:///<path>`. `packages/anthorum_core/test/engine/lsp_fixtures_test.dart` replays
every case and compares.

Add a case: add a line to `cases.jsonl`, run
`UPDATE_LSP_SNAPSHOTS=1 dart test test/lsp_fixtures_test.dart` in
`packages/anthorum_core`, read the new snapshot, and commit both. A changed
answer fails the test until the snapshot is updated on purpose.

Every real bug in `anthorum lsp` gets a case here first (same rule as heal
detectors, CONTEXT.md).
