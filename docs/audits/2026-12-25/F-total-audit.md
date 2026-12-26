# Total audit, 25 December 2026

The audit of the morning (files A, B, D here) sampled. This one counts. Every code file was read from first to last line by a reader, and each reader filled one row per file. The detailed reports hold unfixed faults, some of them about privacy, so they stay in the project's private files; this page holds the method, the counts and the plan.

## Coverage

The list of files comes from the repo map (`tool/explore.sh`), 5,285 files at commit `d82bbb5`, plus the 141 files that changed on main during the day (to `2a37f1b`).

| Kind | Files | Lines | State |
|---|---|---|---|
| Code (app, core, packages, tools, platform folders, workflows) | 1,422 | 284,000 | all read, 35 parts; 1,410 files matched by path in the merged rows, the other 12 are in their report under a short name |
| Changed during the day | 141 | 15,600 changed lines | all read |
| Documents | 1,610 | 102,000 | all 9 parts; guides and references read one by one, about 820 machine-made wave briefs classified by folder after reading 5 to 8 of each |
| Tests | 1,294 | 249,000 | every file indexed (what it tests, smells) by script, 136 read in full; not read line by line |
| Design files, generated code, data, workflows | 959 | 331,000 | checked by folder and script; all workflows read |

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

## Documents, tests and CI

These parts add about 150 findings to the 856 of the code.

- **Documents.** Of 1,610 files about 67 are guides and references a user or contributor reads. The rest are working records: wave briefs, old plans, research, audits, handoffs. Many name scripts that no longer exist. Proposal: keep the 67, move the records to a private archive (CON.11). Ten findings at severity 1 are about this repository's own files and are one privacy task (AUD.27), to be done first.
- **Tests.** 1,294 files. The audio package's 82 tests, the Typst view test and the 9 Python tests under `test/tool` run in no workflow (CON.1). Some tests always skip in CI, four assert nothing, five only match source text, one sleeps about 30 seconds, and speed limits by wall clock run in normal CI (CON.12). 270 files sit in folders named after waves, not features.
- **CI.** A release tag builds the Android native library twice, 24 to 25 minutes each; the last two nightly runs got no Mac and nothing said so (CON.13).

## Still open

- The learning and healing layer has its own audit: `E-learning-and-healing.md`.
- Nothing was run on a device. Each AUD task starts with a test that shows the loss.

## Closing check, 26 December 2026

Task AUD.44. Every finding was matched with a result that the thread which worked on it wrote down. The check counted result lines; it did not read each fix again.

| Code findings (856) | Count |
|---|---|
| Fixed, or already gone | 838 |
| Not a fault, or kept, with a written reason | 14 |
| Open, with a task and a reason | 4 |

- Open: text selection across lines on the phone keyboard, 2 rows (AUD.28.2); a try on the Windows PC and in Windows Explorer, 2 rows (AUD.45.50).
- Documents, tests, design files and CI (about 150 findings): the records moved out of the repository, the guides were corrected, the tests were grouped by feature and all run. One guide line, the dates of 12 done tasks and one double idea were corrected in this check (AUD.44.1); three rows are kept with a written reason.
- The device check (AUD.45) ran 36 checks on a phone and a Mac and wrote down 77 more findings. Each is fixed and merged or shown to be no fault, except the memory limit for one page (AUD.45.10).
- Not tried on any device: screenshot pull, a real Nextcloud account, the app's own update, a page from the real camera, printing, a screen reader switched on, iPhone, Windows (AUD.45.50).

