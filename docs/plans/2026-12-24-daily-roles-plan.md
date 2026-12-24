# Role tests every day

Goal (owner, 23 Dec 2026): the role tests run almost daily, as part of the one test package (`packages/button_walk`), so that another app can take them over, with results in numbers. Roadmap: FAST.36.

## Why it took more than a day

Each role drove the phone again and sent every screen to a model again, for each persona, font size and round. And most of what came back was wrong: of the claims checked on 21 December, all were false.

## The new way

1. **One walk, one picture per page.** The every-button walk opens nearly every page anyway. It photographs each new page and writes its elements down.
2. **Measure what can be measured.** Size, name, cut text, overflow, contrast, a sheet without a way out, words a persona should not meet: code decides these, on every page, in light and dark and with large text. No model.
3. **Ask the model only what is left**, once per page for all roles, as closed questions. A finding must name an element of the page; one that names nothing on the page is dropped.
4. **Only changed pages.** The answer for a page is kept until its look, the questions or the model change.
5. **The reviewer is tested too.** The trial shows it made-up pages, each with and without a planted fault. A question that misses the fault or accuses the good page is not trusted: its answers are counted, not listed.
6. **Verdicts stay.** A finding marked real or false keeps that mark, so a day's report lists only what is new.

## Compared with others (24 December 2026, from their pages and papers)

| What | Taken | Left out |
|---|---|---|
| `synthux` (MIT): persona and heuristic review in Chrome, also with Ollama | personas as data, local model | scores of 0 to 100 without a check whether they are right; Chrome only |
| `golden_lens` (MIT): names the widget behind a changed picture | compare with the last run, small differences don't count | needs stored pictures for each page |
| Flutter's own accessibility guidelines | sizes, names and contrast by code | they stop at the first page and give no numbers |
| UICrit (arXiv 2407.08850): 13% of a model's free comments were valid; examples and places on the picture help | closed questions, element numbers | fine-tuning |
| Synthetic heuristic evaluation (arXiv 2507.02306): a model finds more than one expert but adds many false alarms, a lot of them from misread controls, and repeats itself across pages | give it the element list; one finding for the same fault on many pages | free-form reviews |

None of them measures its reviewer against planted faults, and none skips unchanged pages. Those are the gaps this closes.

## Files between the parts

`<out>/shots/shots.jsonl`, one line per page, picture beside it:

```json
{"id": "s012", "page": "TaskSheet", "kind": "HomeScreen>TaskSheet||over:New task", "picture": "s012.png",
 "width": 360, "height": 780, "platform": "phone", "overlay": true,
 "elements": [{"n": 1, "label": "Save", "role": "button", "x": 300, "y": 40, "w": 48, "h": 48, "selected": false, "enabled": true}],
 "measured": [{"check": "M-CUT", "element": 4, "label": "Move to app st", "what": "text is cut", "variant": "large"}]}
```

`role`: button, field, text, header, image. `variant`: base, dark, large (text 1.5). Sizes in dp. `measured` checks: M-SIZE (under 48 dp on a phone, 24 on a desktop), M-NAME (no name), M-CUT, M-OVERFLOW, M-CONTRAST, M-CLOSE (sheet or dialog with no Close, Cancel, Done or Back), M-MENU (menu with more than 10 entries or cut by the window), M-WIDE (sheet over 640 dp, dialog over 560, menu over 280).

Role files are YAML, `id, title, who, run, runs_on, personas, checks: [{id, check, only?, measured?}]`. `measured: M-CUT` on a check means that code answers it and the model is not asked. Shared roles are in `packages/button_walk/roles/`, an app's own roles and personas in its own folders, named in `button_walk.json`:

```json
"roles": {"team": ["test/personas/team"], "personas": "test/personas", "known": "test/personas/known.json", "about": "Anthorum, a journal and notes app"}
```

## Commands

- `dart run button_walk test <out> --shots`: the walk, with pictures and measurements
- `dart run button_walk roles <out> [--model ollama:gemma4:12b | claude:sonnet] [--against <out>]`: the review of the pictures
- `dart run button_walk trial <out>`: the reviewer against planted faults
- `dart run button_walk daily <folder>`: walk, measure, review what changed, one report, compared with the day before

## Parts, each for one worker

### Part A: pictures and measurements (`packages/button_walk/lib/src/shots.dart`, `walk.dart`, `walk_box.dart`, `bin/button_walk.dart`)

