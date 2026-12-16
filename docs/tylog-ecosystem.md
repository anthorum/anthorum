# Anthorum ecosystem

Anthorum keeps the durable knowledge model outside Flutter. A vault is a normal
directory of Typst documents, the metadata contract is public, and the same
core builds deterministic indexes in the mobile app and repository CLI.

```mermaid
flowchart TD
  V["TyLog v5 vault (.typ files)"] --> P["TyLog Typst package 0.1.0"]
  V --> C["anthorum_core"]
  P --> M["Format v1 metadata"]
  M --> I["TypstInspector"]
  I --> F["FlutterTypstInspector"]
  I --> T["CliTypstInspector"]
  C --> CLI["Repository CLI"]
  C --> W["WorkspaceController"]
  W --> UI["Flutter UI"]
```

## Compatibility contract

Vault generation remains `5`. Existing notes retain this import:

```typst
#import "/_system/tylog.typ" as tylog
```

The six labels—`<tylog-note>`, `<tylog-link>`, `<tylog-tag>`,
`<tylog-date>`, `<tylog-attachment>`, and `<tylog-task>`—also remain stable.
Format v1 wraps each value with `schema: 1` and a matching `entity`. Readers
accept both these envelopes and legacy generation-5 values. The portable vault
contract for external producers is [docs/vault-format.md](vault-format.md),
contract v1; article pipelines and bots should pin to that contract. The
metadata encoding details remain in
[the Typst format specification](../spec/tylog-format-v1.md).

A fresh vault receives the facade, theme, export helper, and vendored package
from application assets. The facade pins
`_system/packages/tylog/0.1.0/lib.typ`, so the official Typst CLI can compile a
vault offline. Initialization upgrades only the exact known legacy helper.
Custom helpers and themes are preserved; validation reports a compatibility
warning instead of overwriting them. Versioned package files are managed and
may be repaired from bundled assets.

## Components

### Typst package

[`typst/tylog`](../typst/tylog/README.md) contains the semantic API and the
small default visual layer. `note` emits metadata and its body, with an
optional body transform. `document` owns page, font, and heading styling.
Task and tag views can change without altering metadata. The canonical task
form is `tylog.task(text: "...")` because the metadata contract requires a
plain string.

Registry publication is deferred. Vaults use the vendored package and do not
depend on `@preview` or network access.

### Flutter-independent core

[`packages/anthorum_core`](../packages/anthorum_core) contains models, storage,
metadata decoding, fallback source parsing, link resolution, deterministic
index and search construction, validation, reports, and pure graph and
Voronoi-treemap layout building. It imports neither Flutter nor `typst_flutter`.

`VaultStorage` exposes only safe vault-relative list, stat, read, write,
delete, directory creation, and hash operations. Platform file picking,
materialization, and external opening stay in the Flutter app; import
*conversion* (Markdown, Logseq, Obsidian → Typst) lives in the Rust crate
`anthorum_import_core`, bridged into the app through `typst_flutter`
(`convertMarkdown`, `convertVaultNote`), while the app drives the walking,
writing, and asset copying through `VaultStorage`.

Indexing queries all Typst metadata once per document. The core filters the
six labels and accepts legacy or Format v1 values. If an inspector is absent
or a document fails to compile, the index records a warning and applies the
safe fallback parser. Broken source therefore does not silently erase links
or tasks from derived indexes.

### Runtime adapters and Flutter app

`FlutterTypstInspector` adapts the embedded `TypstCompiler`.
`CliTypstInspector` invokes official Typst 0.15.0 or newer with
`typst eval "query(metadata)"`. Both implement the same `TypstInspector`
contract.

`WorkspaceController` owns vault lifecycle, note source and autosave,
indexing, sync and conflicts, search, validation, and task reconciliation.
`app_mobile.dart` retains dialogs, navigation, file pickers, editor widgets,
and view state. No additional state-management package or speculative service
layer is involved.

## Repository CLI

The first CLI is intentionally repository-local. Run it from the core package:

