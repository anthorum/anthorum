# Code audit: Anthorum at e1eb3cf (release 0.50.1)

Read only. No files in the repo were changed (`git status` clean). The full test suite and builds were not run. `flutter analyze` was run and reports no issues. Git history here is shallow (562 commits, December only), so file ages are not used.

## Short answer

- The base ideas are sound. Plain files are the truth. The core package has no Flutter dependency. Peer-to-peer reuses the same sync engine as Nextcloud.
- The app side is weak in structure. A few Dart libraries are very large. Folders under `lib/` import each other in both directions.
- Extensions hide menu entries. They do not remove code. Every feature is compiled in and maintained.
- The repo holds three products: the app, a set of Python workers that do app work on the Mac, and an agent-operations system (plans, gates, maps, audits).
- For one developer, the main cost is breadth, not code quality.

## 1. Size and shape

5,336 tracked files, 64 MB of tracked content.

| Area | Files | Lines (all text) |
|---|---|---|
| design/ | 680 | 288,621 (mostly frame JSON) |
| test/ | 858 | 172,329 |
| packages/ | 804 | 169,380 |
| lib/ | 426 | 153,245 |
| docs/ | 1,593 | 96,652 (1,330 files in docs/plans) |
| tool/ | 524 | 57,279 |
| integration_test/ | 46 | 8,266 |

Production Dart in `lib/` and `packages/` (no generated files, no tests): **664 files, 222,149 lines**. 43 files are over 1,000 lines, 11 over 2,000, 3 over 3,000.

### lib/ and packages/

| Area | Lines | Test lines that import it | Ratio |
|---|---|---|---|
| lib/widgets (168 files) | 51,583 | 50,698 | 1.0 |
| lib/ flat files (91) | 32,607 | 56,772 | 1.7 |
| lib/app_mobile (28) | 15,954 | 0 direct (it is `part of`; tested through widget tests) | n/a |
| lib/database (incl. 10,385 generated) | 13,264 | 10,467 | 3.6 (hand-written) |
| lib/rich_editor | 10,722 | 582 direct (also tested through `rich_editor.dart`) | n/a |
| lib/table | 7,741 | 19,713 | 2.5 |
| lib/nextcloud_sync (+ `nextcloud_sync.dart` 1,601) | 6,148 | 4,363 | 0.7 |
| lib/p2p | 3,199 | 3,073 | 1.0 |
| lib/scan | 2,298 | 656 | 0.3 |
| lib/pdf | 1,797 | 2,196 | 1.2 |
| lib/retrieval | 1,719 | 3,168 | 1.8 |
| lib/github | 1,413 | 3,886 | 2.8 |
| packages/anthorum_core (lib+bin) | 67,878 | 53,614 | 0.8 |
| packages/button_walk (UI tester) | 6,385 | 2,598 | 0.4 |
| packages/typst_flutter (Dart) | 6,846 (3,050 generated) | 56 | ~0 |
| packages/anthorum_scan | 2,106 | 579 | 0.3 |
| packages/anthorum_audio | 913 | 881 | 1.0 |

Ratios are rough. They count whole test files by their imports. Overall Dart test lines are about equal to production lines (224k plus 8k integration).

### Other languages

| Language | Where | Lines |
|---|---|---|
| Rust | typst_flutter bridge | 7,227 (3,008 generated) |
| Rust | anthorum_import_core | 3,794 |
| Rust | anthorum_engine | 1,131 |
| Rust | tool/ (launcher, shell, spikes) | 1,585 |
| Python | tool/ (incl. tests) | 32,949 |
| Python | design/, test/, site/ | 3,744 |
| Shell | tool/ | 4,305 |
| Kotlin | android (SafBridge 1,058) | 2,695 |
| Swift / C++ | macos, ios / windows | ~600 / ~870 |
| Typst | typst/, assets/ | ~2,800 |
| Arduino, browser, site HTML/CSS | | ~400, 59, ~240 |

### 20 largest hand-written source files

