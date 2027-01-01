# Anthorum design system

One page for anyone adding or changing UI. Token values live in
`design/tokens/tokens.json` (generated into `packages/anthorum_ui/lib/ds/tokens.g.dart`, used
through `packages/anthorum_ui/lib/ds/constants.dart`), icons in `packages/anthorum_ui/lib/ds/app_icons.dart`, components
in `packages/anthorum_ui/lib/ds/`. Import everything with `package:anthorum_ui/ds/ds.dart`.

`test/design/design_tokens_test.dart` scans every file under `lib/` and fails when a
rule below is broken: spacing, radii, icon sizes, type sizes, motion, palette
colours, `AppIcons` glyphs, sheets, snackbars, dialog buttons, dialog field
borders, button types, tooltips on icon and menu buttons, surface messages,
spinners, and that every component here is exported and documented.
`test/design/contrast_test.dart` checks colour contrast: 4.5:1 for every text colour
(including the error red) on the app, dialog and sheet surfaces, and 3:1 for
graphics. `test/design/ds_components_test.dart`
covers the components and their states.

The decisions behind these rules are from 14 October 2026 (private archive).

## Tokens

| Scale | Tokens | Rule |
|---|---|---|
| Colour | `anthorumColorScheme(brightness)`, `warningColor(scheme)`, `kOnImage`, `kImageGradientScrim`, `kImageControlScrim`, `kSearchRevealFill` | Use `ColorScheme` roles. No `Colors.*` except `transparent`, `black`, `white` for compositing. Data palettes (graph edges, highlights) stay next to their data. |
| Type | Material `textTheme` | No `fontSize:` literals. Body text `bodyLarge`, rows `bodyMedium`, secondary `bodySmall`, pills `labelMedium`, section headers `labelMedium`, sheet titles `titleLarge`. |
| Spacing | `kSpace4`, `kSpace8`, `kSpace12`, `kSpace16`, `kSpace24`, `kEditorInset` (18) | A padding, gap or `spacing:` equal to a token value must use the token. Other values are allowed only for optical or structural offsets (an indent that lines up with an icon, canvas margins). |
| Radius (Material 3) | `kRadiusExtraSmall` (4), `kRadiusSmall` (8), `kRadiusMedium` (12), `kRadiusLarge` (16), `kRadiusExtraLarge` (28), `kRadiusListTile`, `kFieldBorder` | Menus extra-small; chips and cells small; rows, cards, inputs medium; FAB-size surfaces large; dialogs and sheets extra-large; buttons full (stadium). |
| Elevation (Material 3) | `kElevation0`…`kElevation5` (0, 1, 3, 6, 8, 12 dp) | 0 flat/outlined cards; 1 elevated cards and bars; 2 menus, popups, popovers and bars or pills that float over content; 3 modal sheets, dialogs and FABs; 4 dragged cards; 5 highest elevation. |
| Icon size | `kIconInline` (16), `kIconDense` (18), `kIconSmall` (20), `kIcon` (24), `kIconLarge` (48) | Inline in chips and badges; dense rows; compact controls; standard tiles; the focal icon of an empty or error state. |
| Target | `kMinTapTarget` (48) | Anything tappable hits at least 48dp, even if it draws smaller. |
| Motion (Material 3) | `kDurationShort1`…`kDurationLong4` (50–600 ms), `kEasingStandard`, `kEasingEmphasizedDecelerate` etc.; roles `kMotionDock` (short3, 150ms), `kMotionStatus` (short4, 200ms), `kMotionGraphZoom` (medium1, 250ms) | Animation only. Debounce, autosave and network timeouts are behaviour and are named where they are used. |

Naming: every token starts with `k`. Scales picked by value are named by value
(`kSpace16`); scales picked by role are named by role (`kRadiusSmall`).

## Layout rule

Show content, not controls. Never stack control rows under a field or chip row. Pin controls at the chip row's end or in the app bar. View toggles are icon only.

## Design pipeline

