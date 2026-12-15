# TyLog core and extensions: audit and plan

2026-12-15 · read from code at `d435ec5` (Release 0.40.0+217). Choices made by Andre 2026-12-15 11:50-11:51 (section 9). Decision: openlabtwin 0057.

## 1. The short answer

- **Half of your ask already exists.** Since EXT.3 (2026-12-14) OpenLabTwin, Digitisation and News desk are "optional built-ins": compiled into the app but **off by default** per vault (`_system/settings/extensions.json`). A fresh vault never shows their menus. Your own vaults show them because you switched them on.
- **What still makes the app look heavy is everything else.** A fresh vault with all three off still shows 7 Library tabs, up to 16 entries in More, 7 Settings groups and 6 actions on a person's page. Most of that is research, AI, lab and developer tooling.
- **Some lab parts leak into core** even with OpenLabTwin off: equipment Loans on entity pages, "Out now" on Today, lab-result refusals in Incoming (`refreshLabResults` runs on every vault).
- **Proposal:** a small core (logbook first: Journal, pages, tasks, calendar, search, people, sync, sharing) and seven first-party extensions. Every extension is a package (`.tylogpack`), including the ones whose code ships inside the app. A simple catalogue on GitHub lists them. A surface-budget test stops core from growing back.

## 2. What the app has today (fresh vault, all extensions off)

| Surface | Count | Entries |
|---|---|---|
| Bottom bar | 4 | Today, Journal, Library (with Search), More |
| Library tabs | 7 | Notes, Articles, Screenshots, Tasks, Calendar, Audio, Boards |
| More sheet | up to 16 | Vaults, Settings · New page, New entity · Favorite, Context, Convert namespace, Share as PDF, Build PDF, Delete page · Graph, Review, Processing, Problems (+ Digitisation, News desk, Channels when on) |
| Settings groups | 7 | General, Calendars, AI (Servers, Audio, Articles, Links, Screenshots), Sync and storage, Extensions, Maintenance (11 entries), About |
| Person / entity header | 6 | Loans, Timeline, Board, Edit details, Fill info, Add to Google Calendar |
| Today / daily page | up to 8 blocks | Agenda, Continue reading, Idea hub strip, formatting fixes, lines to review, Incoming (OLT, GitHub conflicts, lab refusals, bot items, suggestions), Out now, linked references |

### How the big pieces connect

| Feature | Lives in | Talks to | Gate today |
|---|---|---|---|
| Journal, pages, tasks, links | `tylog_core` index, editor | everything | core |
| Sync (Nextcloud, P2P) | `nextcloud_sync`, `p2p/` | vault files | core |
| Sharing packages | `tylog_core/share.dart`, Shares sheet | P2P, files | core |
| OpenLabTwin | `lib/olt/`, `connectors/olt_connector`, `lab_results.dart`, loans in core | Supabase (openlabtwin) | `olt` switch, but loans, Out now and lab refusals are not gated |
| Digitisation | `packages/tylog_scan`, `lib/scan/` | Archive vault, P2P, tylog-form-ocr PC reader | `scan` switch |
| News desk (Amadora) | `lib/news/`, `tylog_core` news_desk | bot on TechLAB-01 via records + `_system/outbox/` | `news` switch |
| Family tree | `family_tree_view`, whiteboard, entity header | person records, sharing | always on |
| Research / thesis | PDF reader, bibliography, Build PDF, articles, reading log, ideas | Typst projects, Zotero later | always on |
| AI helpers | `ai/`, enrich, magic, Incoming suggestions, semantic search | Unsloth Studio / Ollama | always on (does nothing without a server) |
| Audio notes, Screenshots inbox | `audio/`, `screenshots_*` | Studio PC, Nextcloud inbox | always on |
| Boards and databases | whiteboard, kanban, `table/` | GitHub project boards | always on |
| Repo map, agent memory | `repo_map_service`, fact records, MCP `recall`/`remember` | GitHub, MCP agents | always on |
| Packs and mounts | `module_pack_io`, mounts | GitHub releases | always on |

## 3. Proposed core

The test for core: **would your wife or parents miss it on day one?**

