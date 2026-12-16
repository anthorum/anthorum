# What to learn from Tinymist (2026-12-15)

Andre (13:08): "we have our own set of self-healing and improvement. If we
can gain something from capturing best practices on the example of Tinymist,
we must do it, and it will help the main app."

Read from Tinymist's own docs and code (`docs/tinymist/principles.typ`,
`overview.typ`, `feature/*.typ`, `docs/thinking-ide.md`, `AGENTS.md`,
`crates/tinymist-query`, `crates/tinymist-lint`, `crates/tinymist-tests`,
main branch 2026-12-15). We take ideas, not code.

## Practices and what we do with them

| # | Tinymist practice | In `tylog lsp` / `tylog-engine` | In the app (doctor, heal, index) |
|---|---|---|---|
| 1 | **Analysis levels.** A request is answered at the cheapest level that can: syntax (one file), semantic (several files), stateful (a compiled document). It only climbs when it must. | Vault answers are syntax level (no compile); the engine is asked only when the vault layer has no answer. Keep it that way for every new feature. | Tag every heal detector with its level: source-only, index, compile. Run source-only checks on every save, index checks after indexing, compile checks in the background. |
| 2 | **Syntax-only mode** for weak machines: 15 MB instead of 2.7 GB on a 200-page document, losing only compile features. | `tylog lsp --syntax-only`: do not start the engine. | A battery / low-memory mode on phones (P30) that skips compile-level checks and keeps source-level self-healing. |
| 3 | **One owner per resource.** The compile actor alone owns the `World`; the render actor owns the render cache; they talk over channels. | Done: the engine is its own process and owns the `World`. | Heal writes go through the same single write path as user edits (no second writer on a note), so a heal never races an edit or a sync. |
| 4 | **Incremental compile with bounded memory**: reuse unchanged files, evict old cache entries. | Done: `FileStore::reset` + `comemo::evict(10)` per check. Add a memory test on a large vault. | Same rule for the app's index: re-scan only changed notes (already, via fingerprints); add a memory budget test. |
| 5 | **Diagnostics from several sources, one list**, each with its source; lint "on save" or "on type" is a setting. | Done: `typst` and `tylog` diagnostics merged. Add a `lint.when` setting. | One catalogue of problem codes (`PkmsProblem.code` + `fix`) shared by `tylog doctor`, `vault-health`, the app and the editor, so a problem has the same name and fix text everywhere. |
| 6 | **Quick fixes are code actions**, and linter messages carry hints. | Expose heal fixes as LSP code actions ("create note", "relink to X", "fix date"). | The heal actions become the single implementation behind the app's Fix button, `tylog heal --apply` and the editor's quick fix. |
| 7 | **Snapshot tests from fixture folders**: one folder per feature, `case.typ` next to its recorded answer; sample workspaces for end-to-end tests. | `spec/fixtures/lsp/<feature>/*.typ` with recorded JSON answers; a small sample vault for end-to-end runs. | Every real breakage that heal repairs becomes a fixture first (we already do this for links in `spec/fixtures/links/cases.jsonl`); detectors are tested against the whole fixture set. |
| 8 | **Deterministic test worlds**: in-memory files, embedded fonts only, no network. | Engine flags `--no-system-fonts` and offline packages for tests and CI. | App tests already use made-up vaults; add embedded-fonts-only compile tests so screenshots and goldens do not depend on the machine. |
| 9 | **Reproducible fonts**: turn off system fonts and give font paths, so preview and export match on every machine. | `--font-path` and `--no-system-fonts` on the engine; read the vault's own font folder by default. | The app and the CLI use the same font set for a vault, so a PDF from the phone and from the Mac look the same. |
| 10 | **Project model**: which file is the main one for an included file, kept as a compile history (`tinymist.lock`). | Our vault already knows this: a thesis Document's chapters belong to its main file. The engine compiles the owning main for an included file. | Same in the app's preview of a chapter. |
| 11 | **Optional features behind build flags; thin editor extensions.** The server does the work; the VS Code extension only adds tools. | Package downloads, preview, export as cargo features; VS Code and Zed extensions (LSP.11) stay thin. | Matches the core/extensions plan (CX): the core stays small, the rest is optional. |
| 12 | **A command system** over `workspace/executeCommand` (export, pin main, templates). | `tylog.export`, `tylog.newNote`, `tylog.today`, `tylog.heal` commands. | The same names as the app's short commands. |
| 13 | **Version follows Typst**: the minor version matches Typst's; nightly builds are odd patches. | Engine reports its Typst version (`--version`). | A guard test: the app (`typst_flutter`) and the engine use the same Typst version, so a note never compiles in one and fails in the other. |
| 14 | **Zero warnings, small checks first**: CI denies warnings, runs fmt and clippy; contributors run the smallest test that covers the change. | Add `cargo fmt --check` and `cargo clippy -D warnings` for the engine in CI. | Already our rule for Dart (`flutter analyze`). |

Not taken: their type checker and static analysis (years of work; `typst-ide`
covers the basics), the debugger (DAP), the Typst test runner, hook scripts.

## Steps

- [x] LSP.15 heal fixes as quick fixes (code actions) in `tylog lsp` (6, 5)
- [x] LSP.15b one problem-code catalogue for CLI, app and editor: `problemTitles` in `tylog_core` (`problem_codes.dart`); the app's health texts read it, `tylog lsp` uses `broken-link` like the index; `problem_codes_test.dart` fails on an unlisted code
- [x] LSP.16 `--syntax-only` for `tylog lsp`
- [x] LSP.16b battery mode for the app's checks (2)
- [x] LSP.17 fixture snapshot tests for the language server and a sample vault (7): `spec/fixtures/lsp/` (made-up vault, `cases.jsonl`, `snapshots/`), replayed by `lsp_fixtures_test.dart`
- [x] LSP.18 engine: `--font-path`, `--no-system-fonts`, vault `_system/fonts`; fmt and clippy in `make test-core`; offline packages: vault `_system/packages` first, `--package-path`, `--offline` (8, 9, 14)
- [x] LSP.19 guard test: app and engine on the same Typst version (13)
- [x] LSP.20 `workspace/executeCommand`: export, new note, today, heal (12)
- [x] HEAL.1 tag heal detectors by level (`HealLevel` source, vault, compile; `detectHeal(levels:)`); editor quick fixes never wait on a compile. The app keeps auto-applying only on its 15-minute run: applying on every save would rewrite text while the person types (1)
- [x] HEAL.2 heal writes through the single write path (3): checked, already true. App heal edits go through `mutateNote` (the editor's queue); a created page never overwrites; editor quick fixes are a WorkspaceEdit the editor applies itself
- [x] HEAL.3 rule: every repaired breakage gets a fixture first (7); `heal_levels_test.dart` fails when a detector has no tier, no level, or no test naming it