1. `design/tokens/tokens.json` is the only place a token value is edited.
2. `dart run tool/design_tokens_gen.dart` writes `packages/anthorum_ui/lib/ds/tokens.g.dart` from it (`--check` fails when the file is stale).
3. FigCraft frames are built from the same JSON: `design/figcraft/build.py`, specs in `design/figcraft/specs/`.
   There is one FigCraft file, `design/figcraft/anthorum-screens.figcraft` on main, built only by `build.py all --save`; `build.py audit` and `design/figcraft/rebuild-queue.txt` (checked in CI) say which frames it lacks or has from an older spec (`design/figcraft/SPEC.md` → The one FigCraft file).
   Never save it (or a copy) from a worktree or another folder. A spec or token change commits the spec plus the `build.py audit --queue` output (`design/figcraft/rebuild-queue.txt`), which CI checks.
4. Each framed screen has a widget test that compares the screen with its frame (`test/design/support/frame_digest.dart`, `screen_compare.dart`).
5. `dart run tool/screen_lists.dart` writes the lists of screens from the code. Nobody edits them for a new screen; `test/design/screen_lists_test.dart` fails when one is not what the command writes, and names what the code does not say yet.
   - `design/screens.json`: every frame with the test that names it. A frame that changed needs its screen test again, then the command. Covered frames never fall (unless the specs are deleted), `manual` (compared by eye, with a reason) and `knownDrift` (texts that may differ, each with a reason) never grow: these two are the only parts written by hand.
   - `design/screen_inventory.json`: every screen, sheet and dialog class (a widget whose build puts up a `Scaffold`, `SettingsPage`, `AppSheet`, `AlertDialog` or `Dialog`), and under `dialogs` those a function builds without a class (`showDialog`, `showAppSheet`), as `function: title` or the class that is shown. A comment on the line above the class, or above the call, says which list it is in: `// Frame: share_editor, share_invite` (framed) or `// No frame: progress only` (parts, with why). Without a comment it is `unframed`: shipped before this check. A new one fails, and `tool/pr_notes.py` fails when their number grows.

A new screen, sheet or dialog ships with its FigCraft frame in the same change: light and dark specs in `design/figcraft/specs/`, a screen test (`test/design/*_frames_test.dart`) and its `// Frame:` comment; then run the command. Build it from the same `lib/ds` components and tokens the frame uses. Behaviour with no screen of its own (a sync rule, a merge) needs no frame.

## Icons

One glyph per meaning, through `AppIcons` (`AppIcons.close`, `.delete`, `.edit`,
`.settings`, `.overflow`, `.warning`, `.sync`, ...). Note kinds become icons only
through `iconForKind(kind)`. A glyph `AppIcons` owns must not be used as
`Icons.*` anywhere else.

## Components

### `AppTile`
Row for settings pages, the More drawer and other padded containers.

| Property | Type | Default | Meaning |
|---|---|---|---|
| `icon` | `IconData` | required | Leading icon at `kIcon`. |
| `title` | `String` | required | |
| `subtitle` | `String?` | null | Up to two lines, five when the text size of the device is above 1.2. |
| `trailing` | `Widget?` | null | Switch, chevron, menu. |
| `onTap` | `VoidCallback?` | null | Null makes it a read-only info row. |
| `enabled` | `bool` | true | False dims the row and ignores taps. |
| `selected` | `bool` | false | Marks the current choice. |
| `singleLineSubtitle` | `bool` | false | One ellipsised line, for paths. |

Use `AppTile` inside a container that supplies the 16dp gutter; it adds 8dp of
its own. Use a plain `ListTile` for edge-to-edge lists; the theme gives it the
16dp inset. Both end up on the same text column.

Accessibility: it is a `ListTile`, so it is announced as a button when tappable
and reports disabled and selected states.

### `AppSection`
Titled group of tiles. `title`, `children`, `divider` (default true; pass false
for the first section). The title is announced as a heading.

### `AppSheet` and `showAppSheet`
Every bottom sheet opens with `showAppSheet` and returns an `AppSheet`.

| Property | Type | Meaning |
|---|---|---|
| `title` | `String` | `titleLarge`, announced as a heading. |
| `subtitle` | `String?` | Context under the title, two lines at most. |
| `trailing` | `Widget?` | Action on the title row, such as Skip. |
| `children` | `List<Widget>` | Default constructor; scrolls when tall. |
| `AppSheet.body(child:)` | `Widget` | A child that scrolls or flexes itself. |
| `edgeToEdge` | `bool` | Only `AppSheet.body`: the child takes the whole width and keeps its own gutters. |

As in Material 3, a sheet has no X on a phone: a swipe, a tap outside, Back or a
tap on the drag handle (48 dp, read out as "Close") closes it. On a desktop the
sheet adds a Close button to its title row.

