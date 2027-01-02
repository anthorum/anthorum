---
# Generated from packages/anthorum_core/lib/src/command_docs.dart. Do not edit; run `dart run tool/command_docs.dart` in packages/anthorum_core.
title: Commands
description: "Every command of the anthorum command-line tool."
---

Every command of `anthorum`, the command-line tool, as `anthorum --help` shows it. The tool was called `tylog`. `anthorum --version` says which app version it belongs to.

## Vault

### init

```text
anthorum init [vault=.]
```

Creates a vault in the folder, or brings its managed files up to date.

### index

```text
anthorum index [vault=.] [--force]
```

Scans the notes, writes the index and search data, and publishes them for your other devices; `--force` reads every note again.

### cluster

```text
anthorum cluster <vault>
```

Groups related notes and writes proposals; it does work only once a day after 03:00 or when a run was requested, so it can be scheduled often.

### cluster-diff

```text
anthorum cluster-diff --vault <dir> --from YYYY-MM-DD --to YYYY-MM-DD
```

Says how the groups of notes changed between two saved days.

### rename-helper

```text
anthorum rename-helper <vault> [--to tylog|anthorum] [--backup <dir>]
```

Counts the notes that call the Typst helper by its old name `tylog`, or with `--backup` renames it to `anthorum` in all of them, after copying each original to the backup folder.

`--to tylog` renames it back.

Quit the app first. Every device needs 0.49.1 or later: older ones cannot read the renamed notes. The vault's [format number](vault-format.md#format-number) becomes 2.

### project-move

```text
anthorum project-move <vault> <project> <own-vault> [--also PATH]… [--without PATH]… [--copy | --back] [--write]
```

Moves a project or trip (its id, path or title) with its pages, boards and files into a new vault, or with `--copy` leaves the original too. Without `--write` it only lists what goes, what stays and why.

`--also` and `--without` add or leave out one page or board. `--back` puts everything back, with what was changed since; the other vault stays for you to delete.

Quit the app first. How it works: [A project in its own vault](project-vaults.md).

### clean-legacy

```text
anthorum clean-legacy [--apply]
```

Lists the old TyLog files outside the vault, or with `--apply` moves them into the app folders; notes are never touched.

### import-contacts

```text
anthorum import-contacts --vault <dir> --file <contacts.vcf|contacts.csv> [--write]
```

Makes person notes from a contacts file without changing existing files; without `--write` it only counts them.

## Notes

### add-note

```text
anthorum add-note <vault> <file.typ|file.md> [--id ID] [--title T]
```

Makes a page from a Typst or Markdown file and prints its path and id; the file stays as it is.

A Typst file with a note header keeps it. Pictures beside the file are not copied.

To link the page from a day: `anthorum call <vault> daily_append '{"date": "2026-11-05", "text": "Read", "link": "ID"}'`.

### rename-page

```text
anthorum rename-page <vault> <page> <new title> [--later]
```

Asks the app that has the vault open to give a page a new title; the page keeps its id and its links follow. `<page>` is an id, a vault path or a title.

Without an open app nothing changes; with `--later` the app does it when it next opens the vault. When it can't, the next `rename-page` or `join-pages` on that vault says why. Exit code 75: the app is still working on it.

### join-pages

```text
anthorum join-pages <vault> <page to keep> <page to remove> [--later]
```

Asks the open app to join two pages: the text of the second moves to the first, and its links then open the first. Both pages are copied to the app's backup folder before.

`--later` as for `rename-page`.

### show

```text
anthorum show <file.typ | note id | title> [--vault DIR] [--width N] [--plain | --color]
```

Prints a note in the terminal (pipe to `less -R` for paging).

### export

```text
anthorum export <file.typ> [output.pdf]
```

Compiles a note to PDF with the installed `typst` program.

### tasks

```text
anthorum tasks <vault> [words] [--status S] [--parent ID] [--where field:op:value]… [--board B] [--view NAME] [--sort due,-priority] [--columns a,b] [--limit N] [--cursor C] [--json]
```

Lists tasks with the filters of the app's boards, 25 at a time.

Fields for `--where`: `status`, `parent`, `priority`, `scheduled`, `due`, `tags`, `assignees`, `text` or an own field.

