# One list system for all content: what others do and what we built (2026-12-22)

Owner, 22 Dec 2026: the same table, cards, picture, slice and sort for screenshots and audio, and "same rules for information, flow and behaviour in all app" (RC.82).

Sources are the products' own documentation pages, read on 22 Dec 2026, not their code. No code was copied.

## What others do

| Tool | Views | Filter, sort, group | On a phone |
|---|---|---|---|
| [Obsidian Bases](https://obsidian.md/help/bases/views) | table, cards, list, Kanban, map | filters for all views or for one; sort and group per view | results, sort, group and properties move into one Display menu |
| [Anytype](https://doc.anytype.io/anytype/organize/views) | views on types, queries and collections; cover and card size | per view | not every view is available |
| [Logseq DB](https://raw.githubusercontent.com/logseq/docs/master/db-version.md) | table, list, gallery for pages, tags, assets, tasks and queries | several saved views; AND/OR filters | not stated |
| [AFFiNE](https://www.mintlify.com/toeverything/AFFiNE/features/database) | table, Kanban, gallery | filters saved per view; groups as sections | not stated |

## What we took

- One view system for every kind of content, as in Logseq DB (assets and tasks too).
- Sort, group and columns in one place on a phone, as in Obsidian Bases: "Filter and group". One row of controls above the list.
- Several saved views per list; groups as sections.

## What we left

- Card size and cover settings (Anytype): each kind has one good card.
- Filters shared by all views of a list (Obsidian): a saved view holds all of its own settings, which is easier to understand.
- Kanban and map for every list: boards and maps have their own pages.

## Gaps this closes

- Screenshots, audio and articles had no table, no grouping by field and no saved views.
- Six lists had six sets of chips, menus and hold actions.
- Tasks inside notes and app-owned files get the same views as pages; saved views are plain files in the vault and sync.

## How it is built

`ContentList` turns any list of items into rows for the table that boards, databases and the family tree already use. A new kind of content gives its fields, chips, opening view and actions. The rule is in [`docs/design-system.md`](../design-system.md).

## Left out for now

The Boards tab (a short list of boards) and the calendar keep their own look. Screenshots cannot be found by their raw file name.
