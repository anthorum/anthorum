# A total audit: every file read, and proof of it

`tool/explore.sh --audit` keeps the list of what was read, so that nobody has to count by hand.

| Step | Command |
|---|---|
| Make the list | `tool/explore.sh --audit start NAME [--lines 8500]` |
| Facts for one reader | `tool/explore.sh --audit slice NAME 12` |
| Mark files as read | `tool/explore.sh --audit read NAME 12 PATH...`, or `--all` for the whole slice |
| How far are we | `tool/explore.sh --audit status NAME [--all]` |

`start` lists every tracked file once and cuts the list into slices: one kind of file, neighbouring paths, about 8,500 lines. The kinds are read in this order: code, tests, docs, design, data, generated.

`slice` prints one line per file:

| Column | Meaning |
|---|---|
| users | files that use it, in app / tools / tests. Parts and libraries that only export are looked through. `entry` is started by itself, `nobody` has no user |
| tests that reach it | how many test files import it, directly or not, then up to three that name something in it |
| dead | declarations that nothing, or only tests, use. `?` means it may still be needed |
| cycles | its import cycle and its imports against the layers |
| last change | day of the last commit; `unknown` in a shallow clone |

These are hints made from names, not from types. Check a "nobody" before you remove something.

`status` says 100% only when every file is read. A file that changed after it was read counts as unread again. New files and files that are gone are listed apart.

Readers can work at the same time: each slice has its own file of marks. The state is in `.anthorum-explore/audits/`, outside git. For readers on several machines, set `ANTHORUM_AUDITS` to a folder they share. Keep findings out of this repository too: they can name faults that are still open.
