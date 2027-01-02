# The parts of Anthorum and where they meet

Written by `python3 tool/parts_picture.py` from the code. Do not edit: run it again. A push fails when this page is older than the code.

## Packages: who uses whom

From the `pubspec.yaml` files. `app` is the Flutter app in `lib/`. What each package is for: [dev/packages.md](dev/packages.md).

```mermaid
flowchart TD
  anthorum_audio["anthorum_audio"]
  anthorum_core["anthorum_core"]
  anthorum_digitisation["anthorum_digitisation"]
  anthorum_engine["anthorum_engine"]
  anthorum_family_tree["anthorum_family_tree"]
  anthorum_flashcards["anthorum_flashcards"]
  anthorum_import_core["anthorum_import_core"]
  anthorum_news["anthorum_news"]
  anthorum_openlabtwin["anthorum_openlabtwin"]
  anthorum_repo_map["anthorum_repo_map"]
  anthorum_scan["anthorum_scan"]
  anthorum_ui["anthorum_ui"]
  app["app"]
  button_walk["button_walk"]
  typst_flutter["typst_flutter"]
  anthorum_digitisation --> anthorum_core
  anthorum_digitisation --> anthorum_scan
  anthorum_digitisation --> anthorum_ui
  anthorum_family_tree --> anthorum_core
  anthorum_family_tree --> anthorum_ui
  anthorum_flashcards --> anthorum_core
  anthorum_flashcards --> anthorum_ui
  anthorum_news --> anthorum_core
  anthorum_news --> anthorum_ui
  anthorum_openlabtwin --> anthorum_core
  anthorum_openlabtwin --> anthorum_ui
  anthorum_repo_map --> anthorum_core
  anthorum_repo_map --> anthorum_ui
  anthorum_ui --> anthorum_core
  app --> anthorum_audio
  app --> anthorum_core
  app --> anthorum_digitisation
  app --> anthorum_family_tree
  app --> anthorum_flashcards
  app --> anthorum_news
  app --> anthorum_openlabtwin
  app --> anthorum_repo_map
  app --> anthorum_scan
  app --> anthorum_ui
  app --> button_walk
  app --> typst_flutter
```

## Features that work on the same folder of a box

A folder under `_system/` that the code of at least 3 features names, with those features. A change to what such a folder holds touches all of them.

