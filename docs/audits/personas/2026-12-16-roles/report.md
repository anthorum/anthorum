# Persona role round, P30, 2026-12-16: checked against the code

Source: the PC's `persona-night\2026-12-16-roles` (1 round, 6 persona/font runs, 1,426 raw
findings, Qwen 4 triage) and `2026-12-16-explorer`. Each top finding was checked in the code
before any fix.

| Finding (Qwen 4) | Verdict | What changed |
|---|---|---|
| Tree lines read raw ids ("Link from u:paul-moreau+rosa-moreau to …:bar") | Real: N-010 named cards, but corner points have no title | A line to a corner point reads "Line to <person>"; a line between two corner points has no screen-reader node (`whiteboard.dart` `edgeLabel`) |
| Floating New covers the last row | Real in Calendar (no bottom space) and Tasks/Audio (64 dp, New needs 88) | One `kFabClearance` (88 dp) for every Library list |
| Sync state is only a struck-out cloud | Real for "no sync set up": reads as an error, the name is a state only | Header icon `AppIcons.savedHere` (offline pin); name "Only on this device. Set up sync" |
| Back while typing can lose text | Not seen, but Back relied on the 400 ms autosave debounce | Back saves a dirty note at once |
| Export fails with a raw dlopen error | Test build: the P30 APK had no `libtypst_flutter.so`. The app then offered Typst help for it | An engine-missing error shows a plain message, no Typst help; the P30 build needs the native library |
| "Generations up/down" 3-6 dp wide | False: 48 dp since PR 202; the row scrolls, the dump measured the clipped part | none |
| Tab bar clips the last tabs at 360 dp | False: the tabs scroll and fade at the edge (N-007) | none |
| No undo when deleting a line or task | False: no delete action outside the editor, which has Undo; Done toggles back | none |
| Icon-only controls have no names | False: every one named has a tooltip (the name a screen reader reads) | none |
| "Save search" overlaps the search field | False: Clear and Save are 48 dp suffix buttons inside the field, side by side | none |
| Article text has no reading settings (mama_03) | Fixed in PR 220 | none |
| Dark theme not honoured (sev 4) | Not checked here: the P30 ran in light mode; dark frames exist for every screen | none |
