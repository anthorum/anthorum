# Audit D: the maps of Anthorum

Checked at e1eb3cf (release 0.50.1) on 25 December 2026, branch `claude/project-thread-t06lmc`. Nothing was pushed.

## Summary

| Map | State before | Changed | Still open |
|---|---|---|---|
| Repo map | Built on demand, not checked in | Built | Gaps by language (below) |
| Dead code | Last known: 60 sure, 971 lines | Nothing | 75 sure declarations, 2262 lines |
| Screen maps | In step with their own test | Nothing | 18 unframed screens; function-built dialogs not tracked |
| Core surfaces | Incomplete | Nothing (report only) | Misses listed below |
| Feature maps | 23 of 23 index entries mapped | Nothing | Several features have no index entry; 158 known gaps |
| Roadmap | Repo copy in sync | Nothing | Goal dates and statuses behind; some tasks uncertain |
| Top documents | Old repo address in places | 3 files, 4 links | PLAN.md content, README line, others below |

Checks run: `screen_inventory_test`, `feature_map_test`, `surfaces_test` (all passed, 549 tests), `tool/roadmap.py check` and `sync` (no change), `command_docs.dart` (no change), `pr_notes.py --base e1eb3cf` (passed). Not run: full test suite, app build.

## 1. Repo map (`tool/explore.sh`)

| Item | Value |
|---|---|
| Kind | Built on demand into `.anthorum-explore/` (git-ignored); rebuilt when HEAD or tracked files change |
| Stale | No. No `STALE` line. "Freshness not checked" refers to the vault's checkout lookup |
| Files | 5350 at e1eb3cf (5336 tracked, plus 14 generated, untracked files such as plugin registrants) |
| Areas | 32, with 20 area edges |
| Declarations | 14,922 |
| Call entries / imports / uses | 17,377 / 6,224 / 7,309 |
| Claim graph written beside it | 51,399 claims over 16,796 ids (16,016 calls, 11,822 imports, 11,226 declares, 6,953 uses_type) |
| Skipped by the builder | 5 files |

| Not covered | Detail |
|---|---|
| Call edges | Dart only. Python, Rust, C, C++ have declarations and imports, no calls |
| No edges at all | Kotlin (16 files), Swift (16), Java (1), shell (109), JavaScript (1), PowerShell (3) |
| Data and docs | Markdown, JSON, YAML, binary (404) and "other" (216) are listed, not analysed |
| Folders | `build`, `.dart_tool`, `target`, `vendor`, `Pods` and similar are left out on purpose |

Small quirk: the map reads files on disk, so ignored generated files get in (14 here).

## 2. Code atlas and dead code

| Measure | Last known | Now |
|---|---|---|
| Sure declarations | 60 | 75 (73 test-only, 2 unused) |
| Sure lines | 971 | 2262 |
| `lib/database/portable_*.dart` | 839 lines | 839 lines (44 findings), unchanged |
| `packages/button_walk` | not known | 20 findings, 1331 lines |
| Without `button_walk` | | 55 findings, 931 lines |
| Sure dead files | | 0 |
| Unsure | | 159 declarations (5912 lines), 7 files (1677 lines) |

Almost all of the rise is `trialPairs` in `packages/button_walk/trial/pages.dart` (1199 lines of trial data, added 24 December).

| Biggest sure items | Lines |
|---|---|
| `trialPairs`, button_walk trial | 1199 |
| `parsePortableSnapshot` | 121 |
| `planPortableMerge` | 97 |
| `exportPortableSnapshot` | 81 |
| `importPortableSnapshot` | 73 |
| `_insertRows` (portable import) | 44 |
| `ErrorReportsPage`, `lib/widgets/start_page.dart` | 25 |
| `createScratchSnapshot`, `p2p_snapshot.dart` | 24 |

Full list: `the output of `tool/explore.sh --dead``.

## 3. Screen maps