```mermaid
flowchart LR
  f_agent_tools["Agent workflow tools"]
  f_ai_settings["AI servers and keys"]
  f_app_shell["App shell and start-up"]
  f_arduino["Sensor readings (server and Arduino library)"]
  f_articles["Articles queue and saving links"]
  f_clusters["Topic territories and topic clusters"]
  f_contacts["Contacts import and contact book"]
  f_enrichment["Incoming suggestions (links, loans, entities)"]
  f_entities["People, places and kinds"]
  f_experiments["Benchmarks and pilots"]
  f_extensions["Extension switches and catalogue"]
  f_facts["Facts, decisions, corrections"]
  f_github["GitHub"]
  f_graph_claims["Graph claims and export"]
  f_healing["Repairs and automatic healing"]
  f_health["Problems, health report, doctor"]
  f_incoming["Incoming"]
  f_lsp_editors["External editors and browser preview"]
  f_markdown_import["Import from Logseq, Obsidian, Markdown"]
  f_mcp["MCP server and agent writes"]
  f_mounts["Extension folders and external mounts"]
  f_namespace["Namespace, type and helper-name migrations"]
  f_news["News desk and channels (bot vaults)"]
  f_p2p["Device-to-device sync and pairing"]
  f_page_versions["Older versions of a page"]
  f_pages["Pages"]
  f_phrase_pack["Portuguese phrase notes and audio"]
  f_processing["Processing queue, fill info and Mac jobs"]
  f_reading["Reading mode and reading log"]
  f_repo_map["Repo map, dead code, code explore"]
  f_research_docs["Research documents, papers, citations, PDF builds"]
  f_saf_storage["Vault storage (files, Android folder access)"]
  f_screenshots["Screenshots library"]
  f_screenshots_ocr["Screenshot OCR and automatic events"]
  f_settings["Settings and theme"]
  f_sync_dash["Sync status and dashboard"]
  f_tables["Tables and database views"]
  f_transcription["Transcription and translation of audio and pictures"]
  f_typ_runtime["Typst engine and native bridge"]
  f_ui_test_tools["UI walkers, persona audit, app drivers"]
  d_clusters("_system/clusters")
  d_decisions("_system/decisions")
  d_derived("_system/derived")
  d_enrich("_system/enrich")
  d_index("_system/index")
  d_jobs("_system/jobs")
  d_modules("_system/modules")
  d_packages("_system/packages")
  d_revisions("_system/revisions")
  d_screenshots("_system/screenshots")
  d_settings("_system/settings")
  d_tylog("_system/tylog")
  f_clusters --- d_clusters
  f_experiments --- d_clusters
  f_incoming --- d_clusters
  f_agent_tools --- d_decisions
  f_enrichment --- d_decisions
  f_facts --- d_decisions
  f_mcp --- d_decisions
  f_graph_claims --- d_derived
  f_repo_map --- d_derived
  f_saf_storage --- d_derived
  f_enrichment --- d_enrich
  f_facts --- d_enrich
  f_healing --- d_enrich
  f_processing --- d_enrich
  f_transcription --- d_enrich
  f_health --- d_index
  f_mcp --- d_index
  f_p2p --- d_index
  f_sync_dash --- d_index
  f_articles --- d_jobs
  f_enrichment --- d_jobs
  f_phrase_pack --- d_jobs
  f_processing --- d_jobs
  f_transcription --- d_jobs
  f_extensions --- d_modules
  f_phrase_pack --- d_modules
  f_tables --- d_modules
  f_markdown_import --- d_packages
  f_saf_storage --- d_packages
  f_typ_runtime --- d_packages
  f_ui_test_tools --- d_packages
  f_facts --- d_revisions
  f_mcp --- d_revisions
  f_page_versions --- d_revisions
  f_sync_dash --- d_revisions
  f_incoming --- d_screenshots
  f_screenshots --- d_screenshots
  f_screenshots_ocr --- d_screenshots
  f_settings --- d_screenshots
  f_ai_settings --- d_settings
  f_contacts --- d_settings
  f_enrichment --- d_settings
  f_entities --- d_settings
  f_extensions --- d_settings
  f_github --- d_settings
  f_mcp --- d_settings
  f_mounts --- d_settings
  f_news --- d_settings
  f_p2p --- d_settings
  f_pages --- d_settings
  f_phrase_pack --- d_settings
  f_processing --- d_settings
  f_reading --- d_settings
  f_research_docs --- d_settings
  f_saf_storage --- d_settings
  f_transcription --- d_settings
  f_ui_test_tools --- d_settings
  f_agent_tools --- d_tylog
  f_app_shell --- d_tylog
  f_arduino --- d_tylog
  f_contacts --- d_tylog
  f_experiments --- d_tylog
  f_healing --- d_tylog
  f_health --- d_tylog
  f_lsp_editors --- d_tylog
  f_markdown_import --- d_tylog
  f_namespace --- d_tylog
  f_pages --- d_tylog
  f_phrase_pack --- d_tylog
  f_typ_runtime --- d_tylog
  f_ui_test_tools --- d_tylog
```

Not drawn, because they carry every folder of a box: Command line (9 folders), Index, scanner, workspace controller (8 folders), Nextcloud and WebDAV sync (12 folders), Packs, short commands, AI setup packs (7 folders), Screenshot sync between devices and family AI (7 folders), Conflict handling (16 folders), Vaults (19 folders).

## Core (59)

