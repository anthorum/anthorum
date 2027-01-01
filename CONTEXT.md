# Anthorum Knowledge Model

Anthorum is a research logbook where notes, concepts, evidence, and arguments share one graph without losing the identity of external material or prior edits.

## Current status

The version is in `pubspec.yaml`, what changed in `CHANGELOG.md`. How the parts fit together (packages, features, folders of a box) is drawn from the code in [docs/parts.md](docs/parts.md); what each feature is and where its files are is in `design/features.json`.

## Open work

Planned work is on the vault board "Anthorum roadmap board": `python3 tool/roadmap.py next`. Detail is in `docs/plans/activity-plan.md`, goals in `docs/ROADMAP.md`. Nothing open is kept on this page.

## Engineering rules

- Self-healing: a new heal detector gets a fixture test of the real breakage first, then an entry in `detectorTier` and `detectorLevel` (source, vault or compile); `heal_levels_test.dart` enforces both. Editor requests run source and vault levels only, a phone that repairs only source ones. Formatting checks (`heal_format.dart`) wrap `page_format.dart`; a fix chosen in Incoming is logged the same way.
- `anthorum lsp`: a bug or a new feature gets a case in `spec/fixtures/lsp/cases.jsonl` with its recorded snapshot (`UPDATE_LSP_SNAPSHOTS=1`, see that folder's README).
- A long page of plain text is edited in `VirtualPlainEditor`, one field per line; a selection over several lines belongs to the page (`lib/widgets/plain_page_selection.dart`).
- The desktop app stays in the tray or menu bar when closed, and installs Finder Quick Look, Linux thumbnails, and Windows Explorer thumbnails and preview (`lib/cli_setup.dart`, `docs/app-folders.md`).
- Keep transient shell and graph status in overlays; use AnimatedSize only for docks that reserve space, and settle animations before tapping them.
- Default Flutter-test startup suppresses database and updater side effects; injected fixture vaults are supported.
- Keep macOS unsandboxed until persistent security-scoped bookmarks support folder access; App Store delivery needs that work.
- Measure CPU, exact bytes, and sync decisions before diagnosing hangs or lost text; external-vault claims require observations.
- Use root-isolate and Flutter frame timings for Flutter jank; gfxinfo decor counts do not establish it.
- Article producers preserve LLM links, use the auto-related marker, read gzip/plain indexes safely, and emit five-stage status.
- Day-log enrichment (`tool/enrich_worker.py`, `ai.json` `tasks.enrich`) only writes the note's record in `_system/enrich/by-folder/<note folder>/mentions.json` (one file per folder, `tool/enrich_store.py`; old per-note files under `_system/enrich/mentions/` are read and bundled), keyed by `content_sha` (the complete note, ignoring trailing whitespace). The model's `entity` id is a hint the app's resolver must verify, never a link; only the app writes into notes.
- Bump the index version when parsing changes cached semantics.
- Folded text keeps its characters (tiny, transparent; newlines drawn as zero-width spaces; widgets shrunk): the editor's span length must equal the controller text, and offsets must not move. Never edit text the user cannot see; unfold first.
- Work done per editor keystroke must be linear in the note size; check long imported pages (2,000 blocks) with `test/editor/outline_perf_test.dart`.
- Only Nextcloud propagates child changes into folder ETags; plain WebDAV must list fully.
- Bulk database work must not publish revisions, and FTS deletes by `node_id` (UNINDEXED) scan the whole table: batch them.
- Normal profile installs preserve the production app only with its release keystore; isolate integration drive with the optional `.profiletest` suffix.
- Device editor replay includes cold startup and delayed save; report tooling failures instead of suppressing them.
- Improve existing mechanisms before changing formats, trace every consumer, and review delegated edits.
- Keep Room databases reachable in release builds and preserve the hidden macOS window lifecycle.
- Verify the packaged native library against the source build, beyond the setup stamp.
- Use the Node/Edge/Source/Revision vocabulary below and preserve original bytes and unknown properties during edits.
- Measure import, extraction, and embedding throughput separately; synthetic chunks do not establish extraction throughput.
- Record dated hardware, seven-day use, and publication evidence; DONE requires every acceptance item, WAIVED needs an explicit dated waiver, and P26 starts after P12 passes.
- Keep private source/query text, credentials, and raw corpus evidence out of Git unless explicitly redacted.
- Foreground the correct macOS window for runtime checks and distinguish fixture evidence from real-vault observations.
- Keep public methods on classes when splitting Dart files, use the existing State shim, and put part directives after imports and exports.
- Report results concisely in plain language and follow task-specific verdict limits.

Local gates: `test/editor/rich_editor_test.dart`, `test/app_shell/widget_test.dart`, `test/graph/graph_test.dart`, `test/app_shell/archive_release_test.dart`, `test/audio/background_completion_test.dart`, and `test/app_shell/release_config_test.dart`; device frame metrics: `integration_test/support/editor_frame_metrics.dart`. Human visual acceptance of Timeline Read and Maintenance remains separate. The active plan is `docs/plans/activity-plan.md`.

## Language

**Node**:
An addressable knowledge record with a stable identity and a type. Notes, concepts, claims, tasks, people, and works are node types.
_Avoid_: Page, block, graph mode

**Edge**:
An addressable typed relationship between two nodes. Its validity period describes the relationship, independently of when Anthorum stored it.
_Avoid_: Link record, diagram line

**Structure map**:
The graph map of notes that are part of something, drawn as a tree from `part_of`. It is a reading of the vault and never changes files.
_Avoid_: Hierarchy view, outline

**Source**:
External evidence with a stable identity, such as a document, book, article, recording, or dataset. Changes to its bytes create source versions without changing that identity.
The provenance property named `source` on a note means origin, not this term. A graph node's note kind is `GraphNode.noteKind`. A graph map is not a Source.
_Avoid_: Attachment, note

**Item**:
Anything that arrives in the vault or the app: a note, day, screenshot, voice note, article, idea, event, or an external booking or mail. Carries origin and derivation.
_Avoid_: entry, record

**Attention**:
Where an Item stands for the human: new, kept, acted, archived. Separate from domain progress.
_Avoid_: status, inbox state

**Decision**:
One human action on an Item or a suggested link, written as one append-only row; ignoring counts.
_Avoid_: feedback, event

**Revision**:
An immutable record of a change to an authoritative entity. Parent revisions express history and concurrency; wall-clock time does not choose a winner.
_Avoid_: Backup, autosave copy
