# Audit B: the product

Anthorum at commit e1eb3cf (release 0.50.1+237), audited 25 Dec 2026. Read only. The app was not built or run, and no tests were run.
It builds on the release review of 24 Dec and does not repeat it.

**How to read the numbers.** Sizes are rough line counts of Dart files that match the feature. They include comments, overlap a little, and leave some shared code out. "k" means thousand lines. Maturity is my judgement from the changelog, button walk, roadmap and manual, not from using the app. Anything marked *not checked* I did not verify.

## Short answer

- The core is still a logbook. But the app around it is much bigger than the stated aim.
- There are 11 built-in extensions, all off by default. All their code ships inside the app. "Extension" today means "hidden menu", not "separate package". The market adds data packs.
- A new family user does not see lab or developer menus. That part of the aim works. They still see developer words and repair tools in Settings, Maintenance, Graph, "Add to note" and Devices.
- Family tree, the most family-like feature, is off by default.
- Since the 24 Dec review, 0.50.0 added several new subsystems (books, highlights, flashcards, web saving, year recap, habits, typing together, board readings, calendar links, a much larger whiteboard). The review had advised a freeze.

## 1. Feature inventory

"Core" means shown in a new vault. "Off" means an extension that is off by default.

| # | Feature | Where met | Core / extension | For | Maturity | Size | Verdict |
|---|---|---|---|---|---|---|---|
| 1 | Journal (today + older days) | Journal tab | Core | Family | Finished | 0.7k | Keep |
| 2 | Block editor | Any page | Core | Family | Works with known faults (RC.2, RC.29) | 10.8k | Keep |
| 3 | Source, Preview, Split views | "Read or edit" button | Core | Developer, researcher | Finished | in 2 | Keep Edit and Read; move Source and Split to Developer |
| 4 | Reading mode | Same button | Core | Family | Finished | with PDF: 2.7k | Keep |
| 5 | Tasks, repeats, timer | Library, page, Journal | Core | Family | Finished (timer is power use) | 2.2k | Keep; freeze |
| 6 | Calendar and Agenda | Library, Journal | Core | Family | Finished | 1.4k | Keep |
| 7 | External calendars (Google, Outlook, ICS) | Settings > Calendars | Core | Family | Works; sign-in not supported | in 6 | Keep |
| 8 | IADE calendars | Settings > Calendars > Add | Core | Lab, owner | Finished | small | Move to OpenLabTwin |
| 9 | Calendar out (.ics file, secret link) | Settings > Calendars | Core (link off) | Family | New in 0.50.0; not proven | small | Keep, freeze |
| 10 | People, places, other entity pages | Library > Notes | Core | Family | Works | part of 2 and lists | Keep |
| 11 | Entity actions (Timeline, Board, Details, Google Calendar, kind icon) | Person page | Core | Mixed | Works | 0.8k header | Keep Details and Timeline; hide kind icon |
| 12 | Notes list (Cards, Table, Board, filters, saved views) | Library > Notes | Core | Family for cards; power for the rest | Works | 7.7k tables | Keep cards; freeze the rest |
| 13 | CSV data tables and in-note tables | Attachment, note | Core | Researcher | Works; RC.2 can lose text | in 12 | Move data tables to Research; fix RC.2 first |
| 14 | Screenshots, crop, picture view | Library > Screenshots | Core | Family, owner | Works | 2.6k | Keep |
| 15 | Screenshot OCR and events from screenshots | AI settings, Incoming | Core sheet, needs Mac scripts | Owner | Owner pipeline | scripts | Move to AI helpers |
| 16 | Audio record and player | Library > Audio, assistant button, tile | Core | Family | Works; Linux playback *not checked* | 4.1k with 17 | Keep |
| 17 | Transcription and translation | AI settings, Processing | Off (AI) | Owner | Needs own AI server | in 16 | Keep in AI |
| 18 | Whiteboard (cards, pen, shapes, frames, palette, export) | Library > Boards | Core | Family light; researcher heavy | Very new; 11-entry menu; sheets without Close | 8.3k | Keep simple board; freeze pen and picture tools |
| 19 | Gantt view | A board's view menu | Core (not in surfaces.dart) | Owner, researcher | New | 1.3k | Move to a planning extension, or freeze |
| 20 | GitHub project board | Boards ⋮ | With Developer | Developer | Works | 1.9k with sign-in | Move to Developer only (check) |
| 21 | Search and saved searches | Search tab | Core | Family | Finished | part of core | Keep |
| 22 | Semantic search (model download) | Maintenance | With AI | Researcher | Works; *quality not checked* | 1.7k | Keep in AI |
| 23 | Graph: 6 maps, colour, filters, scope, views | More > Graph | Core | Researcher, owner | Works; unnamed buttons | 4.8k | Keep one map in core, or move all to Research |
| 24 | Linked references and linked pages | Page, Journal | Core | Family | Finished | 0.4k | Keep |
| 25 | Favourites and Recent | Star, chips | Core | Family | Finished | small | Keep |
| 26 | Short commands and "Add to note" (23 items) | Page | Core | Mixed | Works; crowded sheet | n/a | Keep about 8 for family; hide the rest |
| 27 | Formulas | Note | Core | Researcher | Finished | n/a | Keep, hide the button without Research |
| 28 | Mermaid and UML diagrams, charts from CSV | Note | Core | Researcher, developer | New | *not checked* | Keep drawing; no new types |
| 29 | Filtered reports and PDF export | Add to note > Report, page menu | Core | Researcher | Works | n/a | Keep "Share as PDF"; move Report to Research |
| 30 | Sync with Nextcloud or WebDAV | Settings > Devices and backup | Core | Family (hard to set up) | **Known faults**; exit test never passed | 9.2k | Keep; fix before anything else |
| 31 | Direct sync between devices (pairing) | Devices | Core | Family | Known faults; not tried by a second person | 4.1k | Keep; prove it |
| 32 | Typing together | Sync, a switch | Core, off | Family, class | Experimental | 0.8k | Hide until tested |
| 33 | Devices dashboard, Activity, Older versions, Waiting | Devices | Core | Family for "is it safe?" | New in 0.50.0 | in 30 | Keep a simple card; details behind it |
| 34 | Note history from revisions | none | n/a | Family | Not built (RC.33); only sync copies exist | 0 | Build a simple version |
| 35 | Shares and group spaces (send files) | Devices and backup > Shares, Vaults | Core | Family, class, supervisor | Never tried with real people (RC.39) | 4.1k | Freeze; decide after a two-person test |
| 36 | Review marks (highlight, comment, tag, entity) | Reading mode | Core | Researcher, supervisor | Works; sheet without Close | small | Move to Research |
| 37 | Vaults (several, external folder) | More > Vaults | Core | Power | Works | 1.1k registry | Keep; hide until a second vault is wanted |
| 38 | Lock and encrypted backup | Devices and backup | Core | Family | Works; *not checked* | small | Keep |
| 39 | Tutorial vault | First start, Vaults | Core entry, market pack | Family | New | small | Keep; cut to family lessons |
| 40 | Import Obsidian or Logseq | Maintenance | Core | Switchers, owner | Works | 1.6k | Keep, under "Bring notes in" |
| 41 | Maintenance tools (Problems, Duplicates, Disk space, Rebuild, Relink, 2 migrations, health report) | Settings > Maintenance | Core | Developer, owner | Mixed | 1.5k disk space alone | Keep Problems and Duplicates; move the rest to Developer |
| 42 | Modules (courses, .anthorumpack) | Maintenance | Core | Teacher | Works | 0.7k | Merge into Extensions |
| 43 | Extensions page and market | Settings > Extensions | Core | Family, author | New | n/a | Keep |
| 44 | Year recap ("Your year") | More | Core (skips surfaces.dart) | Family | New | 1.0k | Keep, but in December only, or an extension |
| 45 | Habits year grid | Code block in a page | Core | Power | New | 0.2k | Freeze |
| 46 | Android updates and desktop self-update, tray, start at login | About, General | Core | All | Works | 0.5k | Keep |
| 47 | Error reports from testers | Question at first start (test build) | Core | Owner | New; GP.2 not ticked | small | Keep for testing |
| 48 | Family tree, family table, life lines | Person page, More | Off | Family | Works; squeezed controls | 1.5k | Keep as extension; offer at first start |
| 49 | Research: Articles, Save link, Document, Build PDF, Draft note, citations, paper pages, Idea hub, Continue reading | Library, page, Journal | Off | Researcher | Works (owner's thesis) | 0.7k and more | Keep as extension |
| 50 | PDF reader and passages | Attachment | Core | Researcher, family | Works; *walk could not load PDFs* | in 4 | Keep reading; passages to Research |
| 51 | Save from the web and browser button | Share sheet, extension | Off | Researcher | New; button installed by hand | 0.5k | Merge with "Save link" |
| 52 | Books and PDFs to pages | Library > New | Off | Family, reader | New; one-day-old fixes | 4.1k | Freeze |
| 53 | Book highlights | Extension page | Off; not in Play build | Reader | New | 0.7k | Merge with 52 |
| 54 | Flashcards | More | Off | Family, student | New | 0.6k | Freeze |
| 55 | AI helpers: servers, Fill info, suggestions, OCR, Review, Processing | Settings > AI, More | Off | Owner | Needs own server; cloud labels unclear | 5.3k | Keep as extension |
| 56 | Links from your day log | AI > Links | Off; needs a Mac worker | Owner | Experimental | in 55 | Freeze; owner tool |
| 57 | OpenLabTwin: loans, students, /loan, out now, refusals | More, Journal, person | Off | Lab | Works for one lab | 1.5k | Move out as a separate package |
| 58 | Digitisation: scan paper to collections | More | Off | Lab, owner | Works for one setup; needs a PC | 5.5k | Move out |
| 59 | News desk and Channels | More | Off | Owner only | Needs a private bot; ND.13 open | 0.7k | Move out, hide from market |
| 60 | Developer: GitHub sources, issue commands, mounts, agent memory, fact decisions | Extension | Off | Developer, owner | Works | 1.9k | Keep as extension, hide on Play |
| 61 | Repo map and Code view, dead code | Page button, Developer | Off | Developer | New | 5.0k | Move out to CLI |
| 62 | Command line, MCP server, language server | Separate download | Outside the app | Developer | Works | not in lib | Keep out of the app's story |
| 63 | Workers: feeds, readings from ESP boards, enrich, fill, format fix | tool/ scripts | Outside | Owner | Experimental | scripts | Freeze |
| 64 | Mac Quick Look, iPad 15 build, iOS build | Finder, sideload | Outside | Owner | Unsigned, not release platforms | n/a | Freeze |

## 2. What a new family user sees

From code and manual, for a fresh vault with every extension off. Not run on a device.

| Place | What is there | Count |
|---|---|---|
| First start | Start writing, Start with the tutorial, I already use Anthorum. Then 3 ways to bring notes. Test builds also ask about error reports | 3 (+3, +1 question) |
| Main bar | Journal, Library, Search, More | 4 |
| Journal | Date picker, time line, Read or edit (5 modes), Add to note; row Agenda, Reading, Incoming, Refs | 4 + 4 |
| Library lists | Notes, Screenshots, Tasks, Calendar, Audio, Boards | 6 |
| Each list | View menu (Cards, Table, Board), search, chips, Filter and group, Save as view | 3 views + 3 tools |
| More | Graph, Your year, Vaults, Settings | 4 (budget says 3) |
| Settings groups | General, Calendars, Devices and backup, Extensions, Maintenance, About | 6 |
| General | Appearance, PDF page size, Start at login, Battery mode, Task reminders (some per platform) | 5 |
| Devices and backup | Local folder, Vaults, Sync, Devices, Lock and backup, Shares | 6 |
| Maintenance | Problems, Health report, Duplicates, Disk space, Import vault, Modules, Clean up imported notes, Rebuild index, Relink vault, Migrate entity types, Migrate namespace titles | 11 |
| Extensions | 11 switches (10 on Play), Browse, packs, short commands | 11+ |
| About | Version, auto update, check updates, Insert formatting, Privacy | 5 |
| Page menu | Linked pages, Share as PDF, Favourite, Add a line with the time, Delete page, sometimes Convert namespace and Redo | 4 to 7 |
| Person page | Add parent, Board, Add picture, Edit details, Add to Google Calendar, Change kind icon, Timeline | 7 |
| Add to note | 11 Insert, 6 Text style, 6 Structure | 23 |

`lib/surfaces.dart` does not list "Your year", "Add a line with the time", the whiteboard, Gantt, Disk space, the tutorial or diagrams. So `test/surfaces_test.dart` cannot see them grow.

### Items a family user would not understand or need

| Where | Item |
|---|---|
| Journal and page | Source, Preview, Split; "Refs"; "Incoming"; a header that says "Only on this device. Set up sync" |
| Add to note | Citation, Attachment (vs Audio), Monospace, Equation, Blocks, Draft note, Report, Save links as articles, Part of |
| Library | Table and Board views, Save as view, kind chips |
| Boards | Pen settings, palette from picture, frames, Gantt, "Note/entity" |
| Page menu | Convert namespace, Linked pages (as a name) |
| Person page | Change kind icon, Board, Add to Google Calendar |
| Graph | All six maps; Territory, Topics, Neighbourhood, Structure; Scope; "Document"; "mounted spaces" |
| Calendars | IADE, "Other (ICS link)", "secret iCal address" |
| Devices and backup | WebDAV, Local folder path, vault, pairing ID, "via relay", Shares vs Devices vs Sync |
| Maintenance | Disk space, Modules, Rebuild index, Relink vault, both Migrate entries, health report (JSON) |
| About | "Insert formatting" (it opens Typst help), "Download the latest release from GitHub" |
| Extensions | OpenLabTwin, Digitisation, News desk, Developer are listed to everyone |

The button walk's role reviewers also flagged the words "database", "sync", "vault", "index" and "entity".

## 3. Overlaps and duplicates

| # | Job | The ways that do it | Note |
|---|---|---|---|
| 1 | "Board" | Whiteboard; entity page "Board" (cards, table, Gantt, whiteboard); Board view of a list; GitHub project board | Four meanings of one word |
| 2 | Lists and tables | Library cards/table/board; CSV table; "Open database" entity table; family table; Digitisation collection table; repo map list | Mostly one engine, but many names |
| 3 | Time views | Journal; Calendar; Agenda; Tasks "by when"; Gantt; entity Timeline; Graph Timeline; family Life lines | |
| 4 | Graph-like views | 6 graph maps; Repo map Areas; Code tree and graph; Disk space tree and graph; family tree | Three graph or tree engines at least |
| 5 | Sync and copies | Nextcloud; WebDAV; a desktop-synced folder; direct pairing; typing together; share files; group spaces; GitHub push; encrypted backup | The biggest source of faults and confusion |
| 6 | Bringing things in | Import vault; Modules; Browse extensions; Install from GitHub; Save link; Save from web; share sheet; Import Markdown articles; screenshot Import; audio Import file; books; highlights; shared file; photos (scan) | At least 14 doors in 7 places |
| 7 | Add-ons | Extensions page; Maintenance > Modules; market; packs; mounts | Modules should be one page with Extensions |
| 8 | "Review" | More > Review (AI suggestions); Review button in reading mode (comments); Duplicates "Review"; Sync "Review" button | Plus "Problems" and "Incoming" |
| 9 | AI entry points | AI settings (Servers, Audio, Articles, Screenshots, Links); Fill info; Review; Processing; semantic search (in Maintenance); Mac workers; MCP server | No single "what runs where" page |
| 10 | Old versions | Sync "Older versions"; `.anthorum/undo`; `_system/revisions` (no screen); Undo | A user cannot ask "show me yesterday's text" |
| 11 | Namespaces | Page menu "Convert namespace"; Maintenance "Migrate namespace titles" | Same job twice |
| 12 | Family links | "Add parent" (writes "Part of" without the family extension, by the code label); Family tree's "Add parent" | *Behaviour not checked*. It was a fault in 0.48.0 testing |
| 13 | Reading material | Articles; Screenshots; books; PDF reader; highlights; paper pages; Readwise import | |

## 4. Faults and unfinished work that matter to a first outside tester

Ranked. "Open" means unticked in the tracker or listed as known. I did not reproduce any.

| Rank | Fault | Source | Effect on a tester |
|---|---|---|---|
| 1 | The three-day sync test has never passed | RC.1, G1 | Trust in the whole app |
| 2 | 0.49.1 and older could lose text in sync. Fixed in 0.50.0, one day old. All devices must update | CHANGELOG 0.50.0 | Lost text if one device lags |
| 3 | A new table can overwrite the table above it | RC.2 | Lost text |
| 4 | First sync of an existing vault can raise false conflicts | RC.3 | Scares the user on day one |
| 5 | Conflict dialog shows one text in "Text to keep", not both versions | Walk, `Q2-CONFLICT` (AI reviewer, one screen) | Wrong choice loses text |
| 6 | Pairing screen: the merge of two sets of notes is the large button, Cancel is plain text | Walk, `D4-COST` | Two people's notes merged by mistake |
| 7 | Mac crash, cause not fixed | SR.3 | Crash |
| 8 | Linux freezes at "Finishing sync" | SR.2 | Stuck. Linux also has no auto-update |
| 9 | No note history screen | RC.33 | No way back after a mistake |
| 10 | 11 sheets have no Close, Cancel, Done or Back | Walk, `M-CLOSE` | Older users get stuck |
| 11 | Unnamed buttons and fields (20 in the walk, 9 `M-NAME` findings) | Walk | Screen reader users cannot use them |
| 12 | 44 cut texts at large size, 69 small tap targets | Walk, `M-CUT`, `M-SIZE` | Parents with large fonts |
| 13 | Phone text selection and keyboard jump | RC.29 (old owner report) | Daily annoyance; *current state not checked* |
| 14 | No user guide, no one name per feature. The manual is 57 KB and has no section on family sharing | RC.27, RC.28 | Tester cannot learn alone |
| 15 | Manual says "no realtime collaboration", but Typing together shipped | USER_MANUAL | Wrong information |
| 16 | AI switches and share options do not say which model or where it runs | Walk, `PR-AI` | Privacy worry |
| 17 | Shared spaces and direct sync never tried with a second person | RC.39, RC.40 | Unknown |
| 18 | A test build and a release build differ: Play has no self-update and no highlights; Windows is unsigned; Mac is ad-hoc signed | play_build.dart, README | Install friction |
| 19 | No update channels; error reporting just added | CH.1, GP.2 | Every release reaches every tester at once (*channel state not checked*) |
| 20 | From the last phone round: a number next to "Agenda" has no word; "Bad state" after a failed board save; share guests counted as devices | persona report 23 Dec | Confusing |

**Tracker accuracy.** WIN.1 (one instance on Windows) and WIN.2 (line endings) are still open in the tracker. The code already has a mutex in `windows/runner/main.cpp` and an `eol=lf` rule in `.gitattributes`. They look done but not ticked (*not checked on a Windows PC*). The open list may overstate some faults.

**About the button walk.** It pressed 1,054 of 1,159 buttons on Linux at an older commit (6d687888). Its 5 errors (PDF library, audio plugin, two file pickers) may come from the test machine; *not checked*. If they are real, PDF reading, audio and file picking are broken on Linux. Its 230 findings are a first run, mostly measured; it judged 75% of the judged ones real.

## 5. Scope: additions against fixes

Counts are bullet points in CHANGELOG.md, placed by GitHub release date. A bullet is not a feature of equal size. Git history here is shallow, so commits were not used.

| Week (Mon) | Releases | Added / New | Changed | Fixed | Fixes per addition |
|---|---|---|---|---|---|
| 30 Nov to 6 Dec | 10 | 61 | 35 | 50 | 0.8 |
| 7 to 13 Dec | 10 | 43 | 18 | 53 | 1.2 |
| 14 to 20 Dec | 12 | 48 | 41 | 43 | 0.9 |
| 21 to 24 Dec (4 days) | 10 | 81 | 42 | 145 | 1.8 |
| **Total** | **42** | **233** | **136** | **291** | **1.2** |

Plain answer: **yes, scope is growing faster than proven quality.**

- The fix count is high, so work on quality is real. The last week had many fixes.
- But additions do not slow down. The last four days had the most additions of any week.
- Many fixes are for things added days or hours before. So the fix count partly measures the churn of new code. (*Share not measured.*)
- The oldest goal (sync for three days) is still not passed.
- The proof side has not moved: one user, no second-person sync, no shared space tried.
- The roadmap's own rule 4 says no feature goal while a sync or data-loss fault is open. It is not being followed.

Size now: about 143k lines in `lib/` (10k generated), 112 screen, sheet and dialog classes (88 framed, 6 parts, 18 without a design frame). The tracker has 354 open items, 60 of them in G8 and 23 ideas.

## 6. Shapes to choose from

"Cost" is what is lost and what work is needed. Line counts are rough.

| Shape | Keep | Cut or move out | Cost and trade-off |
|---|---|---|---|
| **A. Family journal only** | Journal, tasks, calendar, people, photos, audio, search, one sync way, family tree on | Graph, tables, boards, AI, research, lab, developer, books, flashcards | Most work is removal and migration. About a third or more of the code leaves the product (*estimate*). Smallest to support. The owner loses daily tools and needs a second build or another app. The thesis, which needs research features, suffers |
| **B. One core, honest extensions** (the current idea, finished) | Small core; family tree, research, AI as extensions | Lab, scan, news, repo map hidden from family builds; Maintenance trimmed | Least disruption. Code stays, so faults and size stay. Needs discipline: a surface test that sees every entry, and a freeze. Extensions are still not separate |
| **C. Two builds from one codebase** (Family and Workshop) | Family build compiles only the core; Workshop has everything | Nothing deleted | Needs build flags, two test sets, two store listings. The Play build flag shows the start of this. Vaults shared between builds must keep hidden data safe |
| **D. Researcher's lab notebook** | Notes, citations, PDF, documents, graph, tables, scan, lab loans, sync | Family tree, flashcards, books, news | Fits the thesis and the articles. Competes with mature tools (Zotero, Obsidian, Logseq). Leaves the family aim |
| **E. Developer's own tool** | Everything as now, plus agents, MCP, repo map | Store plans, onboarding, design polish for strangers | Cheapest today and very fast. Drops the public test and family use. Sync faults still hurt the one user |
| **F. Platform with a market** | Small engine; all features as real packages | Built-in code for optional features | Matches "power comes from extensions". Needs a plugin runtime or a package system for screens, which the docs say does not exist. Largest cost, security review, stable format and API. No outside authors yet |
| **G. Format and tools first** | The Typst note format, package, CLI, a thin app | Heavy app features | Strong for publishing and agents. Family users would not come for a format |
| **H. Shared family memory** | Family tree, people, photos, audio, scanned papers, sharing between relatives | Tasks power, boards, research, developer | A clear, unusual product. Depends on the least proven part (sharing) and on digitisation that now needs a PC |

Questions that decide between them:

1. Who must be able to use it in March: the family, testers, or the examiner?
2. Is the thesis a product feature or the owner's private use?
3. May the family version and the owner's version differ?

## What was not checked

- Nothing was run. Screens and counts come from code, the manual and reports.
- Per-platform differences in menus.
- Whether each extension hides every entry it should.
- The market repository and packs on GitHub.
- `docs/plans/activity-plan.md` was sampled by ID and counted, not read whole.
- Maturity labels are judgement.