Ops: `equals`, `anyOf` (`tags:anyOf:a,b`), `contains`, `isEmpty`, `isNotEmpty`, `before`, `after`, `on`, `withinDays`, `gt`, `gte`, `lt`, `lte`, `isTrue`, `isFalse`.

### task

```text
anthorum task <vault> <task id> [--status S] [--clock] [--left TEXT] [--scheduled DAY] [--due DAY] [--priority P] [--parent ID] [--person ID]… [--field name=value]… [--note ID]
```

Changes one task; `none` clears a day, the parent, the people or what is left.

`--left` says what remains of a task that is built already, for example a try on a phone. A task that is done has nothing left.

Your running clock stays as it is; `--clock` with status `doing` starts the clock of this task and stops the one that runs.

### loans

```text
anthorum loans <vault> [--from YYYY-MM-DD] [--to YYYY-MM-DD] [--csv out] [--jsonl out]
```

Prints how often and how long each piece of equipment was lent.

`--jsonl` exports every loan task; `--from`/`--to` affect totals only.

## Sharing

### share-build

```text
anthorum share-build <vault> <share-id> <out.anthorumshare> [--owner NAME] [--recipient age1…]… [--passphrase P|-] [--dry-run]
```

Builds a share file from a share record of the vault; `--dry-run` lists what would go in. `--passphrase -` reads it from standard input. A share without a password refuses both ways to lock.

### share-open

```text
anthorum share-open <file.anthorumshare> <space-dir> [--identity FILE] [--passphrase P|-]
```

Opens a share file into a shared-space folder; files you changed there are kept.

### review-build

```text
anthorum review-build <space-dir> <out.anthorumreview> <reviewer name> <reviewer-id>
```

Packs your review notes from a shared space to send to the owner.

### review-open

```text
anthorum review-open <file.anthorumreview> <vault>
```

Adds a reviewer's notes to the owner's vault under `notes/reviews/`.

### group-sync-build

```text
anthorum group-sync-build <space-dir> <member-id> <out.anthorumsync>
```

Packs a member's edits in a group space.

### group-sync-open

```text
anthorum group-sync-open <file.anthorumsync> <space-dir>
```

Applies those edits to a group space; where both sides edited, both copies are kept.

## Graph and memory

### graph

```text
anthorum graph check <vault> [--json]
anthorum graph claims <vault> [--about <id>] [--relation <r>] [--limit <n>] [--json]
anthorum graph export <vault> [--format mermaid|graphml] [--about <id>] [--depth 1|2] [--unsure] [--out <file>]
```

`check` checks the claim files in `_system/derived/graph@1` and `_system/graph/model`; exit 1 on errors.

`claims` lists the notes' own claims (from the saved index) and the claim files; reads only.

`export` writes the same claims as a Mermaid or GraphML graph.

### explore

```text
anthorum explore <vault> <what> [--depth 1|2] [--relation <r>] [--budget <tokens>] [--checkout <dir>]
anthorum explore <vault> <what> --to <other> | --near [--budget <tokens>]
```

Shows a note, repository, file or declaration with its claims grouped by relation; reads only.

`--to` shows how two of them connect, step by step; a busy tag or page counts as a detour.

`--near` lists what shares the most with it and is not linked to it, pages with their open tasks and last change.

`--checkout` names a folder with the code of a mapped repository; the working directory counts by itself.

### facts

```text
anthorum facts <vault> [--status proposed|edited|accepted|retracted|superseded|all]
anthorum facts <vault> add "<statement>" [--reason R] [--cite owner/name:path[#decl] | --cite note:ID]... [--source S] [--from YYYY-MM-DD] [--until YYYY-MM-DD]
anthorum facts <vault> propose "<statement>" --cite C... --source S [--reason R] [--said WORDS] [--agent A] [--from D] [--until D]
anthorum facts <vault> accept|retract|supersede <fact-id> [--by <new-fact-id>]
anthorum facts <vault> export <folder> --repo owner/name
anthorum facts <vault> import <folder>
```

Without an action it lists decisions, by default the proposed ones.

`add` saves your own decision, accepted at once.