- `class Shots(WidgetTester tester, Directory folder, {pageClasses, void Function(String) log})` with `Future<void> take({required String page, required String kind, required bool overlay})`: writes one line of `shots.jsonl` and `<id>.png` as described above. `walkIn` makes one when config.json has `"shots": true` and gives it to `ButtonWalk` as an optional callback, which is called once for each new page (`_pageOf`), after `settle()`. Ids go on after the last one in the file, because a run can start again.
- The picture: the layer image of the render view at 1 pixel per dp times 2, encoded in `tester.runAsync` (without a phone the bytes come only there). The element list comes from the semantics tree, as `_look()` reads it; share that code instead of copying it.
- `measured`: base first; then dark (`platformDispatcher.platformBrightnessTestValue`) and large text (`textScaleFactorTestValue` 1.5), each settled, measured, and put back, also after an error. Only new faults of a variant are written. When the page is no longer the same after a variant, say so in the log and go on; the walk must not lose its place. Only the base picture is always written; a picture of a variant only when it has a new fault (`"pictures": {"large": "s012-large.png"}`).
- Take Flutter's own guidelines where they fit (`MinimumTapTargetGuideline`, `LabeledTapTargetGuideline`, `MinimumTextContrastGuideline`), else the render tree (`RenderParagraph.didExceedMaxLines`, a paragraph wider than its clip). Elements cut off by the edge of a scrolled list are not faults. The keyboard, the scrim and the test banner are not elements.
- Without a phone, load real fonts once before the first picture: `FontLoader` over the fonts in the Flutter SDK, as `test/support/design_shots.dart` does, plus the app's own fonts from its FontManifest. Text must be readable in the pictures, not boxes.
- An error while photographing is logged as `{"event": "shot-error"}` and never ends the walk. `--shots` on `test` and `phone`; on a phone the files are fetched with the results.
- Tests in `packages/button_walk/test/shots_test.dart`: a small made-up app with one page per fault and one good page; each `M-` check finds its fault and is quiet on the good page; the walk ends the same with and without shots.

### Part B: the review (`packages/button_walk/lib/src/roles.dart`, `review.dart`, `reviewer.dart`, plain Dart without Flutter, and `bin/button_walk.dart`)

- `roles.dart` reads the role and persona files (`package:yaml`), with the shared `packages/button_walk/roles/` found through the package config (`Isolate.resolvePackageUri`). Only roles with `run: lens`; `only:` against the shot's platform.
- `reviewer.dart`: `Future<String> ask(String system, String user, File? picture)` for Ollama (`http://localhost:11434/v1/chat/completions`, `reasoning_effort: none`, temperature 0; see `tool/persona_audit/local_review.py`) and for the owner's personal Claude (`claude -p` with stream-json, no tools, `CLAUDE_CONFIG_DIR=~/.claude-personal`, the login variables cleared; same file). A folder with a file `PRIVATE` in it or above it is refused for Claude. At its limit: stop, keep what is done, say how to go on.
- `review.dart`: for each shot, the questions of all roles without those that code answers, at most 12 per request (`--questions`). The model gets the picture, the numbered element list, what was measured, and closed questions; it answers with a JSON list of only the broken ones: `{"check": "D3-PLAIN", "element": 4, "evidence": "...", "severity": 1-4, "fix": "..."}`. Dropped and counted, by reason: unknown check, element that is not on the page, evidence that contradicts a measurement (says "no name" of an element that has one), unreadable answer (asked once more, then the page counts as not reviewed).
- Kept answers: `<folder of the runs>/answers.jsonl`, by a key of the page's look (labels with digits, months and weekdays replaced by `#`, places rounded to 8 dp, and a coarse 24x48 colour grid compared with a tolerance), the questions' text, the model and the prompt's version. An unchanged page is not asked again.
- One finding per `check | page class | label of the element without digits`, with all pages where it was seen. `known.json` holds verdicts: `{"<that id>": {"verdict": "real" | "false", "why": "...", "date": "..."}}`. False ones are never listed again, only counted.
- `roles.md` (short: numbers first, then new findings by severity, at most 5 per role, then what is gone since `--against`) and `roles.json`: pages, reviewed, from memory, not reviewed, seconds, findings per role and check, dropped by reason, share of real among the judged ones. Measured faults come first and are marked "measured"; model findings are marked "model" with the trust of their question from `trial.json`, if there is one. Questions that are not trusted are only counted.
- `trial`: reads `packages/button_walk/trial/trial.jsonl` (the shots format plus `"fault": "D3-PLAIN"` or null and `"pair"`), asks the same way, and writes `trial.json` and a table: per check found/planted and false alarms on the good twin. Trusted: every planted fault found and no false alarm on a good twin.
- `daily <folder>`: a new folder per day (`<folder>/2026-12-24`, `-2` for a second run), `test --shots`, then `roles --against` the latest earlier finished one, then one `daily.md` that puts both reports' numbers on top in one table with the day before. Exit code 0 when the run finished, also with findings; 1 when a part did not finish.
- Tests in `packages/button_walk/test/review_test.dart` with a pretend reviewer: dropped answers, kept answers, verdicts, new and gone, the split into requests, the numbers.