| Feature | Where | Folders of a box |
|---|---|---|
| Journal and Today (`journal`) | Journal tab; Today dock and sheet |  |
| Schedule, events and month calendar (`agenda`) | Journal, Library > Calendar |  |
| Calendar subscriptions and export (`calendar_feeds`) | Settings > Calendars |  |
| Tasks: list, edit, status, timer, clock (`tasks`) | Library > Tasks; editor slash words; MCP; CLI tasks |  |
| Task reminders (`task_remind`) | Settings > General |  |
| Habits (`habits`) | block in a page |  |
| Pages: create, rename, delete, autosave (`pages`) | Library +, page menu | settings, tylog |
| Page editor (rich and source) (`editor`) | any page |  |
| Insert menus: autocomplete, Add to page, blocks (`autocomplete`) | editor dock and popups |  |
| Page views: Read, Preview, Split, plain long-note editor (`page_views`) | page view menu |  |
| Folding (`folding`) | editor |  |
| Pictures: insert, crop, view (`images`) | editor, task cards |  |
| People, places and kinds: entity pages, properties, ontology (`entities`) | page header; Library tree | settings |
| Links and linked references (`reading_links`) | page footer, Linked pages |  |
| Favorites and Recent (`favorites`) | page star, Library | favorites |
| Library shell and navigation (`library`) | bottom bar, rail, Library |  |
| Search and saved searches (`search`) | Search tab, Cmd/Ctrl+K | saved-searches |
| Graph (`graph`) | More > Graph | graph |
| Topic territories and topic clusters (`clusters`) | Graph; Incoming; CLI cluster | clusters |
| Tables and database views (`tables`) | Library kind views; page tables; CSV | databases, modules |
| Task boards: Kanban, Gantt, board table (`boards`) | entity Board; Library > Boards |  |
| Whiteboard (`whiteboard`) | Library > Boards; view menu |  |
| Diagrams from text (Mermaid) and diagram engine (`diagrams`) | editor, preview, table Diagram menu |  |
| Board printing and export (`board_print`) | board menu |  |
| Audio notes (`audio_notes`) | Library > Audio; audio card |  |
| Recording (in app, tile, assistant, shortcut) (`recording`) | Add to page > Audio; Android tile and shortcut |  |
| Transcription and translation of audio and pictures (`transcription`) | audio note screen; Settings > AI; tool/transcribe_worker.py | enrich, jobs, settings, workers |
| Screenshots library (`screenshots`) | Library > Screenshots | screenshots |
| Share into Anthorum and open files (`share_in`) | OS share sheet, double click |  |
| Nextcloud and WebDAV sync (`nextcloud`) | Settings > Sync | bibliography, group, heal, index, jobs, packages, reading, removed, revisions, settings, tylog, workers |
| Conflict handling (`sync_conflicts`) | conflict dialog; auto-merge | clusters, databases, enrich, favorites, graph, heal, health, news-desk, reading, revisions, saved-searches, screenshots, settings, tag-synonyms, theme, workers |
| Kept copies (`sync_versions`) | Devices page | program-writes |
| Older versions of a page (`page_versions`) | Page menu | revisions |
| Background sync and sync notices (`sync_bg`) | Android worker, iOS task, notification |  |
| Device-to-device sync and pairing (`p2p`) | Settings > Sync | group, index, settings, tag-synonyms |
| Sync status and dashboard (`sync_dash`) | app bar button; Devices pages | index, revisions |
| Typing together (`p2p_live`) | switch per device |  |
| Sharing: shares and shared spaces (`shares`) | More > Vaults, Settings, CLI share-build | share, shares |
| Group spaces (`groups`) | More > Vaults | group |
| Send a review back (`review_pkg`) | share screens; CLI review-build/open | reviews |
| Review marks (`review_marks`) | Read view selection menu |  |
| Share as PDF, reports, .ics and graph SVG (`share_pdf`) | page menu; Settings | bibliography, export, zotero |
| PDF reader (`pdf_reader`) | tap a PDF attachment |  |
| Disk space and size tree (`disk_space`) | Settings > Maintenance, with Developer on; CLI |  |
| Extension switches and catalogue (`extensions`) | Settings > Extensions | modules, settings |
| Packs, short commands, AI setup packs (`packs`) | Settings > Extensions > Packs; CLI pack-* | bibliography, databases, favorites, modules, saved-searches, settings, templates |
| Incoming: questions, what the app did, what it remembers (`incoming`) | More > Incoming; the Incoming button under a day; the hourglass in the bar | clusters, screenshots |
| Repairs and automatic healing (`healing`) | Incoming cards; Incoming > Did by itself; CLI heal | enrich, format, heal, tylog |
| What Anthorum learned (`learning`) | Incoming > Remembers; CLI and MCP learn_report |  |
| Problems, health report, doctor (`health`) | Incoming; Maintenance; CLI doctor, vault-health | index, theme, tylog |
| Duplicate merge and cleanup (`duplicates`) | Incoming > Asks you; CLI dedupe; vault_*.py |  |
| Namespace, type and helper-name migrations (`namespace`) | page menu; Maintenance; CLI rename-helper, clean-legacy | tylog |
| Import from Logseq, Obsidian, Markdown (`markdown_import`) | Maintenance > Import vault; Incoming > Clean up; CLI logseq_import | packages, tylog |
| Vaults: create, open, switch, move, watch (`vaults`) | first start; More > Vaults | anthorum, bibliography, clusters, databases, export, favorites, highlights, index, moved-projects, packages, reading, revisions, saved-searches, settings, tag-synonyms, templates, theme, tylog, zotero |
| Tutorial vault (`tutorial`) | More > Vaults; first start |  |
| Password lock and encrypted backup (`lock_backup`) | Settings > Sync |  |
| Settings and theme (`settings`) | More > Settings | screenshots |
| Your year (`usage_recap`) | More > Your year |  |
| Command line (`cli`) | anthorum <command> | anthorum, clusters, decisions, derived, graph, index, packages, shares, tylog |

