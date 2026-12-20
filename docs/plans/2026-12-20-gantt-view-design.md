# Gantt view of a board (design, 2026-12-20)

Status: built (GR.5, owner 2026-12-20: ship it with the sync fix release). Code: `lib/widgets/gantt_view.dart`, hosted by `EntityBoard(gantt: true)` from the board's view switch. Open questions were answered with the suggested defaults.
Research behind it: `docs/research-gantt-roadmap-tools.md`.

## What it is

A third view of the same board: **Kanban | Gantt | Whiteboard** in the board's app-bar switch (icon only, `view_timeline`). It reads the project's tasks exactly as the Kanban does (`EntityBoard` in `lib/widgets/unified_board.dart`), so nothing new is stored except an optional baseline.

## Data mapping (no new format)

| Gantt | Task field (`#tylog.task(...)`, `TaskRef`) |
|---|---|
| Bar start | `scheduled` |
| Bar end | `due` |
| Milestone (diamond) | only `due`, or tag `milestone` |
| No dates | Unscheduled tray |
| Arrow | `dependencies` (ids of tasks it waits for) |
| Bar colour | Kanban column (`status`): Todo outline, Doing primary, Done muted with a check |
| Thin line inside the bar | `clocked` time (real work) |
| Row group | Kanban column by default; tag or assignee as options |

A task with `scheduled` but no `due` is drawn one day long. Dates without a time are whole days.

## Behaviour

- Tap a bar: the same task sheet as a Kanban card.
- Drag a bar: moves both dates; drag an end: changes one. Writes the note through `mutateNote`, snackbar with Undo.
- Followers (tasks that list it in `dependencies`) move with it, keeping their gap; done tasks never move (question 2).
- Drag a task from the tray onto a day: `scheduled` = that day, `due` = +2 days.
- Today line; weekends shaded at week zoom.
- Zoom: a Week / Month / Quarter menu button at the end of the chip row (a segmented control does not fit a phone next to the Late chip). Phone (under 720 wide) opens on Week, wider screens on Month, scrolled so a little of the past stays in view.
- Late chip: only tasks past their due date and not done.
- GitHub-backed boards are read-only here as in the Kanban (GitHub issues have no start date).

## Layout

- **Phone** (under 720 wide): no name column. Each row is the bar with the task name inside (bars 96 px or wider) or after it; the timeline scrolls sideways; the date header follows it; column headers stay at the left edge. Tray is a collapsed row at the bottom ("4 tasks without dates"); open it to drag a task onto a day (it gets 3 days) or tap it to edit.
- **Desktop**: a 240 px name column pinned left, timeline right, arrows drawn.
- Compact rule: zoom and group sit at the end of the chip row, never on a row of their own.

## Roadmap level

The same widget on a list of projects: each row is a project note (bar from its `start` to `target` property, or from its earliest to latest task), with its milestones as diamonds. This is the roadmap the owner follows (`docs/ROADMAP.md` until the app can show it).

## Print

`tylog-diagram` gets a `gantt` shape later, so the roadmap compiles into a PDF (one A4 landscape page per quarter).

## Concept frames

`design/figcraft/specs/gantt_board_{light,dark}.json` (phone) and `gantt_board_desktop_{light,dark}.json`, covered by `test/design/gantt_frames_test.dart` (frames UnifiedBoard in the screen inventory). Behaviour tests: `test/gantt_view_test.dart`, `test/gantt_board_test.dart`.

## Questions for the owner (suggested answers)

1. Start = `scheduled`, end = `due`? Suggested: yes.
2. Dragging a task also moves the tasks that wait for it? Suggested: yes, with Undo; done tasks stay.
3. Rows grouped by Kanban column? Suggested: yes; tag and assignee as options.
4. Build the roadmap level (projects as bars) in the same step? Suggested: yes, it is the reason for the feature.
5. Core or extension? Suggested: core view of boards (no extra data, small code).
