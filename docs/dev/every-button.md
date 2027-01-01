# The every-button test

It presses every button, holds every button that can be held and types into every field, from inside the test app on a phone, or without one. Nothing reads the screen from outside, so a press costs a fraction of a second.

```bash
dart run button_walk build
dart run button_walk phone <adb-serial> <out-dir> --give seed=<made-up vault> --put-back <normal test app.apk>
```

`dart run button_walk test <out-dir>` is the same walk without a phone: about half an hour, the same pages and checks. Not there: PDF pages, sound, the camera, file pickers, the keyboard, and Typst when it was not built; their errors (`MissingPlugin`, `PDFium`, `Unimplemented`) are not the app's. Text is wider than on a phone, so check an overflow there. Use it before the phone run and for daily numbers.

| Want | Add |
|---|---|
| a short try | `--minutes 10` |
| the window of a computer (rail, tools that only show there), without a phone | `--desktop` |
| known buttons (a tab, Search) on every page again | `--repeats` |
| what is new since an earlier run | `--against <its out-dir>` |
| only the pages a fix changed | `--pages DevicesPage,VaultsSheet --from <out-dir of a full run>` |
| only what a run left: pages with unpressed buttons, pages never seen or not opened again | `--rest --from <out-dir of a full run>`; the report counts both runs together |

**After screens are changed:** keep `results.jsonl` and `config.json` of a run from before and run the walk with `--against` it. A button is known by its words, so it is found again on another page. The report then lists what is on another page now, what is no longer there (or has other words), what is still there but was not pressed, and what is new. `buttons.tsv` in the out-dir is the whole list: page, button, and what a press did or why there was none.

The vault: `test/personas/seed`, or a small one from `tool/persona_audit/make_vault.py <folder> --scale 0.05`.

**What it finds:** errors, a dead app, a field without focus or keyboard, typed text that does not reach the note's file, pages that cannot be opened again. `report.md` in the out-dir also lists every button that was seen and not pressed, every page of `design/screen_inventory.json` that was never seen, and buttons that a screen reader can't press or name. `numbers.json` has the numbers to compare.

**Pressed twice:** after a button opened something, the walk goes Back and presses the same button again. One that opened something the first time and does nothing the second is a problem in the report. A button after which nothing changed at all is listed under "Changed nothing on screen", and as new with `--against`. The pages of `test/support/every_page/` have made-up callbacks, so a fault behind such a button (starting device sync, for one) needs a test of its own, like `test/p2p/p2p_node_stop_test.dart`.

Before the walk it checks results that a press doesn't show: typing into a note that other pages link to (cursor, keyboard, text in the file), Undo, Search for a note and for a task by its text, and ticking a task in Search and in an earlier day of the Journal. Sync needs two devices and is not checked here.

**What it does not do:** the camera, file pickers, the browser, other apps and permission questions never open: the test intercepts the system calls. Most are answered as cancelled, a Pigeon call may get a made-up success, and the camera permission request is left pending (`packages/button_walk/lib/src/system_answers.dart`). The internet is off. When another app comes to the front all the same, the run stops and names it. Speed, memory and the background need the normal app: see `tool/persona_audit/README.md`.

**Safety:** only `org.anthorum.app.profiletest`, installed over itself. The run has its own folder with its own vault list, settings, database and logins, so the test app's other vaults stay as they are, and risky buttons (remove a vault, move it) are pressed too.

**Order and ways:** tabs first, then the other buttons, long presses, fields, what closes the page, and deleting last. A new page is finished while it is open; one more than 12 presses away waits until the end. To open a page again the walk plays its presses back from the last main tab on the way: the shortest way known, then a fresh start, then up to three other ways. A button of the way that is gone is replaced by the same one further left or right, by the only one that begins the same (a task that says "Overdue" since midnight), or by the one in its place (a menu that shows the last choice). Buttons that only a tab or filter shows are brought back by pressing that again. A page that stays lost is in the report with the step that failed.

**Pages that need a second device, a share, a conflict, GitHub or a PDF:** `test/support/every_page/` opens each with made-up data, and the walk starts there too. `flutter test test/app_shell/every_page_test.dart` checks those ways in without a phone (the PDF pages need one). They prove the page and its buttons, not the way a user gets there. A new page that `report.md` lists as never seen gets its way in there.

**Left out on purpose:** more than three rows of a list that all open the same kind of page, more than three long presses per list, and a button that did the same on two pages before. Both are listed in the report as "Left out as like the others".

**How it works:** the walk is a package of its own, `packages/button_walk`, which FlowGroove uses too; its README says how to add it to an app. `integration_test/every_button_test.dart` is Anthorum's side of it and `button_walk.json` has the settings. The base is Flutter's `integration_test`.

## Every day, with the roles

```bash
dart run button_walk daily <folder> --model claude:sonnet --questions 40
```

Run it when the owner asks and before each release (24 December 2026: not every night). The walk without a phone photographs every page and measures it (size, name, cut text, contrast, a way out, "No matches" before a search, a switch far from its words), also in dark and with large text. Then the roles' other questions go to the model, only for pages that look different from the last time. `daily.md` in the day's folder has the numbers beside those of the day before, and what is new and gone.

Measured on 24 December 2026: 43 minutes for the walk and 3 for the review; 1,056 of 1,157 buttons, 96 of 97 pages, 269 pictures, 162 of them from memory. Two walks of the same code press the same buttons. Checked by hand: 28 of 34 findings of the model and 27 of 33 measured ones were real.

