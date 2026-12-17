# Persona fleet, night run on an emulator — 2026-12-15

Device: Android 10 emulator, 1080 x 2340 (360 dp wide), light theme, system font 1.0 and 1.5.
Build: `.profiletest` 0.40.0+217, profile, app code from fea58aa4 (before PR 181, 189 and the
rename in PR 198). Reviewer: Qwen 4 35B, 1-bit (`UD-IQ1_S`), on the local GPU, through
`tool/persona_audit/local_review.py`. Made-up seed vault only.

36 rounds between 21:49 and 07:00, each at both font sizes: 215 of 216 persona walks, 1473 of 1505
reviews completed in full. 26737 raw findings, merged to 17: severity 4: 0, 3: 4, 2: 7, 1: 6. 8 are new.
Severity scale: Nielsen 0-4, set by hand. No crash or restart of the PC; the emulator hung and
was recovered twice.

"Seen" comes from the measured element tree of each captured screen, or from the journey results,
not from the model's text. Data: [`findings-merged.json`](findings-merged.json).

## Journeys

418 of 575 passed (73%).

| Journey | Passed | Note |
|---|---|---|
| mama_01_write_today | 72/72 |  |
| mama_02_find_again | 72/72 |  |
| mama_03_read_article | 0/72 | known, J-003 |
| mama_04_family_relative | 69/72 | the app was not open in time once, the emulator hung twice |
| student_light_01_class_note | 64/72 | 6 times the capture button did nothing, once the app was not open in time, once the emulator hung |
| student_light_02_deadline | 0/72 | known, J-001 |
| student_light_03_last_week | 70/72 | once the app was not open in time, once the day was not found by scrolling |
| student_full_01_export | 71/71 |  |

## Findings

| ID | Known as | Sev | Seen | Finding | Main | Recommendation |
|---|---|---|---|---|---|---|
| N-001 | F-003 | 3 | 70/70 | The Articles filter in Library is covered by the List/Tree switch. At normal size 43 dp of it is left, at 1.5x only 5 dp, so it cannot be read or tapped. | open | Keep the switch out of the filter row, or let the filters scroll clear of it |
| N-002 | J-003 | 3 | 70/70 | Mama has no Articles tab in Library. With only Family tree switched on the tab is missing, and the covered filter is the only sign of her saved article. | changed on main after this build (PR 189: articles are listed under Notes); not tested again | Run the journey again on a build with PR 189; its step still looks for an Articles tab, so change that too |
| N-003 | J-001 | 3 | 70/72 | "Essay on Bauhaus due tomorrow" stays plain text. It never shows up under Tasks, and nothing offers to turn it into a task. The other 2 runs stopped before this step. | open | Offer to make a task when a line has a due date |
| N-004 | new | 3 | 70/70 | Task checkboxes have no name for a screen reader. In Library > Tasks and in Journal the checkbox is a button with an empty label. | open | Name it after the task, with its checked state |
| N-005 | D-002 | 2 | 69/69 | The family tree title is cut to "I…". Five buttons leave it 32 dp, so nothing in the title says whose tree it is. | open | Move actions into the menu, keep the name |
| N-006 | F-007 | 2 | 70/70 | The header on a person's page is cut. "+ add" reads "+ ad"; at 1.5x it is gone and "Part of" is cut too. | open | Move extra actions into More on narrow screens |
| N-007 | new | 2 | 35/35 | Library tabs run off the edge. At 1.5x, 1 dp of Calendar shows for mama and 3 dp of Audio for the student. The row scrolls, but nothing says so. Counted at 1.5x only. | open | Show a cut-off tab or a fade at the edge |
| N-008 | D-004 | 2 | screenshots | A task in Journal is much larger than the text around it at 1.5x. Seen in the screenshots I opened. Its checkbox grows from 40 to 60 dp. | open | Scale the text once (see F-008) |
| N-009 | new | 2 | 72/72 | Button names use words mama does not know. "Timestamped capture", "Backup not set up", "View mode", and "Frame" and "Connect" in the family tree. The screen shows only icons, so the names matter for screen readers and long presses. | open | Plain names, such as "Add a line with the time" |
| N-010 | new | 2 | 69/69 | Parts of the family tree have poor names for a screen reader. Lines are read out with internal ids ("Edge from u:paul-moreau…") and two buttons are just "3" and "2", 20 dp high at normal size. | open | Name people and relations; hide helper lines from the screen reader |
| N-011 | new | 2 | 6/72 | The capture button sometimes does nothing right after the app starts. The page stayed empty with no cursor, so the typed line went nowhere. There was no message. Likely cause from the code, not confirmed: the tap lands while Today is still opening, and the app drops it silently. | open | Check on a real phone; wait for Today to open instead of dropping the tap |
| N-012 | F-015 | 1 | 70/70 | Task rows show flag, clock and repeat icons with no value. The icons take a row of their own under every task. | open | Show an icon only when it has a value |
| N-013 | J-006 | 1 | 72/72 | Search results say "text, 1 hit". The line that was found is not shown. | open | Show the matching line |
| N-014 | F-012, D-005 | 1 | 72/72 | Controls stack in rows. This happens under the search field and above the task list. | open | One toolbar |
| N-015 | new | 1 | 72/72 | The arrow next to H1 is 32 dp wide. The target is 48 dp. | open | Widen it to 48 dp |
| N-016 | new | 1 | 72/72 | Dates are written in two ways. Tasks and Search show "2026-12-20", Journal shows "Mon, December 14". | open | Use the Journal format everywhere |
| N-017 | new | 1 | 71/71 | The More menu mixes "page" and "note". "New page" and "Delete page…" sit around a group called "This note". | open | Pick one word |

N-011: `_captureTimestamp` returns false without a message when `_openToday` is overtaken by another
open (`_openGeneration`). That fits the empty, unfocused page in the six failures, but it was not
reproduced or traced.

"Open" means no change to it was seen on main up to b381cc72; nothing was run on main.

## Left out

| Raw findings | Why |
|---|---|
| 1972 | Android's share sheet, not the app |
| 347 | Screens saved when a journey failed, some of them the Android home screen |
| 235 | "creenshots" read as a typo; the tab is scrolled partly out of view |
| 547 | Missing dark screenshots or FigCraft frames, which the model could not see |
| 11660 | Match no issue above. Sampled, not read in full: mostly opinions or guesses about behaviour a screenshot cannot show |

## For the next run

- More rounds add no coverage: what could be counted on a screen was there every time, and the first
  two rounds already gave 14 of the 17. Many rounds helped only with the intermittent N-011.
  Other screens, dark theme or other personas would add more.
- In 5 journeys the app was not on screen 20 s after launch (home screen only). Save logcat on a
  failed start, so an app crash can be told from an emulator problem.
- Skip the share sheet and `FAIL-*` screens in the review.
- The `mama_03_read_article` flow looks for an Articles tab and will keep failing after PR 189.
- Main now builds `org.anthorum.app.profiletest`, so the emulator needs a fresh install.