| Lines | File |
|---|---|
| 4,675 | lib/app_mobile.dart |
| 3,663 | packages/anthorum_core/bin/anthorum.dart |
| 3,543 | lib/widgets/whiteboard.dart |
| 3,317 | tool/test_transcribe_worker.py |
| 2,900 | lib/rich_editor/editing_controller.dart |
| 2,643 | packages/anthorum_import_core/src/vault_import.rs |
| 2,585 | packages/anthorum_core/lib/src/repo_map.dart |
| 2,566 | packages/anthorum_core/lib/src/scanner.dart |
| 2,446 | lib/app_mobile/enrich_flow.dart |
| 2,381 | packages/anthorum_core/bin/mcp.dart |
| 2,209 | lib/graph.dart |
| 2,129 | lib/workspace_controller.dart |
| 2,024 | lib/widgets/entity_board.dart |
| 1,899 | lib/scan/scan_screens.dart |
| 1,775 | lib/rich_editor/editor_widgets.dart |
| 1,703 | lib/rich_editor/document_model.dart |
| 1,693 | tool/transcribe_worker.py |
| 1,677 | lib/nextcloud_sync/path_sync.dart |
| 1,615 | packages/anthorum_core/lib/src/enrich.dart |
| 1,574 | lib/app_mobile/home_panes.dart |

## 2. Architecture

### Layers

1. **Files** (`.typ` notes plus JSON in `_system/`) through `VaultStorage` (core `storage.dart`; Android SAF in `lib/vault_storage.dart`).
2. **anthorum_core**: scanner, `VaultIndex` (in memory, cached, version 29), validation, CLI, MCP, LSP. No Flutter.
3. **SQLite** (`lib/database`, schema 9): nodes, edges, sources, annotations, chunks, revisions, outbox, import jobs, FTS. It lives in the app, not in core.
4. **WorkspaceController** (`ChangeNotifier`): index, sync, note I/O, heal.
5. **UI**: `HomeScreen` plus widgets.
6. **Sync**: `nextcloud_sync` (WebDAV). P2P serves the vault as a loopback WebDAV server over an iroh tunnel (`lib/p2p/vault_dav_server.dart`), so conflict rules are shared. This is good design. Live editing (`lib/live`, crdt_lf) is a third path.
7. **Typst**: in the app through the `typst_flutter` Rust bridge. In CLI/LSP through a second binary, `anthorum-engine`. Both pin Typst 0.15.0.
8. **Editor**: a custom `TextEditingController` over Typst source (`lib/rich_editor`), spans and widgets, offsets must equal the source.

### Broken boundaries

**God classes, split into files but not into objects.** Extensions and `part` files share all private state.

| Dart library | Lines | Parts | Imports of other libraries |
|---|---|---|---|
| app_mobile.dart (`_HomeScreenState`) | 20,629 | 28 | 211 |
| database/anthorum_database.dart | 11,935 (mostly generated) | 1 | |
| rich_editor.dart | 10,071 | 10 | 23 |
| workspace_controller.dart | 6,327 | 8 | 40 |
| nextcloud_sync.dart | 6,001 | 7 | |

`_HomeScreenState` has about 480 member declarations (regex count, approximate). 29 flows are `extension _XFlow on _HomeScreenState`. State changes go through a `_rebuild` shim (57 calls).

**Folder cycles** (import edges each way, parts merged; "flat" is `lib/*.dart`):

| Pair | Edges |
|---|---|
| flat and widgets | 143 / 102 |
| table and widgets | 57 / 29 |
| flat and p2p | 13 / 13 |
| flat and table | 12 / 6 |
| flat and github | 10 / 5 |
| flat and nextcloud_sync | 9 / 3 |
| database and pdf, database and retrieval | 1/3, 1/4 |

There are about 20 such folder pairs. File-level import cycles: a 10-file settings cycle, a 5-file whiteboard/table cycle (5,868 lines), a 4-file whiteboard cycle, `nextcloud_sync.dart` with `p2p/sync_history.dart`, `atlas.dart` with `graph.dart`.

**UI reaching down.** Of 168 files in `lib/widgets`: 19 import `dart:io`, 6 import sync, 5 import the workspace controller, 8 import vault or storage.