```sh
cd packages/anthorum_core
dart run bin/anthorum.dart mcp <vault>
dart run bin/anthorum.dart init [vault=.]
dart run bin/anthorum.dart import-contacts --vault <dir> --file <contacts.vcf|contacts.csv> [--write]
dart run bin/anthorum.dart index [vault=.] [--force]
dart run bin/anthorum.dart cluster <vault>
dart run bin/anthorum.dart doctor [vault=.]
dart run bin/anthorum.dart vault-health <vault>
dart run bin/anthorum.dart dedupe <vault> [--apply]
dart run bin/anthorum.dart migrate-mentions <vault> [--apply]
dart run bin/anthorum.dart repair-merges <vault> [--apply] [--only PATH]
dart run bin/anthorum.dart export <file.typ> [output.pdf]
dart run bin/anthorum.dart show <file.typ | note id | title> [--vault DIR] [--width N] [--plain | --color]
dart run bin/anthorum.dart lsp [--stdio] [--syntax-only]
dart run bin/anthorum.dart preview <file.typ> [--port N] [--no-open]
dart run bin/anthorum.dart pack-build --vault <dir> --spec <file.json> --out <file.tylogpack> [--dry-run]
dart run bin/anthorum.dart pack-validate <file.tylogpack>
dart run bin/anthorum.dart eval-links --vault <dir> --gold <file.jsonl> [--ontology]
dart run bin/anthorum.dart eval-links --vault <dir> --sample N --out <file.jsonl>
dart run bin/anthorum.dart export-domain --vault <dir> --id <domain|core> --out <dir> [--class <kind>]
dart run bin/anthorum.dart slm-readiness --vault <dir>
```

`bin/anthorum.dart --help` prints the authoritative list (`_usage`). It and
`init` also point to the [tylog Typst package](https://typst.app/universe/package/tylog):
vault notes keep importing the vendored facade (offline compile, vault
theme), and files outside a vault use `#import "@preview/tylog:0.3.0" as tylog`.

- `init` creates a generation-5 vault and installs its managed Typst files.
- `index` writes `_index/index.json` and `_index/search-index.json.gz`.
- `doctor` prints validation results and exits nonzero only for errors.
- `export` calls official `typst compile` directly.
- `show` prints a note in the terminal, like `glow` for Markdown: title,
  kind, date and tags, then headings, paragraphs wrapped to the terminal
  width, lists, tasks (`[ ]`/`[x]`), code, tables, links and note links. It
  reads the source text only (no Typst compile, no index), so it is instant.
  A note id or exact title is looked up in the vault (`--vault`, else the
  vault around the current folder). Any `.typ` file works, not only vault
  notes: a `#set document(title: ..)` or `#show: template.with(title: ..)`
  title, `#heading(..)`, common `sym.*` characters, and the text passed to
  the writer's own functions (`#entry("2024")[Did X]` shows `2024 · Did X`).
  Colours are on in a terminal and off when
  piped or with `NO_COLOR`; page with `... --color | less -R`.
- `lsp` is a language server for editors (stdio): go to the linked note,
  backlinks, hover, broken-link warnings, `[[` completion, outline. With
  `anthorum-engine` (packages/anthorum_engine) installed beside it, also Typst
  compile errors, completion, hover and definitions; setup per editor in [editors.md](editors.md).
- `preview` shows a Typst file live in the browser (needs `anthorum-engine`);
  a click on a page prints `path:line:column` ([editors.md](editors.md)).
- `dedupe <vault> [--apply]` resolves duplicate note ids: identical imported
  articles are deleted, daily twins merged, id collisions reassigned; dry-run
  by default.

`index` and `doctor` fall back safely when a document fails to compile. A
missing Typst executable is reported as a clear operational error. Standalone
CLI packaging is deferred until this interface has proven stable.

## Verification

Typst 0.15.0 or newer and Flutter stable with Dart 3.12 or newer are required.

```sh
make test-core
make test-typst
flutter analyze
flutter test
cargo test --manifest-path packages/anthorum_import_core/Cargo.toml
flutter test integration_test/pkms_native_test.dart -d macos
flutter build apk --release
flutter build macos --release
```

The native integration test compares normalized Format v1 metadata from the
official CLI and embedded runtime, then verifies fallback indexing on
intentionally malformed source. `make verify` runs the full local gate,
including both release builds.

Private SQLite projections, annotations, and durable revision envelopes already ship; note-file authority and projection retry are described in [PLAN](../PLAN.md#persistence-and-retrieval).

Package registry support in the embedded runtime, app relocation,
filesystem watchers, servers, plugins, and other P2 platform work are
deliberately deferred. (A scoped Rust core does ship today:
`anthorum_import_core` handles import conversion behind the `typst_flutter`
bridge; indexing and validation remain Dart in `anthorum_core`.)