`showAppSheet` options: `isScrollControlled` (text fields, tall sheets),
`isDismissible`, `enableDrag` and `constraints`.

A bottom sheet is at most `kSheetMaxWidth` (640dp) wide, as in Material 3. On a
window from `kPopoverMinWindow` (840dp) a short choice is no bottom sheet: it
opens in a popover next to what was pressed (`showPopover`, `PopoverAnchor`),
and the page behind stays bright. Every sheet that is not `isScrollControlled`
is such a choice; `popover: true` with a `popoverWidth` asks for it from a
taller one, `popover: false` keeps the bottom sheet. A sheet the app opens by
itself stays at the bottom. Content that lays itself out differently asks
`PopoverScope` (`PopoverScope.of(context)`).

The sheet supplies the 16dp gutter and gives `ListTile`s inside it no inset of
their own, so row text lines up with the title. Content inside a sheet adds no
horizontal padding.

Do not call `showModalBottomSheet` directly, and do not open a sheet without a
title.

### `DayPickerSheet` and `pickDay`
Choosing a day opens `pickDay`, never Flutter's `showDatePicker`: a month over
the whole width of a phone, so a day is 48 dp wide, with Cancel and Choose
(`confirmLabel`) at the bottom. It returns the day, or null.

### `AppEmptyState`
For a tab, page or pane with nothing to show: `icon`, `title`, `hint`, optional
`primaryAction` and `secondaryAction`, and `loading` while the index builds.
The icon is `kIconLarge`, so the block has a focal point; the loading spinner
sits in a box of the same height, so the title does not move when it ends.

`AppEmptyState.error(title:, hint:, details:, primaryAction:)` is the same
surface when loading failed: warning icon in the error colour, a hint in plain
words that says what to try, and a Retry action where one exists. Put the raw
exception in `details`: it shows behind a "Details" button as selectable text,
never as the hint. The title is a live region, so screen readers announce it.

| State | Use |
|---|---|
| Empty | Nothing to list yet, or no match for the filter. |
| Loading | `loading: true` while the index builds; hint and actions hide. |
| Error | `AppEmptyState.error` when reading failed. |

An empty section inside a longer list (a kanban column, a group in a list)
stays a one-line row, so the list does not jump when the section fills. A
`Center(child: Text(...))` is never used for either.

Write the title as what is missing ("No recordings yet") and the hint as what
fills it ("Record or import audio to get started.").

### When something can fail
A failure is always said, in plain words, and the raw error is never the
message: it goes to the app log and behind a Details button.

| Case | Use |
|---|---|
| A button that writes, sends or opens | `guarded(context, 'save the note', () => ...)` (`packages/anthorum_ui/lib/ds/guarded.dart`). `false` from the action counts as failed. |
| A failure caught by hand | `showError(ScaffoldMessenger.of(context), 'save the note', error, stack: stack)`; `errorText` (`packages/anthorum_ui/lib/error_text.dart`) for a line that is not a snack |
| Something that loads | `LoadView` (`packages/anthorum_ui/lib/ds/load_view.dart`): spinner, content, or `AppEmptyState.error` with Try again. Not a `FutureBuilder`. |
| Long work nobody may leave | `withProgress(context, 'Importing vault', (progress) => ...)` (`packages/anthorum_ui/lib/ds/progress_dialog.dart`), the action reports steps through a `WorkProgress`: Back does not close it |
| A file outside the vault | `writeFileAtomic` (`anthorum_core`, `storage.dart`): the old file or the new one, never half. `ownerOnly: true` for secrets, `writeFileAtomicSync` where the app may be gone the next moment. Inside a vault: `VaultStorage`. |
| A settings file in the vault | `readSettingsMap`, `readSettingsJson` or `readMounts` before a save: a damaged file throws `UnreadableSettings` and is never saved over |
| Typed values that Back would lose | `UnsavedGuard` (`packages/anthorum_ui/lib/ds/unsaved_guard.dart`): saves first, or asks. Open a guarded sheet with `enableDrag: false`. |

The words after "Could not" are a verb with its object: 'save the note', not
'Saving failed'. `python3 tool/ratchet.py` counts the places that still do it
another way (`--list` names them); a pull request may only lower the counts.