**State management.** No framework. 613 `setState` calls, 149 `State<>` classes, 7 `ChangeNotifier`, 33 `ValueNotifier`, 3 inherited widgets. Also in `lib/`: 632 `unawaited(`, 270 `catch (_)`, 61 timers, 170 `Platform.is...` checks.

**Two read models.** `VaultIndex` (core, used in 39 files) and SQLite both hold note projections and search data. `workspace_controller.dart` has `searchNotes`; the database has its own FTS5. Which search wins in which case: not checked.

## 3. Core versus extensions

`lib/surfaces.dart` lists menu entries with an owner. `test/surfaces_test.dart` checks a budget per place, that owners exist, and that each gated entry is referenced. It cannot see an entry that was never added. The core is at its budget in Library tabs (6/6), Settings groups (6/6) and More (3/3).

There are now **11** optional built-in extensions (olt, scan, news, family, research, flashcards, web, books, highlights, ai, dev). The 24 Dec review said 7. Gating is at menu level only. No code is removed from the build.

**Not known to surfaces.dart:** Whiteboard, Gantt, Disk space (Settings > Maintenance for everyone), Tutorial, diagrams, habits, year recap, live editing. The review's finding still holds. "Code view": no UI string found; not checked. "Convert namespace" is listed, but as **core**.

### Cost per feature area

Lines matched by file name. Areas overlap. "Core pkg" means `anthorum_core/audio/scan`. Indicative only.

| Area | lib | Packages | Tests | Plan's place |
|---|---|---|---|---|
| Boards and tables | 15,777 | 891 | 14,837 | core |
| Rich editor | 10,814 | 0 | 4,387 (by name) | core |
| Whiteboard | 8,385 | 0 | 5,226 | not in surfaces |
| Nextcloud sync | 8,002 | 0 | 8,657 | core |
| AI, enrich, retrieval | 7,280 | 3,177 | 9,272 | ai (partly) |
| Graph and atlas | 5,533 | 3,486 | 7,759 | core |
| P2P | 4,820 | 0 | 1,298 | core |
| Audio | 4,131 | 913 | 3,856 | core |
| Sharing, groups, live | 3,756 | 1,947 | 3,320 | core |
| Thesis, research, articles | 3,053 | 159 | 2,770 | research |
| Modules and packs | 3,020 | 1,077 | 4,918 | core |
| Import and migration | 2,973 | 852 | 4,013 | core (Rust import adds 3,794) |
| Screenshots | 2,572 | 0 | 2,825 | core |
| Scan and digitisation | 2,300 | 6,541 | 5,136 | scan |
| Calendar | 2,256 | 317 | 1,255 | core |
| Tasks | 2,237 | 1,593 | 5,939 | core |
| Repo map | 2,167 | 2,708 | 1,982 | dev |
| GitHub | 1,868 | 0 | 1,320 | dev |
| PDF reader | 1,797 | 0 | not matched | books/research (not checked) |
| Family | 1,454 | 2,705 | 3,451 | family |
| Gantt | 1,338 | 749 | 868 | not in surfaces |
| OLT and lab | 823 | 1,128 | 3,312 | olt |
| News | 808 | 399 | 815 | news |
| Year recap | 595 | 359 | 563 | not in surfaces |
| Diagrams and math | 463 | **9,417** | 4,485 | not in surfaces |
| Flashcards | 324 | 297 | 547 | flashcards |
| Disk space | 318 | 500 | 443 | not in surfaces |
| Habits | 201 | 183 | 301 | not in surfaces |

Niche areas (scan, repo map, GitHub, family, OLT, news, thesis, flashcards) add up to about 27,000 production lines before tests.

## 4. Dead code, duplicates, leftovers

**Dead code** (`tool/explore.sh --dead`): 234 declarations and 7 files are unused or used only by tests. The map marks some as unsure.
- Portable database (`lib/database/portable_{snapshot,merge,import}.dart`): about 840 to 1,000 lines, used only by tests and one rehearsal test. Still holds.
- `packages/button_walk/trial/`: `pages.dart` (1,345 lines) plus about 200 PNGs.
- `browser/background.js` is listed as unused, but it is an extension entry point (false positive).

