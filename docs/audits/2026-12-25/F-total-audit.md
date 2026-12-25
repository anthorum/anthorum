# Total audit, 25 December 2026

The audit of the morning (files A, B, D here) sampled. This one counts. Every code file was read from first to last line by a reader, and each reader filled one row per file. The detailed reports hold unfixed faults, some of them about privacy, so they stay in the project's private files; this page holds the method, the counts and the plan.

## Coverage

The list of files comes from the repo map (`tool/explore.sh`), 5,285 files at commit `d82bbb5`, plus the 141 files that changed on main during the day (to `2a37f1b`).

| Kind | Files | Lines | State |
|---|---|---|---|
| Code (app, core, packages, tools, platform folders, workflows) | 1,422 | 284,000 | all read, 35 parts; 1,410 files matched by path in the merged rows, the other 12 are in their report under a short name |
| Changed during the day | 141 | 15,600 changed lines | all read |
| Documents | 1,610 | 102,000 | 2 of 9 parts read; 7 wait for account limits on the Mac |
| Tests | 1,294 | 249,000 | indexed per file, not read line by line; 4 parts wait |
| Design files, generated code, data | 959 | 331,000 | 1 part waits |

Readers: 18 code parts by cloud workers, 17 code parts and the documents on the Mac by the owner's own Claude (10) and Codex (9). Nothing was run: findings come from reading, and the worst ones were checked a second time in the code.

## Findings

| Severity | Count | Meaning |
|---|---|---|
| 1 | 59 | data can be lost, or privacy or security; 56 confirmed in the code on a second read, 1 partly fixed, 2 need a device |
| 2 | 219 | wrong behaviour or a crash risk; of the 40 an ordinary user would meet first, 37 confirmed |
| 3 | 389 | upkeep or speed |
| 4 | 189 | polish |

By kind: bug risk 230, error handling 113, speed 81, data loss 78, dead code 60, document mismatch 59, wording 55, security or privacy 52, duplicate 47, layering 31, missing test 22, old name 20, access 8.

Where faults cluster (severity 2): the vault core, import, the editor.

## Features

103 features, each with its way in, gate, code size, tests, guide and findings.

| State | Count | | Verdict | Count |
|---|---|---|---|---|
| solid | 24 | | keep as is | 27 |
| works with faults | 75 | | fix | 43 |
| unfinished | 1 | | consolidate with another | 15 |
| dead in effect | 3 | | move to an extension | 14 |
| | | | remove | 4 |

11 features had no guide. Four surfaces that the plan calls extensions have no gate.

## What to do, in order

1. **Before any outside tester: tasks AUD.1 to AUD.25.** What a user can lose: a recording when a save fails; characters in their own text after an edit; page properties on Edit details; all settings of one kind after one unreadable file; a scanned page; a typed table value. Eight of the 25 are privacy or security items and are named only by number here.
2. **Root causes, not single faults.** 17 patterns cover 137 of the findings. The largest: a settings file that cannot be read is replaced by defaults; captured data is held only in memory until saved; the result of a write is ignored; a write is not atomic. One helper and one test per pattern (CON.3 is the first).
3. **Consolidate: tasks CON.1 to CON.10.** 24 groups of the same logic written twice or more, about 2,000 lines. Dead code that is sure: about 3,850 lines. Another 23,000 lines (mostly finished experiments under `tool/`) need the owner's word. Speed: after any deletion each index pass reads the whole vault several times; several screens walk the vault inside `build`.
4. **Extensions.** Scan, news and flashcards can leave the build cheaply and prove the seam (CON.9). AI, developer tools, family tree and OpenLabTwin are tied into the home screen and follow after the split (FZ.4, FZ.7).
5. **Platforms for first testers:** Android; Windows with notes; Mac only with help (signing); iOS not yet.

## The guides

The readers checked each document they met against the code: 148 stale statements and 92 missing descriptions. About 115 stale statements are corrected in the same pull request as this page (30 documents), and the handbook has new sections for the features it did not describe. Left: about 30 gaps in developer documents, and the choice of what to archive among 1,600 plans, briefs and research files (waits for the document parts).

## The repo map as an audit tool

It was used by every reader, and 36 of 39 reports say its file view (who imports, who calls) helped. It could not carry the audit:

| Gap | Effect in this audit | Task |
|---|---|---|
| Parallel calls crash (a copy and a delete run outside the lock) | 15 of 24 calls failed in a test; readers retried | FAST.48 |
| No list of files with a "read" mark | the coverage list was built by hand from the map's JSON | FAST.49 |
| Uses that are not plain calls; class and extension members | "nobody uses this" could not be proven; grep instead | FAST.50, FAST.51 |
| Parts, barrels, tests that reach a file | file view undercounts users | FAST.52 |
| Scripts run by CI or shell; Rust paths | tools looked unused | FAST.53 |
| Wrong answers and the freshness check (old repository id) | misleading first line | FAST.54 |
| Dart to Kotlin, Swift, C++ | platform code has no users | FAST.55 |
| Documents | paths in guides not checked | FAST.56 |
| Features (files, screens, settings, workers, guides, tests of one feature) | the 103-feature table was built by hand | FAST.57 |
| Dead code precision | false positives | FAST.58 |

With FAST.48, FAST.49 and FAST.57 the next total audit starts from one command.

## Still open

- Seven document parts, four test parts and one design part: running on the Mac as account limits allow; this page gets their counts.
- The learning and healing layer has its own audit: `E-learning-and-healing.md`.
- Nothing was run on a device. Each AUD task starts with a test that shows the loss.