## Extensions (27)

| Feature | Where | Folders of a box |
|---|---|---|
| Screenshot OCR and automatic events (`screenshots_ocr`) | Settings > AI | screenshots |
| Screenshot sync between devices and family AI (`screenshots_send`) | Android setting; desktop timers; drop_worker | drops, drops-out, jobs, screenshots, settings, tylog, workers |
| Reading mode and reading log (`reading`) | Read view; Today Continue reading | reading, settings |
| Articles queue and saving links (`articles`) | Library > Articles; Add to page | jobs |
| Save from the web (`web_save`) | share sheet; browser button |  |
| Research documents, papers, citations, PDF builds (`research_docs`) | New document; page menu Document | anthorum, bibliography, settings, zotero |
| Books and PDF import (`books`) | New in Library; Settings > Extensions |  |
| Book highlights import (`highlights`) | Settings > Extensions | highlights |
| Flashcards (`flashcards`) | More > Flashcards | flashcards |
| Family tree (`family`) | More; entity menu; board |  |
| Scans (`scan`) | More > Scans |  |
| News desk and channels (bot vaults) (`news`) | More > News desk; Incoming | news-desk, outbox, settings |
| Sensor readings (server and Arduino library) (`arduino`) | tool/readings_worker.py, arduino/ | tylog |
| OpenLabTwin (`olt`) | Settings > Extensions; Today; /loan | lab |
| GitHub: issues, project boards, sources (`github`) | editor selection; Boards; entity board | settings |
| Repo map, dead code, code explore (`repo_map`) | Today strip; CLI; MCP | derived |
| Extension folders and external mounts (`mounts`) | Settings > Extensions | settings |
| Portuguese phrase notes and audio (`phrase_pack`) | tool/phrase_*.py, /pt commands | jobs, modules, settings, tylog |
| AI servers and keys (`ai_settings`) | Settings > AI | settings, workers |
| Small-model offer (`slm`) | Incoming card; CLI slm-readiness |  |
| Processing queue, fill info and Mac jobs (`processing`) | Incoming > Did by itself; launchd | enrich, jobs, lab, settings |
| Incoming suggestions (links, loans, entities) (`enrichment`) | Incoming > Asks you; CLI eval-links | decisions, enrich, jobs, settings |
| Facts, decisions, corrections (`facts`) | Incoming; CLI facts, corrections, proposals | corrections, decisions, enrich, heal, health, revisions |
| Contacts import and contact book (`contacts`) | CLI import-contacts; tool/contact_book.py | contact-book, settings, tylog |
| MCP server and agent writes (`mcp`) | anthorum mcp; Settings > AI > Agents only suggest | decisions, index, online, proposals, revisions, settings |
| External editors and browser preview (`lsp_editors`) | anthorum lsp, preview | tylog |
| Search by meaning (`semantic`) | Settings > AI > Search by meaning |  |

## Shared parts (17)

| Feature | Where | Folders of a box |
|---|---|---|
| Vault storage (files, Android folder access) (`saf_storage`) | under everything | derived, packages, settings |
| Index, scanner, workspace controller (`index_core`) | under everything | clusters, enrich, index, moved-projects, reading, revisions, settings, tag-synonyms |
| Battery mode (`power`) | Settings > General |  |
| Desktop integration (folder, tray, Quick Look, thumbnails, CLI install) (`desktop_os`) | OS | only |
| Updates and About (`updates`) | Settings > About |  |
| Graph claims and export (`graph_claims`) | CLI graph; MCP explore | derived, graph |
| Coding-session log (`session_log`) | hook; CLI session-log |  |
| Typst engine and native bridge (`typ_runtime`) | under preview, export | fonts, packages, tylog |
| App shell and start-up (`app_shell`) | whole app | templates, tylog |
| Logs and traces (`diagnostics`) | log folder, build flags |  |
| Design system and frames (`design_assets`) | lib/ds, design/ |  |
| Platform build files (`native_build`) | android ios linux macos windows |  |
| Build, CI and release (`ci`) | .github, Makefile, tool/ |  |
| Agent workflow tools (`agent_tools`) | tool/, .claude, skills/ | decisions, tylog |
| UI walkers, persona audit, app drivers (`ui_test_tools`) | packages/button_walk, tool/persona_audit, .maestro, integration_test | packages, settings, tylog |
| Benchmarks and pilots (`experiments`) | tool/memory_pilot, championship, distill, arena, p05* | clusters, tylog |
| Website (`website`) | site/ |  |
