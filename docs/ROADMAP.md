# Anthorum roadmap

Status: draft for the owner. Dates are suggestions until the owner answers the questions at the end. The state of each task is on the board, not here.
Master copy: the owner's vault (note `20261220-anthorum-roadmap`); this file is the repo copy.
The tasks themselves are on the roadmap board (One list, below); this file says what each goal means and when.

## One list

Owner, 2026-12-22: the roadmap must be one source of truth for planning and working.

| Place | What it is |
|---|---|
| Vault note `20261220-anthorum-roadmap-board` ("Anthorum roadmap board") | **The list.** Every planned task under its goal, with its list (Now, Next, Later), status and dates. The owner adds, moves, renames, finishes and cancels here. |
| `docs/plans/activity-plan.md` | The technical detail of the same tasks, under the same ids, and the history. |
| `docs/roadmap/anthorum-roadmap-board.typ` | Public copy of the board, made by the script. The website reads it. Do not edit it by hand. |

`python3 tool/roadmap.py sync [board note]` makes them equal: the board decides title, goal, column and dates; an item closed on either side is closed on both (to open it again, open both); a new tracker item goes onto the board; a board task without a tracker id is reported and stays out of the public copy. CI fails when the tracker and the copy differ; the stored number of open tasks per goal may be behind, because `sync` without the note leaves it alone and the Mac's sync job writes it. The vault itself is not reachable from CI, so whoever works with the vault runs the sync with the board note: run it on a fresh copy of the note, write it back only if the note has not changed meanwhile, and give an id to every task it lists.

### Now, Next, Later

Owner, 2026-12-28: the plan fits one screen. Every open task is in exactly one list, the column it stands in on the board:

| List | What is in it |
|---|---|
| **Now** | What is being built. A task moves here when its work starts. |
| **Next** | At most ten tasks. A pull request that adds an eleventh fails; one that the owner adds on the board goes through, and the lists say to move one to Later. |
| **Later** | Everything else, ideas and parked tasks too. Read only when Now is empty. A new task starts here. |

- `python3 tool/roadmap.py next` prints Now and Next and counts Later; `later [goal]` prints every task in Later under its goal.
- `python3 tool/roadmap.py move ID now|next|later` moves a task in the repository; on the board the owner drags the card. When a task leaves Next, a new one can come from Later.
- `python3 tool/roadmap.py status` prints the same three rows as the table for the owner.
- `python3 tool/roadmap.py show ID` prints one task with its section of the tracker, so nobody reads the tracker whole.

The goals G1 to G11 are a tag that says what a task was for. They no longer choose what comes next.

`python3 tool/roadmap.py merged` names open tasks whose id is on merged work. It ticks nothing: such a task may be done, may have parts left or may wait for a check on a device. Go through its list in the weekly review: close the task, or write in its line what is left. Work that named no task is found by `tool/plan_check.py`, before each release ([facts.md](dev/facts.md)).

A task whose work is in the app never looks open. The pull request that does the work ticks it, or ends its line in the tracker with what is left: `(2026-12-30: built in PR 1; left: a try on a phone)`, or `partly built in PR 1; left: ...`. The lists above then show it, `later` puts the built ones at the top, and CI fails when a commit title names an open task and its line stays as it was. A change that names no task but touches half or more of the app files an open task lists is asked about it too: change the task's line, or write `Not this task: ID (reason)` in the pull request. So a task that will change code lists its `files`. A task without them is not caught.

## Ideas

Owner, 2026-12-22: everything I bring up without a direct instruction to do it now is stored first, and we think about it when we plan.

