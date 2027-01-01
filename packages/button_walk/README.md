# button_walk

A test set for any Flutter app. Its parts work alone or together:

| Part | Answers | Needs from the app |
|---|---|---|
| The walk | does every button work? | a connector, made-up data |
| The review by roles | what would 11 testers and designers say of each page? | nothing more; better with its own people |
| The newcomer | does a new person get one job done? | a connector, jobs in a person's words |
| Feature maps | is what a person expects there at all? | one YAML file per feature |

`example/` is a small app with all four connected: copy from it. What changed between versions: `CHANGELOG.md`.

The walk presses every button of the app, holds every button that can be held and types into every field, from inside the app. The report says what was pressed, what was not and why, which pages were never seen, and which errors came up after which press.

Anthorum runs it on a phone. FlowGroove runs it in `flutter test`, without a phone, on made-up data: about 700 different buttons and fields in 3 minutes (24 December 2026).

## Add it to an app

1. In `pubspec.yaml`, under `dev_dependencies`:

   ```yaml
   button_walk:
     git:
       url: https://github.com/anthorum/anthorum
       path: packages/button_walk
       ref: <commit>
   ```

2. A connector, `test/app_shell/every_button_test.dart`. Everything the walk needs to know about the app is in one class:

   ```dart
   void main() {
     final folder = walkFolder(); // null in a plain `flutter test`
     testWidgets('every button', (tester) async {
       final system = SystemAnswers(tester.binding.defaultBinaryMessenger);
       final report = await walkIn(folder!, tester, MyApp(tester, system));
       system.release();
       expect(report['errors'], isEmpty);
     }, skip: folder == null, timeout: Timeout.none);
   }

   class MyApp extends WalkApp {
     // start: the app on fresh made-up data. home: back to the first page.
   }
   ```

3. `button_walk.json` beside `pubspec.yaml`:

   ```json
   {
     "test": "test/app_shell/every_button_test.dart",
     "pages": "(Screen|Sheet|Dialog)$"
   }
   ```

4. `dart run button_walk test <out-dir>`