- **A finding is wrong or known:** write its id with a verdict into `test/personas/known.json`. `false` (not so) and `kept` (so by design) are not listed again; `real` is. Take a line out when its fault is fixed.
- **A question is worded differently:** run the trial again (`dart run button_walk trial <out-dir>`), because its trust belongs to the wording.
- **The reviewer:** the owner's personal Claude (`claude:sonnet`) passes 29 of 38 questions of the trial, an agent's own helpers (`agents:sonnet`) 33, Gemma 4 12B on the Mac only 4. The five questions of 1 January 2027 were tried with `agents:sonnet` only (all five passed), so `claude:sonnet` does not ask them before its own `trial`. A question that a reviewer fails is not asked. Changing the reviewer reviews every page once again. Only made-up data: a folder marked `PRIVATE` is refused.
- **Not covered by one picture:** Back, Undo, offline, two devices, speed: see `tool/persona_audit/README.md`.

## The newcomer

```bash
dart run button_walk newcomer <job> <out-dir>             # the owner's personal Claude plays (claude:sonnet)
dart run button_walk newcomer <job> <out-dir> --by-hand   # wait for moves from outside:
dart run button_walk move <out-dir> [tap 3]               # do a move, show the next screen
dart run button_walk newcomer report <folder>             # one table of all runs in it
```

A model plays a person who got the app an hour ago. It gets one goal in everyday words (`test/newcomer/jobs.yaml`; the kinds of people are in `packages/button_walk/roles/newcomer.yaml`) and, step by step, the picture of the phone and the words that are visible on it. It is not told what can be tapped, what a picture button is called for a screen reader, or what lies behind a sheet. It gets no code, no guide, no list of our words and no memory of earlier runs. Run it before a release and when asked, each job three times, one new player per run.

**Jobs** (`jobs` in `test/newcomer/jobs.yaml`): `pdf`, `book`, `trip`, `share`, `delete`, `note`, `task`, `calendar`, `help`, and about what the app does by itself or keeps behind a switch: `question`, `takeback`, `wrongname`, `quiz`, `tree`.

**Kinds of people** (`--as careful`; `types` in `packages/button_walk/roles/newcomer.yaml`, the first is played when none is named). A label changes nothing in how a model plays: models asked to be many people answer like a few, and they cannot play a person who is less able than they are ([persona collapse](https://arxiv.org/abs/2604.24698), [graded ability](https://arxiv.org/abs/2611.10508)). So a kind is rules of behaviour, a patience (`steps`) and limits on what of a screen reaches it (`sees`). The kinds come from tested templates: the GenderMag facets (motivation, how a person takes in information, confidence, risk, learning by trying or by process: `careful`, `tinkerer`, `reader`, `skimmer`), SocioEconomicMag (`second_language`, `wary`), the OECD skill levels and the UK digital inclusion scale (`beginner`), W3C's older users (`elder`), habits from other apps (`switcher`) and the first dead end (`impatient`). Nine more come from accessibility templates: the GOV.UK accessibility personas and W3C's stories of web users (`screen_reader`, `tremor`, `dyslexic`, `distracted`, `literal`, `easy_read`), Microsoft's persona spectrum and one-handed phone use (`one_handed`), studies of teenagers (`teen`) and the rule that an app shows what it did (`needs_proof`). Three of them have their own limit in `sees`: `hears` (the screen is read aloud by name, no picture), `reach` (the top of the screen is too high for the thumb) and `finger` (small things are missed one time in two). `versed` knows the words of such apps and measures what they cost the others. Read a kind's row over all jobs, never one cell: one run is one person.

**What counts:** whether the goal is reached, read from the app's data or its screen, never from what the player says; taps, turns back to a screen it had seen, presses that changed nothing, seconds, and the screen where it gave up. With each move the player says how confusing the screen was (`| clear`, `| slightly`, `| very`); the report lists the very confusing ones. That rating matters where a job is finished: models get through more than people do, but asked for each screen they point at the places where people fail ([study with 88 % of people and 97 to 100 % of models finishing](https://arxiv.org/abs/2512.03568)). Its other opinions are not findings. `outcome.json` has the numbers, `step-*.png` the pictures, `move-*.json` what it did.

**The phone around the app** (`package:button_walk/newcomer_phone.dart`; `test/support/newcomer_phone.dart` connects the file picker and Share) has a chat with a PDF, a file list, "Open with" and Share. Whether Anthorum is offered there is read from the real `AndroidManifest.xml`. When the app asks for a file, the same file list answers; what it hands out goes to a list of people. The data is made up (`test/support/newcomer_data.dart`).

**Trust check:** a player that knows too much proves nothing. After a change of the role's text or the model, play `pdf`, `book`, `trip` and `share` three times each on tag `v0.50.1+237` first (copy `packages/button_walk`, `button_walk.json`, `test/support/newcomer_*.dart`, `test/app_shell/newcomer_test.dart` and `test/newcomer/jobs.yaml` into a work tree of the tag): the first real new user got stuck in all four. When the player sails through, look for a hint in its text or in the made-up data first; never tell it where something is. Result of 2026-12-27 with Sonnet: `book` and `share` stop 3 of 3 times and `pdf` 2 of 3. `trip` is finished 3 of 3 times, but each player called the Library full of chapters very confusing, the screen where the real person stopped. So for `trip` only the rating counts, never "finished".

**Before a run**, or PDFs stay grey and "Send this page as PDF" fails, which is not the app's fault: `bash tool/prefetch_pdfium.sh linux x64`, and `cargo build --release` in `packages/typst_flutter/rust`, linked as `rust/target/release/libtypst_flutter.so` in the app's folder.

**Not covered:** two real phones pairing (the job `share` ends at the door), the start page, sound, the camera. The real person before a release stays (NU.7 on the plan).
