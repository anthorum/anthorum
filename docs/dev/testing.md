# Tests: rules that were paid for

Collected from the finished work waves. Read it before you write a widget test or a test that touches files.

## Where a test goes

- In the folder of its feature: `test/editor/`, `test/sync/`, `packages/anthorum_core/test/heal/`. Never a folder or a file name that says when it was made (a wave, a task id).
- What several tests use (fakes, sample data, helpers) goes in `test/support/`, for the core package in `packages/anthorum_core/test/support/`.
- Before you write a stand-in, look there: `memory_vault.dart` (a whole vault in memory, can refuse writes or hold a list), `mem_storage.dart` (a few files by name), `scan_inspector.dart` (page headers without the Typst engine), `load_only_source.dart` (a table that keeps nothing), `notifications.dart`, `insert_block.dart`, `incoming_screen.dart`, `task_board.dart`, `material_fonts.dart`, `design/support/frame_spec.dart` (the design file of a frame).
- A time limit is written `timeLimit(const Duration(...))` (`packages/anthorum_core/test/support/timing.dart`): the nightly run holds it, any other run allows ten times that. Don't test a time where you can count the work.
- A test never sleeps for a real delay of the app: make the delay a value the test can lower, or move the clock it reads.
- A test that reads a file of `lib/` as text only for a rule about all files (tokens, dialogs, words). What a button does is tested by pressing it.

- A test of the command line starts the compiled one: `Process.run(Platform.resolvedExecutable, [cliFile, ...])` with `cliFile` from `packages/anthorum_core/test/support/cli.dart`, never `dart run`, which compiles everything again for each call (7 seconds instead of 0.2).
- A repair comes with a test that fails without it. `python3 tool/pr_notes.py --base origin/main` asks for a test, or for a line `No test: <reason>`, when app code changed.
- A widget that keeps something it read from the vault index gets a test in which the *same* `VaultIndex` object changes (add a note, then `index.viewsChanged()`): that is what a rescan does. With a new object the test passes while the app shows old text.

## Which tests run when

- A pull request, and main after a merge: the app and core tests that the change touches. `tool/ci_scope.py` picks them: a test that imports a changed file, however far away, or names it or its folder in a string. On main the change is everything since the last green run, so a broken test runs again until it is repaired. Analysis, the Rust crates, the Python tools and the small packages always run in full.
- Every night (`nightly.yml`) and before a release (`release.yml`): all of them. A failed night opens an issue, and `tool/brief.py` names it at the start of each session: as "NOBODY HAS IT" until a session wrote on the issue that it takes it. That session repairs it before other work.
- Before a push: `tool/explore.sh --tests` prints the same choice. Run every test by hand with Actions > CI > Run workflow.

A file that anything can depend on (`pubspec.yaml`, `typst/`, the engine, CI itself, a folder the script does not know) picks every test. The script can't see a test that builds a path from pieces (`'design/' + name` is seen, `join('design', name)` is not), so write a path as one string.

## Tests that CI skips

Run them by hand, with made-up data or a copy, never on a live vault. Without the variable they are skipped.

| Test | Needs | What it does |
|---|---|---|
| `test/golden/` | `GOLDENS=1`, a Mac | compares pictures; `pictures.yml` runs it |
| `test/real_account/` | `NC_URL`, `NC_USER`, `NC_PW` | sync against a real Nextcloud, in a scratch folder |
| `test/perf/search_perf_test.dart` | `ANTHORUM_PERF=1` | search times at the size of a real vault |
| `test/indexing/pkms_10k_benchmark_test.dart` | `ANTHORUM_RUN_10K_BENCHMARK=1` | index of 10,000 notes |
| `test/import/legacy_import_10k_rehearsal_test.dart` | `ANTHORUM_RUN_P09D4=1` | import of 10,000 old notes |
| `test/indexing/metadata_audit_test.dart`, `test/editor/roundtrip_audit_test.dart` | `AUDIT_VAULT=<vault copy>`, `--tags audit` | every page is read, and written back unchanged |
| `test/search/search_vault_repro_test.dart` | `ANTHORUM_SEARCH_SAMPLE=<folder>` | search over copied pages |
| `test/table/typed_edit_vault_copy_test.dart` | `TYPED_EDIT_DIR=<folder with orig/ and work/>` | every property edited once |
| `packages/anthorum_core/test/table/typst_table_vault_copy_test.dart` | `ANTHORUM_TABLES_VAULT=<vault copy>` | every table read and edited |
| `test/graph/every_map_test.dart` | `RENDER_DIR=<folder>` | saves a picture of each map of the graph screen, 64 made-up pages, phone and computer, light and dark |
| `test/family/` board and views | `RENDER_DIR=<folder>` | saves pictures beside the checks |