- **What goes in:** every idea, check or question of the owner that is not a direct instruction for now and not urgent. On the board it is a task with the tag `idea` in Later; in the tracker it is ``- [ ] `idea` ID.n text`` in the section Ideas. One that must stay private is added to the vault note only, with the tag `private`.
- **Until planned:** nobody works on it. The planned work comes first.
- **Planning session** (the Monday review, or when the owner asks): go through the ideas (`tool/roadmap.py later idea`). Each idea gets a goal tag (`g1`.., with dates or a parent if it needs them), or is linked to the feature it belongs to (`parent`, then its goal's tag), or `later`, or is cancelled. The sync gives the tracker item the same tag. An idea that the owner moves to Next or Now is an order to build it.
- The tag `later` is different: planned, but parked on purpose. It is in the list Later too.

## Why this exists

From 6 to 20 December the project shipped a lot (0.38.6 to 0.44.1, the rename, sharing, P2P, scanner, persona fleet, devices dashboard concept), but without a plan above the task list. The activity plan now holds **158 open items** (about 46 are device checks, about 23 are "later" or "optional"), so nothing says what comes first. The rename added new breakage (Android P2P name, Mac jobs, Nextcloud "no server" on the phone, sync crashes). This roadmap puts the work into a few goals with an end date and an exit test.

## Working rules

1. **Now, Next, Later** (above). A new idea goes to Later, not into Now or Next.
2. **Each goal has an exit test** (what is true when it is done) and an end date.
3. **Weekly review, Monday 09:00 Lisbon:** done, late, what moves from Later to Next. Start with `tool/roadmap.py merged`. Ten minutes, one vault note.
4. **Stabilise before new features:** a goal that adds features does not start while a sync or data-loss bug is open.
5. **Release per goal, not per fix** (owner rules of 15 and 17 Dec).
6. **The Gantt view shows this file** once it exists; until then the table below is the plan.

## Goals

| # | Goal | Window | Exit test | Depends on |
|---|---|---|---|---|
| G1 | **Sync works again** (Nextcloud + P2P, rename fallout fixed) | 21 Dec - 3 Jan | Phone, Mac and Linux sync one vault for 3 days with no "no server", no crash, no freeze; a release with these fixes | - |
| G2 | **Plan in the app**: Gantt view + roadmap level (the Gantt view shipped in 0.45.0) | 21 Dec - 10 Jan | This roadmap is a board in the vault, shown as Gantt on Mac and phone | design answers |
| G3 | **Thesis proposal approved** (gap from literature, supervisor feedback) | 21 Dec - 15 Jan | The supervisor's written OK on the proposal | supervisor |
| G4 | **Lab back**: device checks and PC jobs | 5 - 31 Jan | PC and Linux node restarted; the device-check backlog (about 46) is run once and closed or re-filed | campus opens 4 Jan |
| G5 | **Sync and devices redesign** (dashboard, roles, jobs, pairing as devices only) | Jan - Feb | Devices view of the 19 Dec concept in the app; jobs fall back from PC to Mac | G1 |
| G6 | **Paper archive results** (113 GoPro photos + 32 PS4 scans) | Feb | Fields extracted on the PC, accuracy table (DS.11, DS.13) in the thesis | G4 |
| G7 | **Extensions and marketplace** (core vs extensions plan of 15 Dec) | Feb - Mar | Digitisation, News desk, OpenLabTwin install from the Installed list | G5 |
| G8 | **Public test** (website, stores, Universe packages, editor extensions) | Mar - Apr | anthorum.org download, `@preview/anthorum` on Universe, VS Code / Zed extension, forum post | G7 |
| G9 | **Thesis evaluation and writing** | Mar - Jun | Chapters drafted from the vault, with UML class and sequence figures; evaluation data from G6, G10 and the persona fleet | G3, G6 |
| G10 | **Local AI benchmark** (model alone vs Anthorum vs 5 local-first apps, Mac + generic Windows laptop, own small model, yearly competition) | Later (owner 21 Dec: future task) | Results tables for B1-B4 on both tiers; "Recommended for this device" packs in the app; data in G9 and the articles | G1, GF |
| G11 | **Faster development**: plan, repo map, memory and tests work as one path (owner 22 Dec: main focus) | 23 Dec - 10 Jan | Checks under 15 minutes; a new cloud session has map, tests and decisions; the next task in one command | small projects test (RC.77): next release |

The core of the app and the thesis is how it learns from decisions and repairs notes (tasks SL.1 to SL.12, goal G8, done before the first testers): [How Anthorum learns and repairs](learning-and-repair.md).

Order until 10 January (campus closed until the 4th, remote only): G1 and G11, with G3 in parallel; what is left of G2 is a phone check.

## Rename fallout (part of G1)

| Problem | State |
|---|---|
| Android P2P broken by the old JNI name | fixed in 0.43 |
| Mac background jobs used `org.tylog.*` | switched to `org.anthorum.*` 16 Dec |
| Nextcloud shows "no server" on the phone again | open, sync thread |
| Mac app crashes after a Nextcloud sync; Linux freezes at sync end | open |
| `@preview/anthorum` and `anthorum-diagram` on Typst Universe | ready 24 Dec, waiting for the Universe review (RN.2, TV.3) |
| GitHub repository | moved to the `anthorum` organisation on 24 Dec |
| Old helper name in the notes of existing vaults | `anthorum rename-helper` is in 0.49.1; run it per vault, after testing |

## Publications (article series, added 2026-12-21, parked)

Owner 2026-12-21: future task, not in the current goals; every AR item is tagged `later`. Seven articles (A1-A7); each is also a thesis chapter. Plan with venues, deadlines, evidence and state: vault note `20261221-article-series-plan`. Tasks: activity plan section AR.

| Article | Goal it will belong to | Venue | Deadline |
|---|---|---|---|
| A1 gap and conceptual model | G3 | ACM Hypertext 2027 (preprint first) | expected Mar-Apr 2027 |
| A2 systematic review | G9 | journal | own target Jun 2027 |
| A3 system paper (plain Typst files as the one store) | G8 | ACM DocEng 2027 | abstract 13 Apr, paper 20 Apr 2027 |
| A4 graph format (GF) and agent memory | G9 | K-CAP 2027 | expected Jun-Jul 2027 |
| A5 main experiment (correction reaches every agent) | G9 | IUI 2028 or CHIIR 2028 | expected Oct 2027 |
| A6 local models on ordinary laptops | G10 | EPIA 2027 | expected May 2027 |
| A7 paper archive digitisation | G6 | TPDL 2027 or DocEng 2027 short | expected May; 4 Jun 2027 |

## Later (parked, not in any goal)

IoT sensors and hubs, Syncthing-style introducer, ontology-anything ideas (RM-OA: call edges, quote check, Mermaid/GraphML export, colleague data test, Obsidian-like graph view), OpenBoard ideas for the board (OB: agents claim cards, history per card, ⌘K for every action, commits on a card), hand-drawn UML and the other Mermaid types (UD.4-UD.9), vault merge, memory pilot stage 3, LSP P3 items, iroh-docs tickets, Play Store build, teaching course space.

## Activity plan triage

Every open item in `docs/plans/activity-plan.md` gets one goal tag (G1-G9) or `later`. Items with neither are closed as stale. Device checks go to G4 in one batch instead of one per feature.

Done 2026-12-20: 164 open items -> G1 5, G2 3, G3 1, G4 24, G5 16, G6 2, G7 4, G8 25, G9 6, later 66, 11 closed as stale. A new item takes its goal tag when it is added.

2026-12-22: the owner missed UML and Mermaid in the roadmap. Added UD (class and sequence diagrams in G9, the rest later) and RG (sync steps, links across vaults, extension vaults, update channels and other planned work that had no tracker item). The full list moved onto the board the same day.

2026-12-22, later: the owner found more missing. Added RC (67 items from the project chat, notes and plans that had no tracker item) and AR (nine article tasks), and made the board the one list.

## Questions for the owner (suggested answers)

1. Is the MSc submission date known? Suggested: plan for end of June 2027; tell me the real date.
2. Three goals at a time and a Monday review? Suggested: yes.
3. ~~G1 sync before any new feature?~~ Owner 20 Dec: build the Gantt now and ship it in the same release as the sync fix.
4. ~~Should the roadmap live as tasks on a vault board?~~ Yes: the board is the one list (2026-12-22).
5. ~~Triage the open items?~~ Owner 20 Dec: go; done by Claude (PC frozen), see the triage file.
