# Anthorum ecosystem

Anthorum keeps the durable knowledge model outside Flutter. A vault is a normal
directory of Typst documents, the metadata contract is public, and the same
core builds deterministic indexes in the mobile app and repository CLI.

The picture of the parts is drawn from the code: [parts.md](parts.md). In short: a box is a folder of Typst pages; `anthorum_core` reads and writes it for the app, the command line and the agent tools alike; the Typst package in `typst/anthorum` (in a box as `_system/anthorum.typ`) carries the metadata of a page; the app and its extension packages draw with `anthorum_ui`.

## Compatibility contract

Vault generation remains `5`. New notes import the helper by its new name:

```typst
#import "/_system/anthorum.typ" as anthorum
```

Notes from before 0.49.1 say `#import "/_system/tylog.typ" as tylog`. That file
stays in every vault, and both names work side by side.

The six labels—`<tylog-note>`, `<tylog-link>`, `<tylog-tag>`,
`<tylog-date>`, `<tylog-attachment>`, and `<tylog-task>`—also remain stable.
Format v1 wraps each value with `schema: 1` and a matching `entity`. Readers
accept both these envelopes and legacy generation-5 values. The portable vault
contract for external producers is [docs/vault-format.md](vault-format.md),
contract v1; article pipelines and bots should pin to that contract. The
metadata encoding details remain in
[the Typst format specification](../spec/tylog-format-v1.md).

A fresh vault receives the facade, theme, export helper, and vendored package
from application assets. Both helpers (`anthorum.typ`, `tylog.typ`) pin
`_system/packages/tylog/0.3.0/lib.typ`, so the official Typst CLI can compile a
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
form is `anthorum.task(text: "...")` because the metadata contract requires a
plain string.

Vaults use this vendored package and do not depend on `@preview` or network
access. The version for everybody else is
[`typst/anthorum`](../typst/anthorum/README.md), published as
`@preview/anthorum`: the same functions and records, with `<anthorum-…>`
labels. The scanner reads both labels. A field added to one is added to the
other (`package_contract_test.dart`), and a published version never changes, so
a change there needs a new version in `typst/anthorum/typst.toml`.
`typst/packages/anthorum-diagram` is the board drawing package, published under
the same name. `tylog` 0.3.0 stays on Universe for old files.
`python3 tool/universe.py check` says whether Universe, or the open request to
it, has the packages as they are here; a release and the nightly run do it too. `copy DIR`
writes the files to submit.

### Flutter-independent core

[`packages/anthorum_core`](../packages/anthorum_core) contains models, storage,
metadata decoding, fallback source parsing, link resolution, deterministic
index and search construction, validation, reports, and pure graph and
Voronoi-treemap layout building. The e-book readers and PDF letter reflow live
there too; the app supplies the PDF letters and renders retained picture
regions. It imports neither Flutter nor `typst_flutter`.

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
`app_mobile.dart` is the home screen: navigation, the editor and view state.
Each job of the screen (audio, import, the repository map) is a class of its
own in `lib/app_mobile/`: a `HomeFlow` with the state only that job has, which
sees the screen through a small interface it names itself (`home_flow.dart`).
`home_host.dart` is the screen's side of those interfaces. No additional state-management package or speculative service
layer is involved.

## Command line

The desktop app installs the CLI as the terminal command `anthorum`
([app folders](app-folders.md)); a separate download is on GitHub Releases
([MCP server](mcp.md), Install without the repo). Every command with its
options is in [commands.md](commands.md), also at
[anthorum.org/commands](https://anthorum.org/commands/). From a checkout, run
it from the core package:

```sh
cd packages/anthorum_core
dart run bin/anthorum.dart --help
```

`anthorum --help` prints the authoritative list. It and
`init` also point to the [anthorum Typst package](https://typst.app/universe/package/anthorum):
vault notes keep importing the vendored facade (offline compile, vault
theme), and files outside a vault use `#import "@preview/anthorum:0.4.0" as anthorum`.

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
- `dedupe <vault> [--apply]` resolves duplicate note ids: imported
  articles with the same text are deleted, daily twins merged, id collisions
  reassigned; dry-run by default. `--apply` needs the app closed and copies
  each page it changes to the app's `backups/` folder. Text above the header
  counts, and a skipped pair is not rewritten by the command or its reindex.

`index` and `doctor` fall back safely when a document fails to compile. A
missing Typst executable is reported as a clear operational error.

## Verification

Typst 0.15.0 or newer and Flutter stable with Dart 3.12 or newer are required.

```sh
make test-core
make test-typst
flutter analyze
flutter test
cargo test --manifest-path packages/anthorum_import_core/Cargo.toml
flutter test integration_test/ci/typst_metadata_test.dart -d macos
flutter build apk --release
flutter build macos --release
```

The native integration test compares normalized Format v1 metadata from the
official CLI and embedded runtime, then verifies fallback indexing on
intentionally malformed source. A release is checked in GitHub Actions
(`ci.yml`, `integration.yml`); `make verify` is an extra run on a Mac.

Private SQLite projections, annotations, and durable revision envelopes already ship; the [database guide](dev/database.md) describes them, note-file authority and projection retry.

Code plugins are deliberately left out; extensions are data packs
([extension packs](extension-packs.md)). (A scoped Rust core does ship today:
`anthorum_import_core` handles import conversion behind the `typst_flutter`
bridge; indexing and validation remain Dart in `anthorum_core`.)