**Duplicates and parallel paths**
- Two Rust Typst hosts (bridge and engine).
- Two Typst packages, `typst/tylog` (162 lines) and `typst/anthorum` (152), plus `typst/vault` with `tylog.typ`, `anthorum.typ` and a legacy file. Intentional during the rename.
- Importers: Rust `vault_import.rs`, `lib/import/legacy_import_*`, `markdown_article_import.dart`, `vault_import_flow.dart`.
- Board views: `entity_board`, `database_board`, `unified_board`, `board_table`, `whiteboard`. Overlap in behaviour: not checked.
- Three update or sync paths for text: WebDAV, P2P, live CRDT.

**Old name**
- `tylog` appears 1,793 times in `lib/` and `packages/` (161 in `lib/`); 1,717 files name it; `tylog.` matches 3,691 times repo-wide.
- File types are mostly renamed (`.anthorumpack/share/sync/review`); one `.tylogshare` fallback remains (`lib/p2p/live_share.dart:65`). The review's "files are still .tylog*" no longer holds.
- A converter exists (`anthorum rename-helper`); task RN.1 is still open. `spec/tylog-format-v1.md` keeps the old name and ships as an asset.
- 94 files still say `TypstSeq` (review said 113), including AGENTS.md (vault id) and PLAN.md links.

**Top-level docs**

| File | State |
|---|---|
| README.md (121 lines) | Opens with storage internals. Says notes still use the `tylog` package, which is stale if RN.1's 0.49.1 behaviour shipped (not checked) |
| PLAN.md (61) | Says it was last reviewed 2026-11-11. Old repo links. Delete or archive |
| SECURITY.md (5) | Now points to anthorum/anthorum. The review's finding is fixed |
| USER_MANUAL.md (432) | Currency not checked |
| docs/ROADMAP.md | Still says the GitHub repo is named TypstSeq |
| CHANGELOG.md | 3,152 lines |
| docs/plans/activity-plan.md | 4,465 lines, 973 KB; 2,958 done and 354 open |

**Side folders**: `arduino/` (AnthorumLog library with its own workflow), `browser/` (a 59-line save button, used by the web extension), `site/` (Hugo, own workflow), `registry/` (one index, shipped as an asset), `skills/` (one agent skill). All small. `ios/` is not a release platform. `design/` holds a 5 MB `.figcraft` file and 12 MB of rendered images in git.

## 5. Dependencies

| Item | Number |
|---|---|
| App direct dependencies | 40 (incl. flutter SDK and local packages) |
| App dev dependencies | 11 |
| Locked packages | 205 |
| Upgradable but locked | 86 |
| Constrained below resolvable | 16 |
| Cargo.lock crates: typst_flutter / engine / import / launcher | 669 / 354 / 56 / 45 |

Heavy or risky:
- `typst` pinned at 0.15.0 in two crates; they must move together.
- `typst_flutter` is a local fork of 2.2.1. The upstream commit is not recorded (`FORK.md`), so merging upstream is hard.
- `ort 2.0.0-rc.13`: a release candidate, downloads binaries, arm64 Android and Apple silicon only.
- `iroh 1.4`: large network stack; main cause of the big lock file (not checked).
- `flutter_rust_bridge =2.12.0`: pinned; generated code committed.
- Native plugins: camera, mobile_scanner, record, media_kit (Windows), pdfrx, pasteboard, desktop_drop.
- Behind a major version: `file_picker`, `flutter_local_notifications`, `flutter_secure_storage`, `desktop_drop`.
- Unmaintained packages: not checked (no pub.dev lookup).

## 6. Tests and CI