`propose` makes a proposal for the user to decide (as MCP remember); refused without a source, with an unknown citation, a duplicate, or 20 waiting. `--said` keeps the exact words of the person, shown on the card in Incoming.

`accept`, `retract` and `supersede` decide on one fact.

`--status held` lists the ones held back because their paragraph changed or is gone; `accept` then says that the decision still holds and ties it to the paragraph as it is now.

`export` copies the accepted decisions about a repository, never private ones.

`import` brings the proposals waiting in that folder into Incoming.

### proposals

```text
anthorum proposals <vault>
anthorum proposals <vault> accept|reject <id>
anthorum proposals <vault> mode propose|direct [--allow save_conversation,owner:NAME | --allow none]
```

Lists the changes to notes that agents suggest and that wait for you, also shown in Incoming.

`accept` writes one into its note; `reject` leaves the note as it is.

`mode propose` makes the write tools of agents suggest only. `--allow` names who may still write: the work log (`save_conversation`, allowed at first) or the owner of records, such as a bot.

### corrections

```text
anthorum corrections check|clean <vault> [--json]
```

Lists what still rests on text you corrected or deleted: decisions held back, and files that still name a deleted note or hold a paragraph of it. Exit code 1 when such a file is in use.

Earlier versions and logs are counted on their own line: they are kept so that a deletion can be undone, and no agent tool reads them.

`clean` first removes the suggestions made from deleted notes.

### recall

```text
anthorum recall <vault> [query] [--repo owner/name] [--budget CHARS] [--as-of YYYY-MM-DD]
```

Prints the accepted decisions and notes that match the words, the same answer as MCP recall.

### repo-map

```text
anthorum repo-map <dir> [--repo owner/name] [--commit SHA] [--out map.json] [--area A] [--budget CHARS]
```

Maps the source files of a folder and prints an overview; `--out` saves the map.

### dead-code

```text
anthorum dead-code <dir> [--under PATH]... [--entry PATH]... [--json] [--limit N]
```

Lists declarations and files of a checkout that nothing uses, or only tests use; reads only.

A script counts as unused when no settings file, workflow, Makefile or running code names it. Data tables and test fixtures are counted apart.

Matching is by name: an entry marked unsure has a reason it may still be needed.

### audit

```text
anthorum audit <dir> <state-dir> start <name> [--lines N]
anthorum audit <dir> <state-dir> slice <name> <N> [--cycles FILE]
anthorum audit <dir> <state-dir> read <name> <N> <path>...|--all
anthorum audit <dir> <state-dir> status <name> [--all]
anthorum audit <dir> <state-dir> features [<name>]
anthorum audit <dir> <state-dir> paths [<path>...]
anthorum audit <dir> <state-dir> findings <ledger.tsv> [<results-dir>] [--all]
```

Keeps the coverage list of a total audit: every tracked file of a checkout once, cut into slices. Writes only in the state folder.

`slice` prints what the repo map knows of each file: who uses it, which tests reach it, dead code, the last change. `read` marks files as read. `status` counts them and names what is unread, or changed after it was read.

`features` lists the features of design/features.json, or all that belongs to one: files, screens, settings, guides and tests.

### disk-space

```text
anthorum disk-space <dir> [--limit N] [--json]
```

Shows what fills a folder, and which parts are trash, caches or build files. It deletes nothing. `--json` prints the whole tree.

### recap

```text
anthorum recap <vault> [--year YYYY]
```

Prints your year in numbers as JSON: words, days, longest streak, tasks done and so on. It is counted on this computer from the saved index and the pages; nothing is written or sent.

### session-log

```text
anthorum session-log <vault> --repo <dir> --transcript <file.jsonl> [--project ID | --project-title T] [--agent A] [--date YYYY-MM-DD]
```

Logs a coding session's commits and pull requests to the vault when the agent did not log the session itself.

### export-domain

```text
anthorum export-domain --vault <dir> --id <domain|core> --out <dir> [--class <kind>]
```

Writes one field of the ontology as files: its items, your decisions about them and a Turtle file.

## Packs

### pack-build

```text
anthorum pack-build --vault <dir> --spec <file.json> --out <file.anthorumpack> [--dry-run]
```

Builds a pack from the notes that the spec file selects; `--dry-run` lists them instead of writing.