## Newcomer jobs

`flutter test test/newcomer` plays ten jobs of a person who has read nothing, each from start to end on a made-up phone, in a vault with a trip, a book of 40 chapters, 300 pages and a second person. CI runs the folder with the rest of `test/`. The rules of a job (`test/support/newcomer_job.dart`):

- It finds its way by visible words and by icons with a tooltip, never by a widget key.
- It has a limit of taps, and it may not need Settings.
- Every text on its way is read for our own words (extension, kind, pairing, sync file, .typ, .anthorumsync, entity). "vault" is printed with each job but allowed.
- A press that changes nothing and says nothing is a failure.

What still fails is listed in the job's `known`, each line with the task that repairs it. A new failure fails the run, and so does a listed one that is gone: the list only gets shorter. A screen that changes its words changes the job in the same pull request. The same folder is not the place for a test of one feature.

The made-up phone (chat, files, "Open with") is `package:button_walk/newcomer_phone.dart`, connected in `test/support/newcomer_phone.dart` and `newcomer_app.dart`; the second phone and the stand-ins for the network are `newcomer_network.dart`. It is Android as far as the manifest goes; the start page, the camera and the PDF engine are not played. `test/reading/platform_file_types_test.dart` checks that each platform offers the book and PDF types for a tap.

## The newcomer round (a real person)

Made-up people do not get stuck like people. Before each release one person who has not used Anthorum, and was not told about it, gets five jobs and twenty minutes, on the test app with made-up data. No tutorial, no explanation, no hints: who watches says nothing but the job. The screen is recorded; the recording and any notes stay private, never in this repository.

1. You have just installed this. Write something down, add something you have to do, and find this month's calendar.
2. A friend sent you a PDF in a chat. Read it and keep it.
3. Add this book. Then find your trip again.
4. Share the trip with this second phone, and check that a change made there reaches yours.
5. Delete the trip. Then you changed your mind: get it back.

For each job write down: done or not, where the person stopped or turned back, and their words. What they found goes to the section NU of the tracker (`docs/plans/activity-plan.md`) the same day, and the release's readiness table gets the row [facts.md](facts.md) describes.

## Random sync runs

`test/sync/random_devices_test.dart` lets three made-up devices type, rename and delete at random, stops the app at a write and lets the server fail. At the end all devices must be the same and no typed line may be gone. CI makes 6 runs, the nightly job 150 with new numbers. A failure prints its number and a diary: repeat it with `ANTHORUM_SEED=<number> ANTHORUM_RUNS=1`.

With `ANTHORUM_SMALL_FILES=1` the devices also save and remove searches, stars and calendars, the files of a box that are not pages: all devices must hold the same ones, what nobody removed must be there, and what a device removed must stay gone. The switch is off for now: on 2 January 2027 a removed one came back after sync in 28 of 60 runs (from `ANTHORUM_SEED=1000`). It becomes the default, and the switch goes, once that is repaired.

## Bad moments

`everyBadMoment` (`test/support/bad_moments.dart`) runs an action again and again: each of its writes is refused once, the app is stopped at each, and another program adds a line to the page in between. The check then reads the disk as the next start finds it. A new place that saves gets its test in `test/vault/bad_moments_test.dart`: no text is lost, and what did not work is not called done.

## Planted faults

`python3 tool/mutants.py` changes one line at a time in the code that locks, sends, shares or repairs (`==` to `!=`, a `return` or a write left out), each in a copy, and counts the changes that no test notices. The weekly job fails when a file has more than its number in `LIMITS`. `python3 tool/mutants.py share --show` names them for one file. First write a test for those that could lose or leak something, then lower the number; many of the others change nothing that matters.

## Tests in the running app

`integration_test/` holds the tests that need the real engine or a device:

- `ci/`: run on a Mac every night and before a release (`integration.yml`), by `make verify` and, on a phone, by `make verify-android`. A new file runs by itself, so it must need no account, no phone and no file of yours.
- The Kotlin tests in `android/app/src/androidTest` run on an emulator every night and when `android/` changes (`android-test.yml`), and with `make verify-android` on a phone. It also closes the app in the background and opens it again from the recent apps, to see that a share comes back once.
- `device/`: `make verify-android` only. Frames, the graph's speed, the worker and Android's folder access. `editor_frames_test` and `plain_editor_frames_test` need `--dart-define=P12_FRAME_GATE=true`; `vault_worker_saf_shutdown_test` needs `--dart-define=AUDIT_VAULT=true` and a throwaway vault named `AnthorumAuditVault` open in the test app.
- `private/`: started by hand with files of your own: a model (`P21_MODEL_DIR`), a vault copy (`P21_VAULT_ROOT`, `ANTHORUM_PRIVATE_GRAPH_ROOT`) or PDFs (`ANTHORUM_PRIVATE_PDF_ROOT`). The head of each file says how. On Android the test waits until the computer has pushed the files.
- `every_button_test.dart`: [every-button.md](every-button.md).