- 4,748 `test(` and 2,229 `testWidgets(` calls (includes package and integration tests). 1,079 `*_test.dart` files.
- Kinds: unit, widget, CLI, golden (macOS only), integration (macOS nightly), persona screens, real-account rehearsals, Python tool tests.
- **270 test files (38,601 lines) live in `test/wNN/`**, named after work waves, not features. You cannot find a feature's tests by folder.
- Large files: nextcloud_sync_test 8,212, workspace_controller_test 6,597, widget_test 5,101 lines.
- Weak areas: typst_flutter Dart (56 test lines), scan UI (0.3), news (0.3), live (0.4). 32 lib files (4,203 lines) are not imported directly by any test, e.g. `settings/sync_detail_pages.dart` (728), `whiteboard_selection_bar.dart` (459).
- Coverage percent: measured on main, value not checked.
- `analysis_options.yaml` excludes `packages/anthorum_core/test/**` (53k lines) from analysis.
- Slow: `mcp_cli_test` (144 s hint in `ci_shard.py`), nextcloud_sync 48, share CLI and health CLI ~40.
- Flaky patterns: 254 `Future.delayed` in 126 test files, 2,598 `pumpAndSettle`, 90 `skip:` matches.

Workflows: `ci.yml` (tools, static, core x3, app x4, goldens, one `test` gate), `integration.yml` (nightly macOS), `release.yml`, `play.yml`, `linux.yml` (path filtered), `site.yml` (daily too), `arduino.yml`.

Recent CI (last 60 `ci.yml` runs from 24 Dec 13:00 UTC):

| Event | Success | Failure | Cancelled |
|---|---|---|---|
| Pull request | 25 | 5 | 16 |
| Push to main | **4** | **9** | 1 |

Median successful run about 10 minutes. Of the 9 main failures, 7 are a cancelled `goldens` job (annotation on one: macOS runner was never acquired; the others look the same, annotation not read). 2 are flaky core tests: `family_remarriage_test` needs under 1 s and took 1.012 s; another expected "Two" and got "One". So main is often red for reasons that are not the code. Recent nightly integration: 3 success, 1 failure, 1 cancelled.

## 7. Tooling in tool/

524 files. 139 top-level non-test scripts.

| Group | Files (incl. tests, data) | Code lines |
|---|---|---|
| Background workers that do app work (enrich, transcribe, feeds, fill, drop, readings, contacts, lab) | 55 | 13,186 |
| Benchmarks and experiments (distill, championship, memory_pilot, p05, p2p, rerank, ASR) | 298 | 8,358 |
| Agent and planning workflow (brief, roadmap, worker, explore, wave gates) | 73 | 6,496 |
| UI testing and design (persona_audit, app_audit, design_*) | 38 | 5,017 |
| Vault repair and one-off migration | 22 | 4,558 |
| Build, release, CI | 36 | 2,368 |

Only the last group is clearly needed to ship. The first group is product code that lives outside the app, in a second language, and only runs on the owner's machines.

**Looks unused** (no reference in code, CI, Makefile or other tools; docs may still mention them): 64 scripts, about 5,700 lines. "Unused" means no caller found. Some are run by hand.
- **Wave scripts: 42 files, 2,400 lines** (`w32_metrics` to `w69_preflight`, `wave_loop.sh`, `wave_status.sh`, `w71/`). Near copies per wave; past waves are closed. Two test files in anthorum_core mention them. `wave_loop.sh` is superseded in practice by `worker.py` (not checked).
- Reports and experiments: `decision_metrics`, `proposal_metrics`, `agent_use`, `audio_metrics`, `enrich_learning`, `enrich_prompt_stats`, `enrich_report`, `gliner_baseline`, `graph_hygiene`, `loan_eval`, `ontology_hermit_check`, `rerank_eval`, `shadow_rerank`, `startup_trace_report`, `p03_conflict_report`, `p2p_lan_control`, `p2p_measure`, `benchmark_dart_retrieval.dart`, `cpu_profile.dart`, `listing_gc_stress.dart`, `status_table.sh`.
- One-offs: `repair_obsidian_headers`, `thesis_convert`, `thesis_papers.dart`, `vault_junk_articles`, `gen_fake_students`.