The rest of `WalkApp` is optional: `doors` (places that no button leads to, and the main tabs, so that ways stay short), `typed` (is the text where it belongs), `check` (results that a press doesn't show), `listsContent`, `titleCounts`, `isContent`, `takeOutside`.

## Settings

| Name | Meaning |
|---|---|
| `test` | the connector, for a run without a phone |
| `pages` | which classes in `lib/` are pages: a pattern for their names, or `{"file": "list.json", "keys": ["framed"]}` for a JSON file whose maps have the names as keys |
| `phone` | `package`, `activity`, `build` (the command), `apk`, `untouched` (apps that must stay as they are), `files` (handed over on every run: name and path) |

## Commands

| Command | Does |
|---|---|
| `dart run button_walk test <out-dir>` | the walk without a phone |
| `dart run button_walk build` | builds the test app for a phone |
| `dart run button_walk phone <serial> <out-dir>` | the walk on a phone, installed over the test app |
| `dart run button_walk report <out-dir>` | writes the report again |

`--shots` (on `test` and `phone`) also photographs every new page and measures it, in light, dark and large text. `dart run button_walk` lists the options. `--against <out-dir>` names the errors, problems and buttons that are new since an earlier run, and the buttons that are on another page now or gone.

## The review by roles

`roles <out-dir>` reads the pictures of a walk (`shots/shots.jsonl`) and asks a model closed questions, once per page for all roles. `trial <out-dir>` shows it made-up pages with and without a planted fault (`trial/trial.jsonl`). `daily <folder>` does the walk and the review in a folder per day and compares with the run before.

`--model ollama:gemma4:12b` (the default) or `claude:sonnet`, which uploads the pictures and refuses a folder with a file `PRIVATE` in it or above it. `--questions 12` per request. Both are asked through the package's `tool/model_client.py`, so `python3` has to be there. Claude is the `claude` program of this computer, with the login in `~/.claude-personal` when that folder exists.

`agents:sonnet` is for an agent that runs the command and has helpers of its own: the questions are written into a folder (`REVIEW_DESK`), one `<id>.md` with its picture and its rules file, and the run ends as "waiting". Give each helper about 20 ids, never both pages of a trial pair, and let it write `<id>.json`; the same command then picks the answers up (`daily <folder> --again` for a day). With `--questions 40` a page is one request.

`--model` takes a list, cheapest first: `--model ollama:gemma4:12b,claude:sonnet`. Each question goes to the first model of the list that the trial trusts for it; a question nobody is trusted for is not asked, and counted. Without a `trial.json` everything goes to the first. A model that is at its limit or not running leaves the run not finished; the others' findings are still reported. `roles.md` says pages, requests, seconds and pages from memory per model.

`--questions 4,12` sets questions per request in model order (one number applies to all, default 12); trust uses the trial count, and `trial --pages 40` prints a quick trial without saving it.

The trial of 24 December 2026, 38 questions on 152 pages, is in `trial/trial.json`: `agents:sonnet` at 40 questions per request found 73 of 76 planted faults, accused none of the 76 good twins and is trusted for 33 questions; `claude:sonnet` at 40 per request found 72, accused 2 and is trusted for 29 (one of them, `B1-QUIT`, was taken out on 31 December: a second try accused a good page). Gemma 4 12B (same day, not in the shipped file) found 64, accused 28 and was trusted for 4. The planted faults are clear ones: a real page is harder.

On 1 January 2027 five questions came in and were tried by themselves, 20 new pages and the 76 good ones of before: `Q1-NOMATCH`, `Q2-COUNT`, `Q3-COLOUR`, `D3-VAGUE`, `D3-REPEAT`. `agents:sonnet` found 10 of 10 planted faults and accused no good page. The ideas for them and for `M-UNASKED` and `M-FAR` come from the review lists of [unslop-anything](https://github.com/erkamyaman/unslop-anything) (MIT); no text or code was copied, and its matters of taste were left out.

A question is trusted when every planted fault of it is found, no good twin is accused, and it is named on at most 1 good page of the other pairs ("Elsewhere" in the trial's table). `trial` asks each model of a list only what those before it are not trusted for (`--all`: every question), and keeps the results of other models in `trial.json`.

`trial <out>` writes `trial.json` into `<out>`. `roles` and `daily` look for it in the folder of the run, then in each folder above it up to 3 levels, there also in a subfolder `trial*` (the newest first). `roles.md` names the file used. Without one, the package's own `trial/trial.json` counts. After a change of a question's wording run the trial again.

Roles are YAML files with `run: lens`, in the package's `roles/` and in the app's folders, named in `button_walk.json`:

```json
"roles": {"team": ["test/personas/team"], "personas": "test/personas", "known": "test/personas/known.json", "about": "a notes app"}
```

The package's 11: the first day, one month in, years of use; flows, data, reach (QA); system, interaction, words and picky (design); privacy. A file in `team` adds a role, or replaces one with the same `id`. `personas` is a folder with the app's people, one YAML file each: `id`, `who`, `words_to_avoid`. A shared role that names people the app doesn't have asks for all of the app's.

A check with `measured: M-CUT` is answered by code and not asked. `M-WORD` finds a persona's `words_to_avoid` in buttons, headers and text. `M-UNASKED` is a page that says "No matches" before anything was searched, `M-FAR` a row over 1000 wide with its switch or button at the far end. A check with `still: false` is never asked, because one picture can't answer it. `known.json` holds verdicts, `{"<finding id>": {"verdict": "real" | "false", "why": "...", "date": "..."}}`; false ones are only counted.

The trial's pages are built in `trial/pages.dart`, two pairs for each question that is asked. After a change, photograph them again: `TRIAL_OUT=trial flutter test test/trial_pages_test.dart` (or `--dart-define=TRIAL_OUT=trial`).

## The newcomer

`newcomer <job> <out-dir>` lets a model try one job on the running app, seeing only the picture and the visible words of the screen. An app adds a `NewcomerApp` (start, the phone's back and home, and `reached`, which reads from the app's data whether the goal is reached), a test that calls `newcomerIn`, a YAML file with `jobs` (`id` and `goal`), and in `button_walk.json`:

```json
"newcomer": {"test": "test/app_shell/newcomer_test.dart", "jobs": "test/newcomer/jobs.yaml", "app": "My App"}
```

`{app}` in a goal becomes the app's name. Never name a button or one of the app's own words in a goal: with a hint the player finds everything.

`package:button_walk/newcomer_phone.dart` is a made-up phone around the app: a chat with a file in it, a file list, "Open with" and Share, which offer the app as its `AndroidManifest.xml` says. The app's file picker and share plugin are connected on the app's side (Anthorum: `test/support/newcomer_phone.dart`), so that the package needs no version of them.

The 21 kinds of people are in the package's `roles/newcomer.yaml`. The file with the jobs may have `types` too: one with a known `id` replaces it, others are added. Replace `versed` in an app that is not for notes: it stands for someone who knows such apps' words. A kind has: `id`, `how` (added to `player`), `steps` (their patience) and `sees`, what of a screen's words reaches them: `{words: 2}` the first two words of each thing, `{long: 8}` no word longer than eight letters, `{pale: false}` nothing grey, `{reach: 22}` nothing in the top 22 % of the screen, `{finger: 44}` things smaller than 44 points are marked as hit one time in two, `{hears: true}` no picture, each thing by the name a screen reader says. `--as <id>` picks one; the report has it in the column "As". The picture stays whole, so `sees` is a strong hint, not a wall.

`--by-hand` waits for `move <out-dir> tap 3` instead of asking a model, for an agent whose helpers play. `newcomer report <folder>` writes one table of all runs. Looked at for the method: AppAgent (MIT) and Mobile-Agent (MIT) number the things on a screen for a model and act on them, but aim to finish the task with learned notes about the app; here the point is where a person without notes stops, so only visible words are given and nothing is kept between runs.

## Feature maps

One YAML file per feature lists what a person expects to do with it (add, view, edit, remove, undo, empty, error), written before looking at the code, and on which screens the text for it must show. `testFeatureMaps` of `package:button_walk/feature_maps.dart` checks that in a plain `flutter test`: a missing button fails also when the code is consistent without it. `known_gaps` is a ratchet: what is missing today is listed there, and has to be taken out when it is there. The app says which screens exist and which texts each shows: from its rendered designs (Anthorum) or from the running screens (`example/test/feature_maps_test.dart`).

## What a run leaves

- `report.md`: read this one. It also names buttons that worked only once (pressed again after Back) and those after which nothing changed on the screen.
- `buttons.tsv`: every button and field with its page and what a press did, or why it was not pressed.
- `numbers.json`: buttons, pressed, pages, errors, seconds, for comparing days.
- `shots/`, with `--shots`: `shots.jsonl`, one line per page with its elements and measured faults, and the pictures.
- `results.jsonl`: one line per event. A press that ends the app is the last line; the run then starts again and goes on after it.

**"Finished" is not "everything".** It means that nothing the walk could reach is left. "Pages never seen" is the check from outside: they need other data, a door, or a fix in the walk.

## What it does not find

Wrong results that raise no error, unless the connector checks for them. Without a phone: the keyboard, the camera, real sound, speed.

## Other tools

Looked at in December 2026, from what their pages say: `widget_monkey` (MIT) presses at random and stops at the first crash; `dangi_doctor` (MIT) reads the screen from outside; `fanny` (MIT), `automated_integration_test` (MIT) and Maestro (Apache-2.0) play written or recorded steps. None lists what was not pressed.