| Core keeps | First glance after the change |
|---|---|
| Today and Journal (daily log, timestamped capture) | Bottom bar: Today, Journal, Library, More (unchanged) |
| Pages, people and places (entities), links, linked references (collapsed) | Library tabs: **Notes, Screenshots, Tasks, Calendar, Audio, Boards** (6 instead of 7; Articles moves to Research) |
| Tasks and reminders, calendar and agenda, audio notes (recorder, Audio tab), Screenshots inbox, Boards and tables (databases, kanban, whiteboard) | More: Vaults, Settings, New page, This note (Favorite, Context, Share as PDF, Delete), Graph (about 9 instead of 16) |
| Search | Review, Processing and Problems appear only as a badge when they have something |
| Graph (Network and Neighbourhood views) | Settings: General (with Calendars), Sync and storage, Extensions, About; Maintenance folds into About > Advanced |
| Sync (Nextcloud, P2P), vaults, sharing packages, updater | Person page: Timeline, Board, Edit details |
| Images and attachments, Share as PDF, Typst preview | Today: Agenda, the day's note, linked references |

## 4. Proposed extensions (all first party, all off in a fresh vault)

| Extension | What moves into it | Code | Who |
|---|---|---|---|
| **OpenLabTwin** | `/loan`, equipment and loan kinds, Loans on entity pages, Out now, OLT items and lab refusals in Incoming, OLT sources | built-in module | lab |
| **Digitisation** | Scan, Collections, Archive review | built-in (`tylog_scan`) + PC reader | archive work |
| **News desk** | News desk, Channels, peeks, outbox | built-in + bot worker | Amadora |
| **Family tree** | tree views, Focus, relation fields, family board, More > Family tree | built-in | family; turned on when a family share is opened |
| **Research** | papers, PDF reader and highlights, citations, bibliography, Build PDF, draft notes, Articles tab, Continue reading, Idea hub, graph atlas views (Territory, Topics, Timeline) | built-in | thesis |
| **AI helpers** | AI servers, Fill info, Magic, Incoming suggestions, semantic search, small models, audio transcription, screenshot OCR | built-in, needs a server | power users |
| **Developer** | GitHub sources and push, GitHub project boards, `/bug` and `/featurerequest`, repo map, agent memory facts, bot vaults, MCP notes | built-in | you, agents |
| Language packs (Meu português, PT class) | lessons, `/pt` commands | data pack (exists) | learners |

**Search always sees everything.** The index and search are core and read every note in the vault, whatever is switched on. An extension that is off hides only its menus, tabs and commands; its notes (articles, papers, OLT records, news items, family records) still show in search and in linked references. Screenshots, audio and tables are core, so their text stays searchable too.

**Your own vaults lose nothing.** On first open after the change, a vault with no choice yet gets the extensions whose data it already has (papers → Research, equipment → OpenLabTwin, family records → Family tree, GitHub sources or facts → Developer, an AI server set → AI helpers). Only a brand-new vault starts with core only. This follows the rule EXT.3 already uses for OpenLabTwin sign-ins.

## 5. Extension = package: one model instead of three

Today there are three separate things: data packs (`.tylogpack`, notes and assets only), built-in switches (three ids in `extensions.json`) and sources (folder or GitHub mounts, bot vaults). The plan joins the first two.

1. **Every extension is a `.tylogpack`.** A pack can now say `requires: {"app": ">=0.41.0", "builtin": ["olt"]}` and list what it contributes: kinds, ontology, short commands, saved views, templates, a Typst package.
2. **Built-in code stays in the app but is dormant** until a pack that requires it is installed. Turning OpenLabTwin on means installing the OpenLabTwin pack (its kinds, `/loan`, views); turning it off uninstalls the pack and keeps your notes. The "Built in" switch list goes away; one Installed list remains.
3. **Third-party logic cannot be downloaded code.** Flutter apps are compiled ahead of time and cannot load Dart at runtime, and the App Store forbids downloaded executable code. Third parties get two safe ways instead: Typst WASM plugins (rendering only, already sandboxed by Typst) and **workers**: an outside program that writes owned records and reads an outbox, exactly as the Amadora bot does (News desk contract). That contract becomes the general "worker extension" contract.
4. **Later, optional:** a slim build with the built-in modules compiled out (`--dart-define` flags, tree-shaken), if app size or store review ever needs it.

## 6. Simple marketplace sketch

Modelled on the Logseq marketplace (a GitHub repo with one manifest per plugin, submitted by pull request) and Obsidian's registry (a JSON list on GitHub; since May 2026 Obsidian Community adds automatic scans and permission disclosures).