### `AppSearchField`
The one search field: outlined, dense, a search icon in front and a clear
button once there is text. Used by `LibraryToolbar`, Search, Settings
and every search inside a sheet.

| Property | Type | Default | Meaning |
|---|---|---|---|
| `hintText` | `String` | required | What can be searched ("Filter notes"). |
| `onChanged` | `ValueChanged<String>` | required | Also called with `''` when cleared. |
| `controller` | `TextEditingController?` | null | Pass it when the caller sets or reads the text. |
| `fieldKey` | `Key?` | null | Keys the inner `TextField` for tests. |
| `autofocus` | `bool` | false | |

It adds no padding; inside an `AppSheet` it lines up with the title.

### `HintName`: a field that has only a hint
A hint goes away with the first letter and leaves a screen reader with a field
without a name. A field with `labelText` is fine; one that shows only a
`hintText` stands in a `HintName` (`AppSearchField` has it), and one without
either in `Semantics(label: ...)`. `test/app_shell/screen_reader_names_test.dart` holds this.

| Property | Type | Default | Meaning |
|---|---|---|---|
| `controller` | `TextEditingController` | required | The field's own. |
| `hint` | `String` | required | Read as the name once there is text. |
| `child` | `Widget` | required | The field. |

### `ContentList`: every list of content
Rule: a list of things a person keeps (screenshots, recordings, articles, notes,
people, tasks, scans and whatever comes next) is a `ContentList<T>`
(`packages/anthorum_ui/lib/table/content_list.dart`), never its own list with its own chips. It gives
each kind the same flow:

- one row of controls: a drop-down per chip field (`TickMenuChip`, several values
  can be ticked), view menu (cards, table, tree where it applies), "Filter and
  group", and + for what can be added. A drop-down keeps its name; the number of
  ticks takes the arrow's place, so ticking moves nothing. Up to four chips share
  the width and shorten their words, so the row never scrolls sideways on a phone.
  There is no "All" chip: nothing ticked is
  all, a value or a trip is taken off where it was put on, and a "Clear filters"
  button shows only for a filter of the view or a saved view;
- the same search, filter, sort, group and saved views as every table;
- a small round picture, or the icon of its kind (`ContentPicture`);
- hold or right click for the actions (`showListActions`).

A new kind says only what differs: its fields (`ContentField`), which of them
are filter drop-downs (`chipFields`), the view it opens with (`home`), its actions and, if needed, its own
card. The view is kept per device under `list.<name>.view`; saved views sync in
`_system/databases/list-<name>.views.json`. Examples: `screenshot_list.dart`,
`audio_shelf.dart`, `task_list.dart`. A list on a page of its own puts Search in
the app bar (`scan/scan_screens.dart`).

### `KindBar`, `KindMenu` and `KindRow`
Library shows its lists as one `KindBar` under the app bar: Pages, Tasks,
Calendar and the other kinds that have content, the rest under More. Search puts
the selected kind in `titleMedium` with a down arrow: `KindMenu` opens a
content-width `MenuAnchor` with an icon for each kind and a check on the current
one. `KindRow` holds that row within `kListMaxWidth`. The list's filter
drop-downs follow below, with the list controls at the end of that row.
The floating button runs the first action for the kind. Other creation actions
live in the app bar’s ⋮ menu. Empty lists show an icon, a title and one sentence.