A test that does not fit a platform says `skip:`, never `return`: a `return` reports a pass.

## Widget tests

- A widget test does no real file I/O: under the test's fake clock it never completes and the test hangs. Use an in-memory storage fake, or wrap the I/O in `tester.runAsync`.
- Wait for a state you can see (a button enabled, a menu item present) with `settleUntil` (`test/support/settle.dart`), never for a fixed number of pumps: such a test passes on the Mac and fails on Linux CI.
- No `pumpAndSettle()` while a spinner is on screen, it never settles: `pump()`, then `pump(const Duration(milliseconds: 400))`. After a new theme or another animated change do call it before you read colours or sizes.
- `await tester.testTextInput.receiveAction(...)`; without `await` the harness throws "Guarded function conflict".
- Dialog and picker buttons are in sentence case (`Cancel`, `OK`). When a value stands both on the page and in an open menu, tap `find.text(x).last`; to look only inside a sheet use `find.descendant(of: find.byType(BottomSheet), ...)`.
- `find.byType(X)` matches the exact type only: for a parent type use `find.byWidgetPredicate((w) => w is X)`. `find.byTooltip(x)` returns the tooltip, not its button.
- A snack shown under an open sheet can't be tapped: close the sheet first. A timed snack needs one pump for its entry and one for its timer.
- Text styles from `anthorumTheme(...)` have no size or weight until `Theme.of(context)` merges them: compare with `Theme.of(tester.element(finder)).textTheme`.
- A widget that brings the screen's one scrollable gets a `Column` as its test body, never a `ListView`.
- A change that moves buttons runs every test that taps their keys (grep the keys in `test/`).

## Data and Typst

- Value classes (`FilterCondition`, `SortKey`, `DatabaseView`, `BoardCard`, `BoardEdge`) have no `==`: compare `toJson()`. The `toJson()` of a card or edge spreads `extra` into the top level.
- A writer of Typst source is tested by compiling the output (`test/support/typst_compile.dart`), never by parsing it back. Also prove that every byte outside the changed property is the same.
- A note's header holds all `properties:` on one line: assert the one property and that every *other* line is unchanged.
- A table source that never loaded can't save: load and save through the same instance. `DatabaseController.load()` copies `TableData` field by field, so a new field is added there too.
- A link cell holds link text (`[[id|Title]]`, several joined with ", "). Read it with `entityLinks`, `entityDisplay` and `entityLinkText` from `package:anthorum_core/table.dart`; never split it on a comma. `part_of` holds bare ids.
- Keep unknown board keys (`extra`) byte for byte. Generators are deterministic and must end on cycles and self-links.
- A ranking test whose fixture uses the candidate's own key can pass while the rule never fires on real data.
- `kVaultIndexVersion` goes up only when parsing changes.
- Anything that packs, sends, copies or renames files is tested with `difficultNames` (`test/support/difficult_names.dart`), and names and contents are compared, not the count.
- Made-up data only. No test reads or writes a real vault.

- For a test at a large size make the data, don't copy a real vault: `python3 tool/anthorum_scale_fixture.py --output-dir <new folder> --nodes 15000 --edges 60000 --chunks 0` writes the same notes and links on every run (three languages, few notes with very many links) as JSON lines.

## The code around a test

- Never move the editor to another place in the widget tree when something around it comes or goes: it is rebuilt and loses the keyboard. Don't put a scrollable inside a scrollable.
- A `part of` file is analysed through its parent library and gets no imports of its own.
- A write must not join a refresh that was already running: changes near `_queueMutationRefresh`, `mutateNote` or the board's drop run `test/tasks/mutation_refresh_inflight_test.dart` and `test/tasks/kanban_overlap_test.dart`.
- `test/app_shell/release_config_test.dart` pins lines of `Makefile` and `.github/workflows/release.yml`; `test/design/design_tokens_test.dart` pins the design rules. Change them in the same commit.
- When a rule changes, grep the tests for the old behaviour first.
- A check piped into `tail` loses its exit code: use `tool/quiet.sh`.
- A change to the Typst package also needs a look at a rendered page: a file that compiles can still look wrong. For `typst/packages/anthorum-diagram` CI compares the rendered pages with `tool/diagram_goldens.sha256`; when the new look is right, run `tool/diagram_goldens.sh --update` and commit the file.
