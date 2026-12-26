# Tests: rules that were paid for

Collected from the finished work waves. Read it before you write a widget test or a test that touches files.

## Where a test goes

- In the folder of its feature: `test/editor/`, `test/sync/`, `packages/anthorum_core/test/heal/`. Never a folder or a file name that says when it was made (a wave, a task id).
- What several tests use (fakes, sample data, helpers) goes in `test/support/`, for the core package in `packages/anthorum_core/test/support/`.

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