**Overlap**: `app_audit/` vs `persona_audit/` vs `packages/button_walk` (three UI walkers); `p05_ort_spike` vs `p05_ort_bench`; `p2p6/` vs `p2p_*.py`; `championship/`, `distill/`, `arena/`, `editor_candidates/` are finished comparisons (not checked); `w*_preflight`/`_gate`/`_tick` repeat one pattern.

## 8. Top 10 structural risks

| # | Risk | Evidence | Simpler design |
|---|---|---|---|
| 1 | Breadth is too large for one maintainer and no outside users | 222k production lines; one user (from the 24 Dec review, not checked); 11 extensions; scan, repo map, family, lab, news, thesis, diagrams all compiled in | Freeze. Pick 5 core jobs. Move the rest to separate packages that can be left out of the build, or delete |
| 2 | One screen object owns the app | `_HomeScreenState` library 20,629 lines, 29 extensions, 211 imports, grew since 24 Dec (4,528 to 4,675 in the main file) | A small shell plus one controller per area with a narrow interface. Each feature registers its own screen |
| 3 | No enforced layers | about 20 folder pairs import both ways; widgets use `dart:io` and sync | Folders by feature over core, data, sync; a CI test that forbids upward imports |
| 4 | Extensions are only cosmetic | `surfaces.dart` gates menus; code stays; 8 features unlisted | An extension is a package with a manifest that registers entries. The list is generated, not hand kept |
| 5 | Sync is the data-loss surface and has many paths | WebDAV + P2P + live CRDT; `path_sync.dart` 1,677 lines; RC.1, RC.2, RC.3, ND.13, AU.7 open | One engine, one revision log. Keep live editing off until the 3-day test passes |
| 6 | Truth is projected twice | `VaultIndex` and SQLite (schema 9) both hold notes and search | One index: build SQLite from the scanner and read only from it, or drop SQLite search |
| 7 | Editor is a custom engine over Typst source | rich_editor 10k lines; offset rules in CONTEXT.md; Android IME jump undiagnosed; table overwrite RC.2 | A block model with one serializer and property tests on round trips; fewer view modes (there are five) |
| 8 | Product logic outside the product | 13k lines of Python workers, launchd, local models | Decide: in-app (Dart/Rust) or a clearly optional companion with its own repo and contract |
| 9 | Process and tooling sprawl; agents make it grow | 42 wave scripts, 64 caller-less scripts, 270 wave-named test files, 1,593 docs, 2,958 done tasks in one 973 KB file | Delete wave scripts, move tests to feature folders, archive plans out of the repo, one rule that a tool needs a caller or goes |
| 10 | Signals and native base are fragile | main red 9 of 14 pushes (runners and flaky tests); two Typst engines; unrecorded fork; `ort` release candidate; four platforms, two tested | One Typst crate used by both hosts; record the fork base; goldens off the merge gate; fix timing tests; mark Windows and Linux experimental |

## Status of the 24 Dec review

| Finding | At e1eb3cf |
|---|---|
| Core grew; surfaces.dart misses views | Holds |
| Disk space and Convert namespace for everybody | Holds |
| Three names | Partly fixed (file types, converter); notes, package, spec remain |
| SECURITY.md points to old repo | Fixed |
| PLAN.md stale, README developer-first | Holds |
| Large files | Worse (app_mobile 4,675; whiteboard 3,543) |
| About 1,000 unused portable database lines | Holds |
| 7 extensions | Now 11 |
| RC.1, RC.2, RC.3, RC.27, RC.28, RC.33, RC.43, ND.13, AU.7, WIN.1, WIN.2, SR.2, GP.2, CH.1, RN.1, RN.2 | Still unchecked in the tracker. Code state per task not checked (`.gitattributes` may already fix WIN.2; a sync versions page may cover part of RC.33) |

## Judgement

Do not rewrite. Cut and re-shape.
1. Delete first: wave scripts, unused scripts, dead portable database, button_walk trial images, PLAN.md.
2. Then enforce layers with a test, and split `_HomeScreenState` one flow at a time.
3. Make extensions real packages, starting with the ones that are already self-contained (repo map, scan, family, diagrams).
4. Hold new features until the sync test passes and main is reliably green.