### Part C: fewer and better questions, and a real trial

- **`review.dart`**: a question that `trial.json` calls not trusted is not asked any more (it is counted in the numbers as "not asked"), only asked in the trial. A role check can also have `still: false`: one picture can't answer it, so it is never asked; `roles.md` has one line with the number of these. In the prompt a fault measured only in dark or large text is named by its label and variant, without an element number, because the number belongs to another picture. `trial` asks of each page only the request that holds the question of its pair.
- **`M-WORD`**, in `review.dart` by code: a word of a persona's `words_to_avoid` in the label of a button, header or text (whole word, any case). One finding per word, with all its pages; severity 1; role: the first with `measured: M-WORD`.
- **Role files.** `measured:` on Q3-NAME (M-NAME), Q3-SCALE (M-OVERFLOW), D3-SHORT (M-CUT), Q3-DARK (M-CONTRAST), D4-ALL (M-MENU), D4-M3 (M-WIDE), Q1-CLOSE (M-CLOSE), B1-WORDS (M-WORD); a new check `Q3-TOUCH`, "every control is big enough for a finger (48 dp) or a mouse (24 dp)" (M-SIZE). `still: false` on B1-FIND, B2-HABIT, B2-CHURN, B2-SYNC, B3-KEYS, B3-FOCUS, D1-SPACE, D1-COLOR, D1-COMP, D1-FRAME, D2-TAPS, D2-FEEDBACK, D3-ONE, D4-NEAR, Q1-BACK, Q1-UNDO, Q1-FAIL, Q2-OFFLINE, Q3-TIP. `local_review.py` and the other tools ignore the new keys.
- **Shared roles** move to `packages/button_walk/roles/`: every lens role whose text names nothing of Anthorum (design_interaction, design_picky, design_system, design_words, privacy, qa_data, qa_flows, qa_reach). The Python tools of `tool/persona_audit` and `test/personas/team_files_test.dart` read both folders, the Python ones through one small helper. Their tests and the README table stay right.
- **Trial pages**: `packages/button_walk/trial/pages.dart` builds each page as a small Flutter page (Material, ordinary app content, made-up names, nothing of Anthorum), and `packages/button_walk/test/trial_pages_test.dart` photographs them with `Shots` into `trial/` when `TRIAL_OUT` is set. For every question that is still asked: two pairs, each the same page twice, once with the fault and once without, and otherwise equal. The fault is one a careful person would call clear. The present five text pairs are replaced. The pictures are committed (small: 1 pixel per dp is enough for them).
- Tests for all of it in `review_test.dart`.

### Part E: stricter trust, more than one model, clearer questions

- Trust belongs to the model and its questions per request; `trial --pages 40` is a quick, unsaved look.

The first trial trusted questions that then named many good pages of other questions (Q1-EMPTY 14 of 76). Others failed it and accused many (D4-SIZE 25, D2-THUMB 19, B1-START 18).

- **Trust**: every planted fault found, no good twin accused, and named on at most 1 of the good pages of other pairs where it was asked. The trial table and `trial.json` show that count ("elsewhere") and the number of pages. So `trial` asks every open question on all good pages where it applies; a page counts once.
- **A list of models**, cheapest first (`--model ollama:gemma4:12b,claude:sonnet`): each question goes to the first one trusted for it, one that nobody is trusted for is not asked. `trial` asks a model only what those before it are not trusted for, `--all` everything; `trial.json` keeps the results per model. Without a `trial.json` everything goes to the first. A model at its limit or not running: the others are reported, the run is not finished. `roles.md` has numbers per model; a finding names its model.
- **Finding `trial.json`**: in the run's folder, then up to 3 folders above it, there also in `trial*`, the newest first. `roles.md` names the file.
- **Wording**: 30 questions that accused good pages or found nothing got a condition ("only when ...") and a line on what counts as broken. Worded from the first pair of each; the second pair is the check. The trial has not been run with them yet, and the trial pages are unchanged.
