# Slicing a family tree: how others do it (2026-12-22, RC.80)

Read from documentation and module source, not tried by hand. No code was copied.

| | People as a list | Slice | Group | Saved | Shown in the tree |
|---|---|---|---|---|---|
| [Gramps Web](https://www.grampsweb.org/user-guide/lists/) (AGPL) | table, choice of columns | ready filters, rule builder, a query language; active filters as chips | not described | filters, in one browser only | not described |
| [webtrees](https://codeclimate.com/github/fisharebest/webtrees/app/Module/IndividualListModule.php/source) (GPL) | table | first letter, surname, given name, married names | by surname, spellings joined | no | separate charts |
| Anthorum before | no list | side, surname, unsure, birth years | no | no | the others fade |
| Anthorum now | table, cards or board | any column, words, missing facts | generation, side, surname, decade | in the vault, so on every device | the others fade |

**Taken:** a table with chips for what is missing (no birth year, no parents), which is where a family researcher works next; surnames joined across spellings (we had it); saved filters.

**Different:** saved views are a file in the vault, not a browser setting. The slice stays on when going back to the tree.

**Left out:** a query language and a rule builder with OR and NOT (the tables' own filters are enough so far); editing people in the table (they are edited on their pages).
