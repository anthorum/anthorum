# Audit and rethink of the whole app, 25 December 2026

Base: commit `e1eb3cf` (release 0.50.1). Five parts ran side by side: code audit, product audit, two rounds of research, and the maps. Full reports:

- `docs/audits/2026-12-25/A-code.md`, `B-product.md`, `D-maps.md`
- `docs/research/2026-12-25-competing-apps.md`, `docs/research/2026-12-25-strategy-alternatives.md`

This page joins them. The owner chose shape 1 on 25 December (tasks FZ.1 to FZ.9); nothing is built yet. It builds on the review of 24 December.

## The short answer

The idea holds. Nobody else stores a journal as Typst files on phone and desktop, takes it to a thesis PDF, and keeps a family tree beside it. The shape does not hold: the app is one product for three audiences, built faster than it is proven.

| Fact | Number |
|---|---|
| Production Dart | 222,149 lines in 664 files, tests about the same |
| Features a user can meet | 64 |
| Extensions | 11, all compiled in; switching one off hides menus, removes no code |
| Releases in December | 42 (233 additions, 291 fixes) |
| Main branch, last 14 pushes | 4 green, 9 red (Mac runners and two flaky tests) |
| The 3-day sync test | never passed |
| People who have used the app | one |
| Tool scripts | 139, of which 64 have no caller |
| Dead code (sure) | 75 declarations, 2,262 lines (was 60 / 971) |

## What the 24 December review said, and what is new

It said: no rethink of the idea, freeze and finish. That still stands. New since then:

1. **Extensions are cosmetic.** The plan says "small core, power as extensions". In the code an extension is a menu switch. Eight features (whiteboard, Gantt, disk space, tutorial, diagrams, habits, year recap, live editing) are in the core without being on the core's own list.
2. **One screen object owns the app**: 20,629 lines in 29 parts, and growing. About 20 folder pairs import each other. This is why each new feature costs more than the last.
3. **Sync has three paths** (Nextcloud, device to device, live editing) and is where text was lost. The device path reuses the Nextcloud rules, which is good; live editing is a third rule set.
4. **Notes are indexed twice** (the core index and SQLite), with two searches.
5. **Product work lives outside the product**: 13,000 lines of Python workers that run only on the owner's machines.
6. **The same word means several things**: "board" four, "review" several; about nine ways to sync, share or copy; at least 14 ways to bring content in.
7. **Research**: the apps ordinary people keep (Apple Journal, Day One, Journey) do one job with a simple start. The apps that ask users to build a system stay with enthusiasts. Paying projects sell hosted sync or storage, not paid code extras. A market before outside users brings review work and no authors. Studies of agent-written code find the speed gain fades while complexity stays.
8. **Getting it installed** is a wall for family: side-loading, and Play asks 12 testers for 14 days.

## Shapes to choose from

| Shape | What it means | Cost |
|---|---|---|
| **1. Freeze, then core and real extensions** (recommended) | Four weeks with no new features. Sync passes its test. Dead and wave material is deleted. A test enforces layers; the screen object is split flow by flow. Then extensions become packages that can be left out of a build, starting with the self-contained ones (repo map, scan, family, diagrams). The market waits for outside users. | Least loss. Needs the freeze to hold. |
| **2. Two builds: Family and Workshop** | The family build compiles only the core; the workshop build has everything. | Double testing, two store entries. Works best after shape 1's package step, so it can follow it. |
| **3. Family journal only** | Cut to journal, people, tasks, calendar, photos, audio, search, one sync way. | A third of the code leaves. The owner and the thesis lose their tools. |
| **4. Researcher's notebook** | Aim at thesis and lab; family later. | Leaves the family aim; competes with Zotero and Obsidian. |
| **5. Go on as now** | Features first. | Each feature costs more; the first outside tester meets the sync faults. |

Why shape 1: it is the only one that fixes the cause (no boundaries) and loses nothing. Shapes 2 and 3 become cheap after it, so the choice between them can wait for the first testers.

## Proposed order for shape 1

1. **Safety first (week 1):** sync text-loss tasks (RC.2, RC.3, ND.13, AU.7), the 3-day sync test, note history (RC.33). Live editing stays off for others until then. Main green: goldens off the merge gate, two flaky tests fixed.
2. **Delete (week 1, side by side):** 42 wave scripts, caller-less scripts, the portable database copy, the button-walk trial table out of the shipped package, `PLAN.md`. Rule: a tool needs a caller or goes.
3. **Boundaries (weeks 2 and 3):** a test that forbids upward imports, with today's count as the ceiling; the screen object loses one flow at a time; one index, one search.
4. **One front door (weeks 2 and 3):** every surface on the core's list, by a test that finds entries itself; Maintenance without developer tools; one word per thing ("board", "review"); a guide.
5. **Real extensions (week 4 on):** repo map, scan, family tree and diagrams as packages a build can leave out.
6. **First people:** 5 to 10 testers for two weeks, Android and Mac only; Windows and Linux marked experimental.

Not now: market growth, new extensions, paid extras, more platforms.

## Practices to take from others

| Practice | From |
|---|---|
| AI off by default; a private mark keeps a note away from AI; ask before an AI tool runs | Joplin, Reflect, Trilium |
| Sync status always visible; a screen for conflicts and broken links | Apple Journal, SilverBullet |
| Ask before a shared folder or pack can switch on workers, MCP or cloud AI | lesson from SiYuan and plugin incidents |
| Scan every extension version before it is listed | Obsidian |
| An importer for people leaving a closing app (Mem closes 15 January 2027) | market gap |

Open, time-bound: NLnet lists a funding deadline of 3 January 2027; which fund fits is not verified.

## What the audits found by hand, as checks for our own tools

The owner, 25 December: what the audit finds must become method in the app's own repo map and dead-code tools. Tasks FAST.41 to FAST.47 in the activity plan:

| Found by hand | Check to build |
|---|---|
| 64 scripts with no caller | Dead code covers scripts: Python, shell and Dart tools that no code, CI file, Makefile or other tool names |
| Call edges exist for Dart only | Call edges for Python and Rust, so their dead code is sure, not guessed |
| `browser/background.js` flagged wrongly | Entry points come from manifests (browser extension, workflows, `pubspec` executables) |
| 1,199 lines of trial data counted as dead code | Data tables and test fixtures are their own class in the report |
| About 20 folder pairs import each other | `explore.sh --cycles`: folder and file cycles, with a ceiling in CI that may only go down |
| A 20,629-line library | A size ceiling per library in the same report |
| Eight features missing from `surfaces.dart` | The surfaces test finds menu entries, routes and pages in the code itself |
| About 106 dialogs built by functions, not in the screen inventory | The inventory lists function-built dialogs and sheets |
| Tasks open in the tracker though merged (WIN.1, WIN.2) | `roadmap.py` names open tasks whose id appears in a merged pull request |
| Same word for several things | A glossary check on user-facing strings ("board", "review") |

## Waits for the vault

The vault on the Mac is read-only until its sync is confirmed. Waiting: this page as a note, the board's dates and statuses for G7 and G8, the new tasks on the board, the vault's own repo map and atlas.