### `KanbanBoard`
The one Kanban of the app: columns side by side, each with its cards. A
`KanbanColumn` builds only what is in view, from top to bottom: a `KanbanCard`
(it can be dragged when it has data), a `KanbanPlace` (the gap a card can drop
into) or a `KanbanLine` (a group's heading). Never build columns by hand.

### `ZoomMenu`
The zoom of a chart in time (Gantt, life lines): a text button with the current
step opens a menu with all steps. `rulerFollows` keeps the ruler over the chart.

### `LibraryToolbar` and `LibraryFilterChip`
`AppSearchField`, optional trailing sort and group buttons, and one scrolling
chip row, for a page that is not a list of content. A list uses `ContentList`.

### Choice lists in sheets
A sheet that picks one of several options ("Which text?") marks the current one:
`selected: true` and a trailing `Icons.check`. Row labels do not repeat what the
sheet title already says (`#travel` · "Add to this day", not "Add tag "travel"
to this day"). Recently used items go under a `titleSmall` label in the primary
colour ("Recent").

### `showSnack`
`showSnack(context, message, action:, duration:, bottomInset:)` is the only way to show a
snackbar. While a sheet is open the app shows it above the sheet (`SheetMessages`, `packages/anthorum_ui/lib/ds/sheet_messages.dart`). `bottomInset` floats it clear of a button at the bottom edge (`kSnackAboveFab`). Pass `duration` only when the user must act elsewhere before it goes.

### Removing
Every removal follows one rule, so a person never loses something by one tap:

| The thing can be... | Do | Helper |
|---|---|---|
| put back exactly (a calendar in a list not yet saved, a whiteboard card, a built-in extension switched off) | remove at once, then a snackbar `Removed <name>` with **Undo** | `showUndoSnack(context, message, onUndo)` (packages/anthorum_ui/lib/ds/snack.dart) |
| not put back (files deleted, a device unpaired, a server's tasks reset) | ask first: `<Verb> <name>?`, say what is lost, red primary named for the action | `confirm…` in packages/anthorum_ui/lib/ds/remove_asks.dart (`showConfirmDialog(destructive: true)`) |

The row and the Undo do not wait for the files: change the list first, put it back if the work fails.
Pass `duration` where the loss is large (a scanned page: 10 s).

Inside a bottom sheet the Undo is a `TextButton` with the undo icon in the sheet itself (News desk
peek): a snackbar would cover the lowest row. Records another program owns (news stories, channels)
are never deleted: Skip this story and Remove channel set a status the owner skips, and Undo sets it back.

New asks go in `remove_asks.dart` with a frame in `test/design/remove_asks_frames_test.dart`; an Undo
gets a `<screen>_removed` frame showing the snackbar. The feature maps (`test/features/*.yaml`,
verb `undo`) check both.

### `showConfirmDialog`
Every yes/no question. Dismiss is "Cancel" on the left; the primary is a filled
button named after the action. `destructive: true` colours it as an error.
`confirmKey` keys the primary button for tests.

Dialogs that collect input (a name field, a picker) build their own
`AlertDialog` and follow the same rules:

| Rule | Example |
|---|---|
| "Cancel" is the first action | `Cancel` · `Save` |
| The primary is a `FilledButton` named after what it does | `Rename`, `Add`, `Select replacement` |
| At most two actions; a third choice goes in the body as a text button | Installed module: `Uninstall` (red, in the body) · `Cancel` · `Update` |
| A destructive secondary is a `TextButton` in the error colour | Timer: `Discard` · `Stop and keep` |
| An informational dialog has one `Close` button; the end of a multi-step flow may say `Done` | |
| Never "OK", "Yes" or "No"; labels say what happens | `Stop and keep`, not `Stop now` |

The one dialog with three actions is the article merge (`Keep existing` ·
`Use imported` · `Save manual merge`): a three-way decision in a full-width
dialog. The guard allows it by name.

"Later" and "Back to setup" are kept where the meaning is not cancel.

### Text fields
The theme draws fields borderless, because the editor and inline inputs are
bare text. Every other field sets `border: kFieldBorder`: dialog and form
fields, outlined, medium radius. Search is always `AppSearchField`. Never
`OutlineInputBorder()`; its default radius is off the scale.

### Buttons
`FilledButton` for the one primary action, `OutlinedButton` for secondary
actions next to it, `TextButton` for dismiss and low-weight actions. No
`ElevatedButton`: the theme does not shape it. Every `IconButton` and
`PopupMenuButton` sets `tooltip:`, which is also its screen-reader label,
unless an enclosing `Tooltip` already labels it.

### Menus
A menu of `ListAction`s (`ListActionsButton`) is a sheet from below on a window under `kSheetMaxWidth`. Other overflow and pick-one menus are `PopupMenuButton` (`AppIcons.overflow` for
overflow). The theme gives menus and `MenuAnchor` the extra-small radius (Material 3).
The Display sheet ("Filter and group") never opens a second sheet: a filter is made
in place (`_FilterEditor`, frame `filter_editor`), and field, condition, sort and
group are `MenuAnchor` menus on their rows. A choice changes the list at once; an
unfinished filter changes nothing.

### Chips
| Chip | Use |
|---|---|
| `FilterChip` | Toggles a filter on and off (graph legend, orphans). |
| `ChoiceChip` | Picks one of a small set. |
| `InputChip` | A value the user added and can remove (tags, aliases). |
| `ActionChip` | Runs a one-off action. |
| `Chip` | A read-only label. |
| `TickMenuChip` | One filter of a list as a drop-down; several values can be ticked. |
| `LibraryFilterChip` | A filter chip in a toolbar, a sheet or a plain database's row. |
| `PropertySelectChip` | A single-value property picked from a menu (article status). |

Compact layout: show content, not UI. Controls that belong to a list (Save,
a List/Tree toggle, Open database) go at the end of its chip row
(`FilterChipRow.trailing`, `LibraryToolbar.chipsTrailing`) or in the app bar,
never on a row of their own under the field or chips. The List/Tree toggle is
one 48 dp `IconButton` (`EntityTreeToggle`): each tap goes to the next view, the
icon shows the current one, and the tooltip names both. The board and repo map
switches are icon-only `SegmentedButton`s with tooltips.
The entity page header is one 48 dp chip row and nothing else (EP, 2026-12-14):
title and kind sit in the app bar; Details, Part of, Contains, Mentioned and
the reverse-relation chips scroll sideways on one line; Timeline and the entity
menu (Board, Fill info with its "Mark public" hint, Loans, Family tree, Edit
details, Calendar, Change kind icon) are pinned at the row's end. Linked
references open from the Mentioned chip in a sheet. `test/entities/entity_page_test.dart`
fails when the collapsed header grows past 49 dp; frame `main_entity_page`.
A note link in running text never drops whole to the next line: in the editor
a chip too long for the rest of its line wraps in place (hanging from the
line's top), and read views draw links as tinted, wrapping text.

### Family tree toolbar
A family tree board (Family tree in the entity menu) has one control row under
the app bar (`FamilyToolbar`, `packages/anthorum_family_tree/lib/src/family_tree_view.dart`), never a
second one: icon toggles for the layout (oldest at the top or on the left) and
Years (couples at their birth year, with a ruler); with a focus, the person's
chip and the up and down generation steppers; Home and Back; a path chip; and
the table and Filters pinned at the end, Filters with a count badge. The table
(`FamilyTablePage`) is the same `DatabaseScreen` as every other table, read
only; going back with fewer people than all fades the rest and shows a chip
such as "12 people" that opens the table again or shows everyone. The filter sheet
(`FamilyFilterSheet`) uses `LibraryFilterChip` for side, surname and unsure,
and a range slider for the birth years. Filtered-out cards fade to 30% in
place; the focus card has a 2 px primary outline. Long-press a card for Focus
here and "How are we related?". Any view but the default is drawn from the
vault and never saved. Frames: `w64_family_tree_right`, `_years`, `_focus`,
`w64_family_filters`, `w64_family_card_menu`, `w64_family_path`, and
`w64_family_table` (`test/family/family_table_test.dart`); the others are made with
`design/figcraft/family_frames.py` from the renders of
`test/family/family_tree_views_test.dart`.

### Arrow bar
A selected arrow on a whiteboard shows `EdgeBar` (`lib/widgets/edge_bar.dart`), a floating bar
(elevation 2) at the line, never a sheet or dialog: Start and End (menus with the drawn end before
its name: None, Arrow, Open, "More shapes…"), Line (drawn solid, dashed, dotted), Label (a field in
the bar) and a red bin. It stays inside the window and off the arrow's middle; on a phone it sits
above the bottom edge. The pictures use the canvas painter (`lib/widgets/edge_marks.dart`). A drawn
family view is read only and has no bar. Frames: `w64_edge_bar`, `_menu`, `_desktop`.

### `PropertyPill`
Use `PropertyPill` for values of select, status and relation fields. Its
`PropertyPillTone` can be neutral, primary or tertiary. Supply `onTap` to make
it interactive; without `onTap` it has no tap action. Interactive pills keep a
48dp minimum tap height while the visible pill stays compact.

### `PropertyField`
`PropertyField` displays a table column and its value in a typed row. Supply
`column`, `value`, and optionally `onChanged`. Text, number, email and URL
values edit inline with the appropriate keyboard and commit on Done or focus
loss when changed. Email and URL values use the primary color. Dates open a
date picker initialized from the value or today and retain the existing date
format. Select and multi-select values use tertiary pills and open an option
menu with a dialog for adding a new value; multi-select choices toggle
membership. Checkbox changes preserve the existing true/false, yes/no or
Yes/No spelling. Entity values are neutral pills. With `onPickLink` set and the field editable,
each pill has a remove control (except `fixedLinks`) and `+ add` asks for one note.

An empty editable value shows `+ add`. A `readOnly` field shows a lock icon in place of the type icon only
when its column is `managed` (machine-owned) or a `lockedReason` is given; Title, Part of and Tags are merely
read-only for now and keep their type icon. `RecordCard` and `RecordProperties` leave out a field that is
empty and cannot be edited (`hidesEmptyField`). Provide `lockedReason` for a tooltip. Set `interactive: false` to
leave taps to a parent; omitting `onChanged` also disables editing.

### `RecordRow` and `RecordAvatar`
`RecordRow` is one record in a list, 56 to 72 dp high: a round picture, the title in one line (`bodyLarge`) and
under it `recordLine`, the first two filled fields of those chosen in Display, joined by " · " without their
names. Empty fields say nothing and there is no "+ add": the record a tap opens has every field. The list draws
a divider between rows. `selected` fills the row with `secondaryContainer` and shows a checkbox in the
picture's place; `locked` shows a lock at the end and `onSurfaceVariant` text. `RecordAvatar` is the picture:
initials for people, else the kind's icon. A list of records is at most `kListMaxWidth` (840) wide, centred;
Table and Board use the whole width. Cards, Table and Board are chosen in the Display sheet, behind the
layout icon in the app bar.

### `RecordCard`
`RecordCard` is one record on a Board: a `titleMedium` title and one non-interactive `PropertyField` per
field. The column outlines it. Taps and long presses go to the whole card; `locked` shows a lock beside the
title, one lock (rows set `showLock: false`) and `onSurfaceVariant` text.

### `RecordProperties`
`RecordProperties` is the property list of one record, used by the peek sheet
and later by the entity header. It does not scroll; its container provides scrolling.

### Field type icons
Use `fieldTypeIcon` to choose a glyph for a column type. Pass `locked: true`
to show `Icons.lock` instead.

| Type | Glyph |
|---|---|
| text | `Icons.short_text` |
| number | `Icons.tag` |
| date | `Icons.event` |
| checkbox | `Icons.check_box` |
| select | `Icons.arrow_drop_down_circle` |
| multiSelect | `Icons.checklist` |
| entity, relation | `AppIcons.link` |
| url | `Icons.language` |
| email | `Icons.mail` |

### `LoadingIndicator`
The only spinner. `size: kIconSmall` and `strokeWidth: 2` in rows and buttons;
no size when it fills a pane.

### Flat rows: `AppTile.flat`, `AppSection.flat`, `AppSectionHeader`
`AppTile(flat: true)` is the edge-to-edge row (`kSpace16` inset, no rounded
shape) for library and search lists; `count`, `chevron` and `meta` add a count,
a chevron and a line under the subtitle (an explicit `trailing` wins).
`AppSection(flat: true)` draws hairlines before, between and after its rows and
ignores `divider`. `AppSectionHeader` is the one group heading (`Title · n`,
optional `trailing` and `onTap`) for Tasks, Articles and Library groups; use it
directly in lazy lists.

### `FilterChipRow`
The one chip row: a horizontally scrolling row of `LibraryFilterChip`s (one chip
= `LibraryFilterChip`, everywhere) with an optional `trailing` pinned at the
right. `LibraryToolbar` uses it; `LibraryToolbar(showSearch: false)` drops the
search field (Search is a main place) and moves its sort
and group buttons into the row's trailing slot. Under 600 dp wide the trailing
controls scroll after the chips instead of staying pinned, so they never cover
the last chip; the row's end fades while more lies past it.

### `EdgeFade`
Wraps a horizontal scroller (a chip row, a scrollable `TabBar`) and fades its
trailing edge into the surface while more of it lies past that edge, so a
cut-off chip or tab reads as "scroll for more". It ignores taps.

### `PageHeader`
The top bar of every main page: optional icon, title with an optional ` · count`
(or a `titleWidget`), then `actions`, an optional search icon and an optional
more icon (no page passes the last two now). The shell passes its existing action widgets in `actions`, and
`titleSpacing: 0` on a phone, where four buttons leave the title little room. It wraps
one `AppBar`, so a page never builds a second top bar. A page with the main bar
or rail sets no search icon: Search is one of the main places.

### Main places
`PrimaryNavigationBar` (phone) and `PrimaryNavigationRail` (large window) have
four places: Journal, Library, Search, More. The Journal is today's live page
with the older days as rows under it (`JournalHeading`, `JournalFeed`), at most
820 wide. A stored or old place number goes through `placeOf`. Frames:
`main_journal`, `main_journal_wide`.

Four places, so each action has one home:

| Action | Where | Frame |
|---|---|---|
| Belongs to the whole vault | More: Incoming with the number of questions that wait, Share with someone, Help, a divider, Graph, the entries of extensions, Your year, a divider, Boxes, Settings. At most 640 wide | `main_more_sheet` |
| Belongs to the open page | The page's app bar: a star for favorites, then ⋮ (`AppIcons.overflowVertical`, "Page actions") with Linked pages, Send this page as PDF and the rest, Delete page… last | `note_page_menu` |
| Asks the person something, or tells what the app did by itself or remembers | Incoming, in one of its three parts: Asks you, Did by itself, Remembers. Never a menu entry or a settings page of its own; the Journal's dock says first, in words, how many questions wait (`TodayDock.incomingFirst`); a question says in plain words what will change and shows no page code; what is done without asking adds its rows with `didByItself` | `incoming_asks`, `incoming_did`, `incoming_remembers` |
| Makes something new | New in the Library: New page, New person or place, New document | `library_new_menu` |

Under 600 dp the title comes first: "Add a line with the time" and favorites
move into the ⋮, and a long page shows Undo or Redo in the bar only while it can
do something, one at a time: with both usable Redo is in the ⋮, and so is
Processing while one of them shows. The Journal keeps favorites in
its ⋮ at any width. A page's own title in an app bar is a `BarTitle`: a long one
takes a second line, at the same size, before it is cut; only a word wider than
the bar's room makes it smaller, so no word breaks. Every entry is listed in
`packages/anthorum_ui/lib/surfaces.dart` with a budget for its place.

### One word for each thing

The app uses one name for each thing, on every screen and in the handbook (owner, 25 December 2026):

| The app says | Not |
|---|---|
| Page | Note |
| Add to page | Add to note, Magic |
| Sync | Devices and backup, Devices and sync |
| Extension | Module |
| Line (between two cards of a whiteboard) | Arrow, Edge, Link |
| Group (of pages on the graph) | Cluster, Community |
| Board for columns of tasks, Whiteboard for a drawing | Board for both |
| Box | Vault, Folder |

Only shown texts follow the list. File names, keys and formats keep theirs: the
kind is still `note`, its files are in `notes/` and a whiteboard is a
`.board.json` file. A real folder on the disk is still a folder, and a link
between pages is still a link. A *draft note* in a chapter and the *Note* block
keep their names: they are not pages. Logseq and Obsidian call theirs a vault, so
bringing one in is still *Import vault*.

`python3 tool/glossary.py --check` (CI) fails on a text in `lib/` that uses one
of the old words. `tool/glossary.json` holds the few places where the word means
something else.

### Every way in is on the list

`dart run tool/screen_lists.dart` reads the menu entries, settings rows, switches, blocks of
a page and pushed pages from the code in `lib/` and writes `design/surface_map.json`:
which surface each belongs to. A new entry or page fails `test/design/screen_lists_test.dart`
until the code says its owner:

- a new feature: add it to `enum Surface` in `packages/anthorum_ui/lib/surfaces.dart` and draw the entry with its `label`;
- more of a feature that is there: write `// Surface: moreShare` on the line above the entry, the list it is in, the push or the page's class. A file that belongs to one surface as a whole says it once, before its first import; the files where a feature gets its way in (More, the page menu, the add buttons, Settings, the views of a board, the block palette: `doors` in `tool/screen_lists.dart`) may not;
- a feature has one name: the entry shows the `label` of its surface. The
  handbook's table "Where everything is" is made from the same list; when the
  test says that it is old, paste the table the test prints.

The test reads fixed names. A plain button, and a menu whose names all come from
data, are not seen; the page they open is.

## Adding something new

1. Look for an existing component first.
2. Build it from tokens; add a token only for a value used in three or more
   places.
3. Put it in `lib/ds/`, export it from `ds.dart`, give it a doc comment
   that says when to use it and when not to, and add a test.
4. Add a section here.