- **Registry:** (as built in CX.7: one file, `registry/index.json` in this repo, schema in docs/extension-packs.md; a separate repo can follow once outside authors publish) public repo `berlogabob/tylog-extensions`, one file per extension `extensions/<id>.json`: id, name, one-line summary, author, repo, kind (`pack`, `pack+builtin`, `pack+worker`), icon, one screenshot, permissions, minimum app version, category (Everyday, Family, Research, Lab, Developer, Languages), licence, reserved `price`.
- **CI** validates each entry and builds `index.json`. The app fetches it from raw.githubusercontent.com when you open Browse (and at most weekly for update badges).
- **Install** = the newest GitHub Release `.tylogpack` asset, the update channel packs already use.
- **Submission** = pull request to the registry. First-party entries carry an "Official" badge; community entries appear after you merge them. Packs are data only, so review is mostly the manifest. A worker entry says plainly "needs a program you run".
- **In the app:** Settings > Extensions becomes **Installed** (one row each, with a switch) and **Browse** (search, categories, a detail sheet: what it adds, where it appears, permissions, Install). New FigCraft frames, light and dark: `extensions_browse`, `extension_detail`, `first_run_purpose`.
- **First run:** one question, "What will you use TyLog for?" (Journal only · Family · Research · Lab · Everything), which installs a preset. Journal only is the default.
- **Paid extras later** (AI tokens, extra features): the `price` field is reserved; outside contributions to the app go through the CLA (AGPL decision).

## 7. Updates to the extension developer guideline

Today the guide is `docs/modules/AUTHORING.md` + `PACK-SPEC.md` + `manifest.schema.json` + `docs/extension-packs.md`, and the News desk contract sits in a plan folder.

1. One entry page, "Writing a TyLog extension": the three tiers (data pack, pack + built-in, pack + worker) and which to pick.
2. Manifest: add `requires`, `contributes`, `permissions`, `category`, `icon`, `screenshots`, `homepage`; update `manifest.schema.json`; a `tylog pack check` CLI command.
3. Contribution points table: what a pack can add and where it shows (slash menu, Library tab bound to a kind, saved views, templates, Settings page for built-ins).
4. UI budget for extensions: no new bottom-bar item; at most one Library tab, one More entry, one Settings page; built-in UI follows the design system with FigCraft frames.
5. Worker contract: move the News desk contract out of `docs/plans/` into `docs/modules/WORKERS.md` (owned records via `upsert_record`, one outbox file per decision, locked fields), linked from `vault-format.md` and `mcp.md`.
6. Publishing: GitHub Release asset, registry pull request, a ready `publish.yml`, README with a screenshot.
7. Testing: fixture vault, install, upgrade, uninstall keeps user edits.
8. Fix stale parts: personal packs without a GitHub source (EXT.1), the built-in list, the difference between an extension pack and a sharing package (`kind: share`).
9. Licence and privacy: pack licence is the author's; no personal data in public packs; app contributions need the CLA.

## 8. Work plan (one PR each, merged on green CI)

| Step | What | FigCraft |
|---|---|---|
| CX.1 | Surface-budget test: every menu entry, tab and settings group carries an owner (core or an extension id); core above budget fails the test | none |
| CX.2 | Extension registry in `tylog_core` (seven ids), migration that turns on what a vault already uses | none |
| CX.3 | Gate Library tabs, More entries, entity header actions, Settings groups, Today and Incoming cards, short commands per owner | updated frames for each changed screen |
| CX.4 | Close the OpenLabTwin leaks: Loans, Out now, lab refusals, equipment kind | entity header, Today |
| CX.5 | Pack-backed built-ins: `requires.builtin`, first-party packs, one Installed list | `settings_extensions` |
| CX.6 | First-run purpose picker; a share package can ask for an extension (family share → Family tree) | `first_run_purpose` |
| CX.7 | Registry repo, `index.json`, Browse and detail screens | `extensions_browse`, `extension_detail` |
| CX.8 | Developer guideline (section 7) | none |
| CX.9 | Device checks: fresh vault on a phone (core only), your vault (nothing lost), P30 `.profiletest` | none |
| later | Slim build with compiled-out modules | none |

CX.1 to CX.5 can ship as one bundled release (your rule: fewer releases).

## 9. Choices made (Andre, 2026-12-15 11:50, decision cards)

1. Core list: as drafted, **plus Audio notes, Screenshots inbox, and Boards and tables (databases, kanban, whiteboard) in core** (card 11:50, message 11:51). Transcription and screenshot OCR still come from AI helpers; GitHub project boards stay in Developer.
2. New vault: **purpose picker** on first run (Journal only by default, Family, Research, Lab, Everything).
3. Built-ins become **installable packs in one Installed list**.
4. Marketplace **now, in this plan** (CX.7).

Sources: [Logseq marketplace repo](https://github.com/mjs/logseq-marketplace), [Obsidian: the future of plugins](https://obsidian.md/blog/future-of-plugins/), [Obsidian: submit your plugin](https://docs.obsidian.md/Plugins/Releasing/Submit+your+plugin).
