# A total audit: every file read, and proof of it

`tool/explore.sh --audit` keeps the list of what was read, so that nobody has to count by hand.

| Step | Command |
|---|---|
| Make the list | `tool/explore.sh --audit start NAME [--lines 8500]` |
| Facts for one reader | `tool/explore.sh --audit slice NAME 12` |
| Mark files as read | `tool/explore.sh --audit read NAME 12 PATH...`, or `--all` for the whole slice |
| How far are we | `tool/explore.sh --audit status NAME [--all]` |
| Paths in documents that lead nowhere | `tool/explore.sh --audit paths [FOLDER...]` |
| What became of the findings | `tool/explore.sh --audit findings LEDGER.tsv [RESULTS-FOLDER] [--all]` |

`start` lists every tracked file once and cuts the list into slices: one kind of file, neighbouring paths, about 8,500 lines. The kinds are read in this order: code, tests, docs, design, data, generated.

`slice` prints one line per file:

| Column | Meaning |
|---|---|
| users | files that use it, in app / tools / tests. Parts and libraries that only export are looked through. `entry` is started by itself, `nobody` has no user |
| tests that reach it | how many test files import it, directly or not, then up to three that name something in it |
| dead | declarations that nothing, or only tests, use. `?` means it may still be needed |
| cycles | its import cycle and its imports against the layers |
| last change | day of the last commit; `unknown` in a shallow clone |
| feature | its feature in `design/features.json` |

These are hints made from names, not from types. Check a "nobody" before you remove something.

`status` says 100% only when every file is read. A file that changed after it was read counts as unread again. New files and files that are gone are listed apart.

Readers can work at the same time: each slice has its own file of marks. The state is in `.anthorum-explore/audits/`, outside git. For readers on several machines, set `ANTHORUM_AUDITS` to a folder they share. Keep findings out of this repository too: they can name faults that are still open.

`paths` reads the code spans, links and imports of Markdown and Typst files. Records of a day (a date in the name, plans, changelogs) are left out: their paths were right then. Links between website pages are followed as Hugo does; an example name of one letter (`a.mp3`) and a package a vault brings itself do not count.

`findings` needs a table with the columns `id`, `path` and `task` (or `lane`) and a folder with one `<task>.tsv` per task: an id, a tab, what became of it (`fixed PR n`, `gone already`, `not a fault: why`, `moved to <task>`, `needs a device`). It counts them by task and lists what is not closed. Both stay outside this repository.

## The feature list

`design/features.json` is the one list of features. Each code file belongs to one of them: the longest entry of `files` that fits it counts, and a folder ends in `/`. Parts that carry the others are in the group `shared`.

`tool/explore.sh --audit features` prints all of them, `--audit features openlabtwin` everything of one: files, surfaces, screens, settings keys, vault paths, workers, guides and tests. A name, an id or an extension will do. Tests, settings keys and vault paths are read from the code, so they are not in the list.

A new code file outside the folders listed there says its place in a comment in its first 20 lines, `Feature: <id>` (a file with a `// Surface:` for the whole file needs none), and `dart run tool/screen_lists.dart` adds it to `files` and drops files that are gone. `python3 tool/pr_notes.py --base origin/main`, which CI runs on each pull request, names the ones without. A new surface needs one too (`packages/anthorum_core/test/graph/features_test.dart`).