| Item | Value |
|---|---|
| `design/screens.json` frames | 222: 203 covered, 14 manual, 5 pending; every frame has a spec and every spec a frame |
| Recorded drift texts | 259 (baseline) |
| Inventory | 88 framed, 6 parts, 18 unframed |
| Classes missing from the inventory (by the test's rule) | none |
| Entries whose code is gone | none |

Pending frames: `db_bulk_bar`, `w64_people_family_fields`, `add_to_note_sheet`, `add_to_note_popover`, `short_choice_popover`.

Unframed (listed, no frame): AudioNoteScreen, EnrichReview, ExternalEntityPage, GitHubProjectBoard, HealthReportPage, ImageCropPage, KindIconPicker, LinkPartSheet, P2pScratchPage, PdfReaderScreen, ProcessingScreen, ScreenshotStrip, TriageMissingPagesScreen, VoronoiView, _PairingScanner, _PdfPasswordDialog, _RecorderSheet, _ViewNameDialog.

Blind spot, not fixed because it is a change of rule: the test only sees widget classes that build a `Scaffold`, dialog or `AppSheet` themselves.

| Outside the rule | Examples |
|---|---|
| Views without their own `Scaffold` | `TodayPage`, `LibraryView`, `CalendarTab`, `GraphView`, `GanttView`, `RepoMapView`, `RepoLayersView`, `SizeTreeView`, `StartPage`, `ErrorReportsPage`, `NotePickerSheet`, `ShareFromSheet`, `ProposedEntitySheet`, `RecordSidePanel`, `DatabaseBoard`. Several have frames under other names |
| Sheets and dialogs built in a function | 106 call sites in 42 files. Found by text search, so treat as candidates; some may show a listed class through a helper or be covered by a frame |

| File | Function:line |
|---|---|
| `lib/app_mobile.dart` | _handlePendingShares:1373, _leaveRunningTask:2358, _migrateNamespaces:2751, _migrateNamespaces:2785, _showMoreMenu:3540, _showLinkedPages:3690, _showSemanticSearch:3729 |
| `lib/app_mobile/audio_flow.dart` | _insertAudio:31, _askShareSender:433 |
| `lib/app_mobile/book_import_flow.dart` | _addBook:139 |
| `lib/app_mobile/enrich_flow.dart` | _showProposal:1253, _showEnrichIncoming:1510 |
| `lib/app_mobile/group_flow.dart` | _settleGroupCopy:91 |
| `lib/app_mobile/home_panes.dart` | _homeShell:1033, _homeShell:1199 |
| `lib/app_mobile/knowledge_flow.dart` | _openDuplicateOwners:537 |
| `lib/app_mobile/magic_flow.dart` | _askText:6, _chooseNote:66, _chooseEntity:103, _createEntity:190, _runMagic:554 |
| `lib/app_mobile/markdown_import_flow.dart` | _importMarkdownArticles:47, _relinkVault:326, _resolveMarkdownDuplicate:368, _showMarkdownImportReport:518 |
| `lib/app_mobile/module_flow.dart` | _installModulePack:261, _moduleRepoDialog:372, _moduleRepoDialog:403 |
| `lib/app_mobile/navigation_flow.dart` | _editTableCell:42, _editDivider:82, _longPressProtected:128, _longPressProtected:161, _openCitedPaper:338, _createFromLink:396, _chooseLinkOwner:463, _editProtectedBlock:491, _showCalendarPicker:841, _chooseTemplate:964, _askPageTitle:985, _editCurrentMetadata:1044 |
| `lib/app_mobile/settings_flow.dart` | _showTypstHelp:394, _openAttachment:507, _openAttachment:553 |
| `lib/app_mobile/share_flow.dart` | _buildProjectPdf:158, _chooseCitation:361 |
| `lib/app_mobile/update_flow.dart` | _installAndroidUpdate:70, _applyUpdate:110 |
| `lib/app_mobile/vault_import_flow.dart` | _importVault:304, _importVault:632, _chooseVaultDialect:687, _showVaultImportReport:782 |
| `lib/app_mobile/vault_lifecycle.dart` | _unlockFolderSecrets:206, _askStart:266, _pickVault:358, _moveVaultToAppStorage:549, _moveVaultToAppStorage:602 |
| `lib/knowledge_screen.dart` | _saveCurrentSearch:461 |
| `lib/pdf/pdf_reader_screen.dart` | _passageActions:486, _editPassageComment:527, _review:631 |
| `lib/table/column_menu.dart` | showColumnList:16, showColumnMenu:41, showColumnMenu:59, _askName:122 |
| `lib/table/conflict_dialog.dart` | showConflictDialog:13 |
| `lib/table/display_sheet.dart` | _choose:195 |
| `lib/table/relation_picker.dart` | pickRelation:86 |
| `lib/table/to_table_sheet.dart` | showToTableSheet:14 |
| `lib/voronoi_view.dart` | _renameCluster:428 |
| `lib/widgets/ai_connections_settings.dart` | _edit:71 |
| `lib/widgets/atlas_bar.dart` | _openFilters:255 |
| `lib/widgets/audio_note_screen.dart` | _export:1100 |
| `lib/widgets/dialogs.dart` | showConfirmDialog:30 |
| `lib/widgets/enrich_review.dart` | _changeProposalType:142, _rowMenu:287, _card:531, _confirmRemoveTag:881, _choose:921 |
| `lib/widgets/entity_board.dart` | _addColumn:548, _pickParent:752, _removeField:854, _editTask:930, _editTask:931, _configureRepo:940, _addTask:1341 |
| `lib/widgets/entity_relationships.dart` | _openIncoming:135, build:214, build:262 |
| `lib/widgets/family_tree_view.dart` | showFamilyPath:606 |
| `lib/widgets/format_fix_dialog.dart` | code:29 |
| `lib/widgets/loan_list.dart` | showLoanSheet:83 |
| `lib/widgets/reading_mode.dart` | _showRatingSheet:216 |
| `lib/widgets/screenshot_strip.dart` | build:216, build:246 |
| `lib/widgets/settings/extensions_page.dart` | _showBotItems:223, _showBotItems:244, _showBotItems:326 |
| `lib/widgets/settings/sync_versions_page.dart` | _show:82 |
| `lib/widgets/sync_dashboard.dart` | _resolveAll:234 |
| `lib/widgets/text_note_widgets.dart` | mark:251 |
| `lib/widgets/today_sheet.dart` | showTodaySheet:20 |
| `lib/widgets/whiteboard.dart` | _rename:239, newProjectBoard:373, prompt:1645, add:1680, add:1689 |

## 4. Core surfaces (`lib/surfaces.dart`, unchanged)

The 24 December review is confirmed: whiteboard, Gantt, Disk space, Code view and Tutorial are absent.

| Missed surface | Where the person meets it |
|---|---|
| Your year | More sheet |
| Whiteboard, Gantt, Table, Kanban views | Board view menu (`unified_board.dart`); only "Board" and "Boards" are listed |
| Disk space | Settings > Maintenance |
| Problems, Duplicates, Import vault, Modules, Semantic search | Settings > Maintenance |
| Repo map page and its Graph, Layers, Code views | only the Today strip is listed |
| Tutorial (sample vault) | first start page; More > Vaults |
| OpenLabTwin, News desk, Developer, Books and PDFs settings pages | Settings > Extensions |
| Journal, Library, Search, More | bottom bar and rail |
| Read/Edit/Split switch, journal date picker, Add a line with the time, Redo, Processing count | page app bar |
| Save link, Import Markdown articles, Import screenshots, New task, New event, Record, Import audio, New board | Library add buttons (only 4 "create" entries are listed) |
| Save from the web (`web` extension) | share sheet "Save as article"; no surface has owner `web` |
| Book highlights (`highlights` extension) | "Import highlights" on its settings page; no surface has owner `highlights` |

Also: the budget test counts only what is listed, so the core can grow unseen. Many core entries are never referenced from the UI, so their labels can drift. Whether settings sub-pages and view switches belong in this list is a design decision.

## 5. Feature maps

| Item | Value |
|---|---|
| `test/features/index.yaml` | 23 features, all mapped |
| Flows | 520 |
| Known gaps | 158: 81 missing in the app, 77 not framed |

Features with no map of their own (not in the index; some may be partly inside another map):

| Area | Features |
|---|---|
| Core | Tasks; Calendar view and events; Audio; Screenshots; project/entity Board (Kanban, Gantt, Table); Timeline; Semantic search; split view; Incoming/Review; Processing |
| Extensions | OpenLabTwin (`olt`); Developer: repo map, Code view, GitHub board (`dev`); Books and PDFs (`books`); Book highlights; Save from the web; Research: articles, PDF reader, Typst projects |
| Newer in 0.49 and 0.50 | Habits; Your year (only the word in the journal map); Disk space (only in settings); Tutorial (only in vaults); calendar publishing; Typing together; Older versions and sync Activity; board readings |

`docs/modules/README.md` is the guide for writing extensions, not a list of per-feature maps. Of the 11 optional built-ins, `olt`, `dev`, `books`, `highlights`, `web` and `research` have no map of their own.

## 6. Roadmap

`sync` without the vault changed nothing (354 open tracker items). No task was ticked: none was certain.

| Goal | Plan says | Reality | Board tasks done / open |
|---|---|---|---|
| G1 | 21 Dec to 3 Jan, exit "release 0.45" | release 0.50.1 is out; exit test not met as far as the repo shows | 2 / 14 |
| G2 | "ships with G1's release" | Gantt, Table, filters shipped in 0.47 to 0.49 | 13 / 7 |
| G7 | Feb to Mar, "todo", waits for G5 | much built in December (market, packs, flashcards, habits, books) | 17 / 15 |
| G8 | Mar to Apr, "todo", waits for G7 | much built in December (repo move, website, whiteboard) | 18 / 60 |
| G11 | 23 Dec to 10 Jan | on time | 37 / 6 |

Dates and goal status are the board's to decide, so they were not changed.

| Uncertain task | Why it may be done | Why not ticked |
|---|---|---|
| PT.9 | commits "(PT.9)" are merged; the rest was moved to PT.10 | done-when needs a daily role run; `known.json` still has "real" lines, some not named in PT.10 (sync dashboard, whiteboard) |
| RC.4 | the task sheet offers a Cancelled chip | no test or changelog line; the task and the chip arrived in the same merge |
| SR.8 | dashboard built as section DD | says Jobs is DV.7; owner may want it closed |
| RC.33 | Older versions shipped (DD.5) | asks for note history with compare, which is wider |
| RN.1 | 0.49.1 shipped the new name | needs the owner's vault converted on two devices |
| FAST.36 | `packages/button_walk` exists | needs both apps and shared roles |
| FR.1 | | says 27 unframed screens; there are 18 now |

Tasks ticked without a merge: none found. A full proof for every ticked item was not attempted; the only missing file named in a ticked line is `test/personas/team/design_picky.yaml` (ID.14), which moved to `packages/button_walk/roles/`.

Limit of this check: open tasks were matched by id against the last 600 commits and by wording; the 354 items were not each verified against the code.

## 7. Top documents

| Document | State | Done |
|---|---|---|
| `PLAN.md` | two old links; content dates from 11 November and says no realtime collaboration, though 0.50.0 has Typing together | links fixed; content left |
| `docs/release-runbook-0.3.0+92.md` | old link | fixed |
| `docs/articles/2026-12-15-blog-day-log-is-a-typst-program.md` | old link; also says MIT and TyLog, while the app is AGPL-3.0 | link fixed; licence and name left for the author (also in the CHI27 poster draft) |
| `SECURITY.md` | already says `anthorum/anthorum`; the review's finding does not hold at this commit | nothing |
| `README.md` | relative links all resolve; says notes still use the `tylog` package, but since 0.49.1 new vaults write `anthorum.` | left |
| `typst/tylog/typst.toml` and `README.md` | old repo address | left: published package 0.3.0 |
| `AGENTS.md`, `docs/mcp.md`, `docs/graph-format.md`, `tool/explore.sh` | say `berlogabob/TypstSeq` | correct for now: it is the map and decision id (MV.6) |
| Command and tool pages | `dart run tool/command_docs.dart` in `packages/anthorum_core` | no change |
| `design/figcraft/specs/incoming_fact_decisions_*.json` | old id as sample text | left (frames) |

## Waits for the vault

| Item |
|---|
| Vault roadmap board: goal dates and statuses (G1, G2, G7, G8), uncertain tasks above |
| `python3 tool/roadmap.py sync <board note>` with the real note (board tasks without an id can only be seen there) |
| The `github: "berlogabob/TypstSeq"` property in the board copy, and the repository id in the vault (MV.6) |
| The repo map saved in the vault, its claim files and the app's atlas / Code view (FAST.9 refresh on the Mac) |
| Vault graph and accepted decisions (none readable in this session) |
| A vault note for this audit |