### pack-validate

```text
anthorum pack-validate <file.anthorumpack>
```

Checks a pack's manifest, hashes, paths and imports.

### pack-vault

```text
anthorum pack-vault <folder> <id> <name> <version> <out.anthorumpack> [--requires-app ">=x.y.z"] [--description text]
```

Builds a vault pack, a pack that is a whole vault, from a folder; dotfiles are left out.

### ai-pack

```text
anthorum ai-pack <vault> <id> <name> <out.anthorumpack> [--connections a,b] [--tasks screenshots,transcribe] [--version V]
```

Shares AI settings (server addresses and task routing, never keys) as a pack.

## Checks

### learn-report

```text
anthorum learn-report <vault> [--json] [--weeks N]
```

Reads weekly learning and repair counts, answers per repair check and dismissals in Incoming per source.

### doctor

```text
anthorum doctor [vault=.]
```

Reads every note again and lists problems; exit 1 on errors.

### vault-health

```text
anthorum vault-health <vault>
```

One look of the repair engine (`heal`): lists the automatic repairs that wait and the cards. Pages stay as they are; what only a person can mend becomes a card in Incoming.

### heal

```text
anthorum heal <vault> [--only D] [--json OUT | --apply] | --claim | --undo ID
```

Finds problems it can fix, such as broken links and Markdown on daily pages, and only counts them unless `--apply` is given.

`--claim` makes this computer the one that heals, like Repair pages automatically in Incoming; `--undo` takes one fix back.

### dedupe

```text
anthorum dedupe <vault> [--apply]
```

Finds notes that share an ID and, with `--apply`, merges, removes or renumbers the copies. Quit the app first; each changed page is copied to the app's backup folder. Copies it cannot merge are listed and keep their ID.

### migrate-mentions

```text
anthorum migrate-mentions <vault> [--apply]
```

Moves links and tags out of the old generated Mentions block into the text and header; a dry run without `--apply`, which needs the app closed and copies each page to the app's backup folder.

### repair-merges

```text
anthorum repair-merges <vault> [--apply] [--only PATH]
```

Repairs pages damaged by an old bulk merge, with a backup; a dry run without `--apply`.

### eval-links

```text
anthorum eval-links --vault <dir> --gold <file.jsonl> [--ontology] [--per-source] [--ledger-before YYYY-MM-DD]
anthorum eval-links --vault <dir> --sample N --out <file.jsonl> [--ambiguous]
anthorum eval-links --vault <dir> --gold <file.jsonl> --ask --out <file.jsonl> [--ledger-before YYYY-MM-DD]
```

Measures link suggestions against a file of right answers, or with `--sample` writes mentions to label. `--ask` keeps only the mentions whose answer can show whether learning helps.

### slm-readiness

```text
anthorum slm-readiness --vault <dir>
```

Shows for each class how much decision data there is for training a small model, and what is missing.

## Editors

### mcp

```text
anthorum mcp <vault>
anthorum mcp <vault> --new-key
anthorum mcp <vault> --http --public-url <https address> [--port N]
anthorum mcp <vault> --http --funnel [--port N]
```

Runs the MCP server for agents on standard input and output.

`--http`: the same for chats on the web, by the rules of the [online door](mcp.md#online-door). It listens on this computer only.

`--funnel`: also opens the tunnel to the door, with Tailscale Funnel, until standard input closes. It prints one JSON object a line.

`--new-key`: makes the key of that door, shows it once and ends every sign-in.

### call

```text
anthorum call <vault> <tool> ['{json arguments}']
```

Runs one MCP tool once (for scripts and the Anthorum agent skill); without a tool, lists them.

### lsp

```text
anthorum lsp [--stdio] [--syntax-only] [--offline]
```

Language server for editors: note links, backlinks, hover, dead links.

`--syntax-only` never compiles, to save memory.

`--offline`: Typst packages only from the vault's `_system/packages` and local package folders, never downloaded.

### preview

```text
anthorum preview <file.typ> [--port N] [--no-open] [--offline]
```

Live preview in the browser; a click prints the source position.

`--offline`: Typst packages only from the vault's `_system/packages` and local package folders, never downloaded.
