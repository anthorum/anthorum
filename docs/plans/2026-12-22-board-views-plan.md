# Boards as one system: filter, group, levels, table, own fields (2026-12-22)

Asked by the owner on 2026-12-22: see a board such as the roadmap as a table, slice and filter it, add columns for grouping and priority, and give the Gantt chart parent and child levels (milestone, phase, wave, task). The master copy of this plan is the vault note `20261222-board-views-plan`.

## The idea

A board is one list of tasks. Kanban, Gantt and Table are three ways to draw that list, and one saved filter, sort and group applies to all of them. Nothing is stored twice: a task stays one `#tylog.task(...)` in a note.

| Part | Where it lives |
|---|---|
| Task and its fields | the note (`TaskRef`): text, status, priority, start, due, tags, people |
| Parent | the task's property `parent` = the parent task's id |
| Own fields | the task's `properties`, listed for the board in its board file |
| Filter, sort, group | this device, per board (phone and Mac can look at different slices) |
| Named views, columns shown | the board file, so they sync (step 3) |

The engine is the one tables already use (`queryRows`, `groupRows`, the Display sheet). `taskTable` turns tasks into its rows.

## What other tools do

| Tool | What we take | What we leave |
|---|---|---|
| [GitHub Projects](https://docs.github.com/en/issues/planning-and-tracking-with-projects/customizing-views-in-your-project/customizing-the-table-layout) | Dragging a row into a group sets that field. [Hierarchy view](https://github.blog/changelog/2026-01-15-hierarchy-view-now-available-in-github-projects/): fold levels, filter without losing them | A separate slice panel: too wide for a phone |
| [Linear](https://linear.app/docs/display-options) | One short sheet with group, order and sub-task switch | Fixed set of fields |
| [Notion views](https://www.notion.com/en-gb/help/views-filters-and-sorts) and [sub-items](https://www.notion.com/en-gb/help/tasks-and-dependencies) | Sub-items folded in table and timeline, shown on the parent's card in a board; "parents only" | A separate filter for every view: the same slice has to be set up three times |
| [Smartsheet](https://help.smartsheet.com/articles/765753-parent-rollup-functionality) and [ClickUp](https://help.clickup.com/hc/en-us/articles/34108351520407-Sync-dates-with-subtasks) | A parent runs from its first child's start to its last child's end; typing own dates on the parent switches that off (ClickUp) | Locked parent dates (Smartsheet) |
| [Obsidian Bases](https://forum.obsidian.md/t/bases-support-for-tasks/103074) | Nothing: Bases sees notes, not the tasks inside them. This is where Anthorum can be better | |

## Steps

1. **RC.69 Filter and group (built).** One button in the board's app bar opens "Filter and group": words, any field, sort, group. Active filters are chips in the one existing row; each chip has its own remove button. A task's parent is its `parent` property, or a tag that is another task's id, so the roadmap groups by goal without any change to the note. The whiteboard shows pages, not tasks, so it has no filter.
2. **RC.71 Levels (built).** Any depth; milestone, phase and wave are only names, a level is where the task sits. Gantt: child rows indented and foldable; a parent takes each date it lacks from what is below it (first start, last due) and shows `3/8`; its own dates win, and a red line marks a child that ends later. Moving a parent moves its children, with one Undo. A filter keeps the parents of what it finds, in grey. Kanban: the card shows its parent and `3/8`. The opened task gets a Parent field. A loop (A under B under A) is cut and shown as no parent. Parents start folded; a chosen grouping replaces the levels; a task without dates under a parent has a row of its own instead of a place in the tray. Moving a task also pushes what waits for its parent, when the parent now ends later.
3. **RC.68 Table (built).** A fourth view on the same grid as people and articles, levels foldable, folds shared with Gantt. Status, priority, start, due and parent are edited in the cell; the name, tags and people open the task. On a phone the view switch is one menu button, because four icons do not fit next to the title. Named views are step 5.
4. **RC.70 Own fields (built).** The + after the last column adds a field: text, number, date, checkbox or choice. The board file lists the fields (`fields`), the task keeps the value in `properties`, so removing a field loses nothing. It is edited in the table and in the opened task, and filtered, sorted and grouped like the built-in ones.
5. **RC.72 Named views (built).** "Save as view" in the Filter and group sheet keeps the filter, sort, group, search words and board view under a name in the board file (`views`), so they sync. They are chips in the same sheet; saving under the same name replaces a view.

GR.6 (projects as bars) uses the same rows as step 2, so it follows it.

## Checks

- 300 tasks on the phone open and filter without a visible wait (real roadmap, phone check).
- The roadmap grouped by Parent shows G1 to G10 as headings, in board order.
- A filter set in Kanban still holds in Gantt and after the board is opened again.
