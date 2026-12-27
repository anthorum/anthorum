# Persona audit framework

A fleet of persona test agents plus a designer auditor, kept as data so the
same framework can serve Anthorum and FlowGroove. The owner chose (2026-12-15):
build it here, app-agnostic, and move it to its own repo when FlowGroove
adopts it (PT.7).

What is generic (moves to the shared repo): this README, `lenses/` except
`design-system.md`, `dispatch.sh`, `tool/app_audit/merge.py`, the persona
schema below. What stays per app: persona files, seed data, layer-1 harness,
Maestro flows, `lenses/design-system.md`.

The daily way since 24 December 2026: the button walk photographs every page once and all lens roles review those pictures, see `docs/dev/every-button.md`. The scripts here remain for what needs a real device or two of them.

## Persona file (`test/personas/<id>.yaml`)

| Field | Meaning |
|---|---|
| `id` | snake_case, same as the file name |
| `who` | two or three sentences: age, device habits, what they know |
| `purpose` | first-run purpose: `journal`, `family`, `research`, `lab`, `everything` |
| `extensions` | first-party extension ids this persona has on (`optionalBuiltInExtensions`: olt, scan, news, family, research, flashcards, web, books, highlights, ai, dev); the walk switches them on |
| `device` | `platform`, `width_dp`, `height_dp`, `text_scale`, `theme` |
| `surface_budget` | most entries they should see: `nav_destinations`, `library_tabs`, `more_entries` |
| `journeys` | `id`, `goal`, `steps`, `pass` (pass criteria in plain words, measurable where possible) |
| `mistakes` | clumsy-user actions to try (FlowGroove's "Mistakes to try") |
| `words_to_avoid` | words this persona should never meet |
| `lens` | the question the persona reviewer asks of every screen |
| `known_findings` | ratchet of layer-1 findings already known; a new one fails CI, a fixed one must be removed |

Loader and format checks: `test/personas/persona.dart`, `persona_files_test.dart`.

## Layers

| Layer | Where | Command |
|---|---|---|
| 1. Screens per persona | CI, every PR | `flutter test test/personas/` (`PERSONA_REPORT=<dir>` writes `findings-<id>.json`, `PERSONA_DEBUG=1` prints the widget that overflows) |
| 2. Device journeys | P30 `.profiletest` via the Mac, on the made-up seed vault `test/personas/seed/` | `.maestro/personas/run.sh <serial> audit/<run> <persona-id>` runs `.maestro/personas/<id>/0*.yaml` cold, one journey per file; screenshots and logs stay in the gitignored `audit/<run>/`. Where the Maestro driver hangs (P30): `uv run --with pyyaml .maestro/personas/adb_run.py` with the same arguments plays the same files over adb and counts taps |
| 3. Lens reviewers | Mac, Codex | `tool/persona_audit/dispatch.sh <run> <lens>` for each designer lens, `dispatch.sh <run> persona <id>` for each persona, then `tool/app_audit/merge.py <run> list|build` |

Frames first (owner, 2026-12-21): `frames_round.py <out>` renders every framed screen through the frame tests (`REVIEW_DUMP_DIR`, no phone), runs Flutter's tap-target and label guidelines on each and has the local model review the rendered screens with every lens role; the phone keeps only the device-only roles (explorer, monkey, cold start, sync tester, journeys) as a pre-release smoke test.

Pictures of every menu, sheet and dialog (owner, 2026-12-23): `design_shots.py <out> --sheets` runs the widget tests with `DESIGN_SHOTS` (`test/support/design_shots.dart`), photographs and measures what each test opens at 390x844 and 1440x900, and lists in `flags.md` what breaks Material 3 sizes: bottom sheets over 640 dp, dialogs over 560, menus over 280, big tiles that are nearly empty, choices hidden below the edge. It found the "Add to note" menu that filled a Mac window, which the frame tests had shown only at phone size. A test that builds its own `MaterialApp` without a theme shows Flutter's default colours: judge size and layout there, not colour. A reviewer that sees images reads the contact sheets as `design_picky`; its findings are leads to check in the code.

`local_review.py` adds the FigCraft frame whose texts best match each screen (word overlap >= `ANTHORUM_SPEC_MATCH`, 0.3) to the prompt, so designed behaviour is not reported as a bug; `ANTHORUM_REVIEW_SPEC=0` turns it off.

`explorer.py` is the run itself; its parts are files beside it: `explorer_run.py` (options and coverage), `explorer_pages.py`, `explorer_device.py`, `explorer_ways.py` and `explorer_report.py`. `model_client.py` asks the model for `local_review.py` and for the button walk.

Local model instead of Codex: `local_review.py <run> <lens> [persona]` sends the same
lenses to an OpenAI-compatible server (Unsloth Studio on the Windows PC by default, Qwen 4
35B-A3B, which reads screenshots), one screen per request with its element list in dp.
`ANTHORUM_LLM_URL=claude` sends the screens to the owner's personal Claude on the Mac instead, one per
request with no tools; made-up vault only (a run marked `PRIVATE` is refused), and at its limit the
same command goes on later where it stopped.
`night.py <serial> <out> --until 07:00` loops journeys x font sizes x personas on a phone or
emulator and reviews each round locally; `night.md` sums it up. Nothing leaves the machines,
so no Codex quota and no upload of screenshots.
Both resume after a crash or reboot: `local_review.py` keeps a per-screen checkpoint
(`.partial-<lens>.jsonl`), `night.py` marks finished steps in `<run>/.done/` and keeps the end
time and original font scale in `state.json`, so running the same command again carries on.
On Windows, `night_task.ps1 -Install` registers a scheduled task (at log-on and daily 21:30) that
pauses jobs that would swap the Studio model (GPU Qwen 4 by default), starts the emulator if needed, reruns `night.py` until the night is
done and then restores the paused jobs; its settings live in an uncommitted `night-config.ps1` beside the repo. Output goes to a
folder per night outside the vault; findings reach the vault only after review.

Layer-1 notes: phones walk the bottom bar, desktop personas the side rail; touch platforms use 48 dp / 44 pt targets, desktop the WCAG 2.2 AA 24 px. The test font draws every glyph as a full em square, so an
overflow found there is a lead to confirm on a phone. The designer auditor is
not a persona: it is the six designer lenses run over every persona's screens.

Reports go to the project's private records, not into this repository, with
findings ids, no screenshots and no vault text. Layer-3 output is a list of
hypotheses (NN/g: synthetic users are no substitute for people); the top three
per persona go to a real person when possible.

## Adding a persona

1. Copy a persona file, fill every field, keep names made up.
2. `flutter test test/personas/`; put real findings you are not fixing now in `known_findings`.
3. Add its Maestro flows (layer 2) and run its lens (layer 3) on the next device run.

## Roles: one list for phone and desktop

Owner, 2026-12-17: the same roles and rules on the phone and the desktop; only checks that depend on the screen size differ. A check marked `only: desktop` or `only: phone` in the role file is left out on the other platform (`ANTHORUM_REVIEW_PLATFORM` in `local_review.py`). `night.py` runs the roles whose `runs_on` has `phone`, `desktop_round.py` those with `desktop`. `team_files_test.dart` fails when this table and the role files disagree.

| Role | Runs on | Run | What it checks |
|---|---|---|---|
| `beta_first_day` | phone, desktop | lens | Beta 1: first day |
| `beta_month` | phone, desktop | lens | Beta 2: one month in |
| `beta_power` | phone, desktop | lens | Beta 3: power user (desktop only: B3-FOCUS) |
| `chaos_monkey` | phone, desktop | monkey | Chaos monkey: crashes |
| `design_interaction` | phone, desktop | lens | Designer 2: interaction (desktop only: D2-WIDE, D2-DENSE; phone only: D2-THUMB) |
| `design_picky` | phone, desktop | lens | Designer 4: picky: silly choices, Material 3 first |
| `design_system` | phone, desktop | lens | Designer 1: system |
| `design_words` | phone, desktop | lens | Designer 3: words (desktop only: D3-GESTURE) |
| `feature_tester` | phone, desktop | features | Feature tester: expected flows for every feature |
| `explorer` | phone, desktop | explore | Explorer: every button: everything pressable |
| `newcomer` | phone | newcomer | Newcomer: one goal, only the screen, on the running app |
| `performance` | phone, desktop | coldstart | Performance engineer: speed |
| `privacy` | phone, desktop | lens | Privacy reviewer: what leaves the device |
| `product_owner` | phone, desktop | triage | Product owner: priorities |
| `qa_data` | phone, desktop | lens | QA 2: data: sync and safety |
| `qa_flows` | phone, desktop | lens | QA 1: flows: core features |
| `qa_reach` | phone, desktop | lens | QA 3: reach: accessibility and languages (desktop only: Q3-TIP) |
| `supervisor` | phone, desktop | lens | Supervisor reviewer: thesis documents, review round-trip |
| `sync_tester` | desktop | sync | Two-device sync tester: pairing and peer-to-peer sync |

## Team roles

Beside the personas (who uses the app), the role files hold the test team (who checks it): the
roles that fit any app in `packages/button_walk/roles/<id>.yaml`, Anthorum's own in
`test/personas/team/<id>.yaml` (`role_files.py` reads both). The team was chosen by the owner on 2026-12-16: 3 beta testers by experience (first day, one
month, power user), 3 QA by zone (flows, data, reach), 3 designers by layer (system,
interaction, words), and a performance engineer, privacy reviewer, product owner and chaos
monkey; plus the explorer the owner added the same day. Each has `who`, `checks` (IDs the reviewer cites) and `run`:

| run | What happens in `night.py --team` |
|---|---|
| lens | `local_review.py <run> team/<id> <persona>` reviews the screens of each persona in its `personas` list; the role's who and checks are the lens |
| coldstart | three cold starts per round (`am start -W`), `r<n>-perf.json`; P-COLD over 2.5 s, P-DRIFT 20% slower than the best earlier round |
| monkey | Android monkey on the `.profiletest` app only, seed 1000+round, 1500 events, `r<n>-monkey.json` with crash and ANR lines; needs `--vault`, which resets the junk it types |
| explore | `explorer.py <serial> <night>/explore` once per round, every extension on, fresh seed vault (with `notes/all-content.typ`, every kind of block): presses every button, menu entry and list item, long-presses, types, selects and formats in every text field; coverage is kept between rounds in `coverage.json` until 100%; `explore.md` lists crashes, taps that left the app and presses that changed nothing (owner, 2026-12-16). Then the local model reviews every state it reached with `--explore-lenses` (default `accessibility,design-system`), into `explore/findings-<lens>.json`, which triage ranks with the rest. The app stays open: the explorer finds its way with known presses, Back and tabs, and reopens the app only when lost. A full round has no time limit (`--explore-minutes full`, owner 2026-12-21): it ends when nothing reachable is left (`--repeats` also presses known buttons, such as the tabs, on every page; `--unpressed` goes only to buttons not pressed on any page yet, as the last pass of every full round does on fresh test data), and `explore.md` gives different buttons pressed of all found (what was skipped or had vanished counts as not pressed) and lists everything not pressed with the reason. The run is a row of small steps (one page, up to 30 presses) with an expected time each; a step that takes twice as long, or 2 minutes with nothing new, is noted as stuck and the explorer goes on from the start screen. `explore/progress.log` has a line per step with what is left and an ETA. A stall alarm stops the run after 10 minutes with nothing new. A page counts once whatever is typed on it, a button with the same result on two screens is not pressed on the others, and every press is kept in `explore/steps.jsonl` with the way to each screen in `explore/routes.json`. List rows of one shape whose first `--same-kind` (2, in a full round 12) presses opened the same kind of screen are counted as alike and skipped (a settings list, where rows open different pages, is still pressed row by row). The model reviews the states after all phone work is done, so the phone never waits for it (it locks when it idles without power). A reopened app starts on the seed vault again (desktop `--vault`, phone `--phone-vault` from night.py). `ANTHORUM_SEED_VAULT=<folder>` gives the explorer a richer local test vault, such as a sample of a real one, kept outside every repository; the run is then marked `PRIVATE` and `dispatch.sh` refuses it. `make_vault.py <folder>` makes a big invented one (about 4,000 files) that isn't private; for a very big one, unpack it on the phone and give its folder there as `--phone-seed` (resets then put back only what changed, `phone_vault.py`). With real notes add `--group-content`: labels in the app's own source are app controls and are pressed first, one by one; note content (titles, links, task rows) is pressed a few times per kind and kind of page, and `explore.md` lists what was grouped. After the round `flows.py` checks every `expect` label of `test/features/*.yaml` against the states reached (`explore/flows.md`, `findings-team-flows.json`) |
| features | in CI, not in the night run: `flutter test test/features/` checks each feature map (`test/features/<id>.yaml`, written from what a person expects before looking at the code: add, see, edit, remove, undo, empty, error) against the FigCraft frames, which the frame tests keep equal to the real UI. A missing action fails even when the code is consistent without it. `known_gaps` is a ratchet: `missing` (the app lacks it) or `unframed` (the app has it, no frame shows it). `index.yaml` lists every feature; a map per feature is next |
| newcomer | not in the night run: `dart run button_walk newcomer <job> <out-dir>`, before a release and when asked. A model plays a person with one goal and moves the running app, as one of twelve kinds of people (`--as`); the app counts (`docs/dev/every-button.md`, The newcomer) |
| sync | desktop only for now (`runs_on: [desktop]`; a phone + PC pair is next): `sync_pair.py <exe> <out>` pairs two desktop test copies on one PC through Settings > Devices and times a new note, an edit and a delete between their vaults; `sync/sync.md`, `r1-sync.json` |
| triage | `triage.py <night>` at the end: one fix list (`triage.md`) grouped by screen and criterion, ranked by severity x roles x rounds, core screens first; one-round findings counted as noise |

`team_files_test.dart` keeps the files complete. `night_task.ps1` passes `--team` when
`$Team = $true` in `night-config.ps1`.

Speed of the lens part: night.py sends all of a persona's team roles in one request per screen (`local_review.py <run> team/a+team/b <persona>`), and the findings are split back per role by check ID. `ANTHORUM_LLM_PARALLEL` (default 2) screens go to Studio at once.

Faster screen reads: `explorer.py --fast-dump` (or `night.py ... --fast-dump`, run with `uv run --with uiautomator2`) reads screens through the uiautomator2 helper it keeps on the phone, about 0.2 s instead of 1.4 s for `uiautomator dump` on the P30, and 0.04 s instead of 2.2 s on the Nothing Phone 3. The helper is one file in `/data/local/tmp` (no app is installed) and is stopped at the end, so Maestro and `uiautomator dump` work again.

## Desktop round (Windows)

`desktop_round.py <Anthorum.exe> <out> [--explore-minutes 30]` (run with `uv run --no-project --with pywinauto --with pillow --with pyyaml`) runs the fleet on the Windows desktop app: the explorer on a test copy (`explorer.py desktop <out>/explore --exe --home --vault`, every extension on, fresh seed vault), the two-device sync tester, the chaos monkey and three cold starts (`desktop_monkey.py`), then Qwen 4 reviews every explorer state with the accessibility and design-system lenses and as every lens role whose `runs_on` has `desktop` (four roles per request, desktop checks only, told the real window size), and triage (with a top 3 per role). `--redo-review` reviews the same screens again.

The test copy runs beside the real app and never touches it: `ANTHORUM_INSTANCE=<name>` gives it its own single-instance lock and window title (`windows/runner/main.cpp`), keychain entries under `instance-<name>/` (`packages/anthorum_ui/lib/secure_storage.dart`, so it never reads or overwrites the real app's logins or P2P device key), its own open inbox and no login start; `ANTHORUM_HOME` and `ANTHORUM_VAULT_DIR` give it its own app folder and vault, and it is started without the launcher, so it never self-updates. `tool/app_audit/desktop.py` reads the window through UI Automation (one cached call per screen), clicks only while the copy's window is in front, and treats long-press as right-click, Back as Escape and a crash as its process ending. The mouse and keyboard are busy while it runs.
