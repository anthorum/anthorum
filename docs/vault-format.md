# Anthorum vault format

**Contract version: 1**

**Status: current**

**Last reviewed: 2026-12-25** (selected sections)

This document defines the portable, on-disk contract for an Anthorum vault. It is
the reference for external article producers, bots, importers, and other
programs that read or write vault files. The app implementation remains the
compatibility authority; this document does not promise that every app build
supports every optional field described here.

Contract version 1 describes the current format. It is not the vault marker
version stored in `.anthorum/settings.json`, nor the private cache/index schema
version. A producer should preserve fields it does not understand and must not
infer that an absent optional field means an empty value.

## Safety rules

- Keep all paths relative to the vault root, use `/` separators, and reject
  absolute paths, `..` traversal, and paths that escape the vault.
- A `.typ` note is valid Typst source. Write complete valid source and compile
  it with the vault's helper before publishing it.
- Preserve unknown named properties and unknown JSON keys when modifying a
  file. Prefer changing only the intended header property or task call.
- Treat `_index/` and most `_system/` data as derived or app-owned. Do not edit
  them to change note content.
- Do not overwrite a note based only on timestamps. Sync and revision history
  have their own conflict rules.
- Keep private settings such as `_system/settings/ai.local.json` local. Do not
  publish credentials, tokens, or private source text in shared bot output.

## Vault paths

Before the rename this folder was `.tylog/`; the app and the CLI rename it to
`.anthorum/` once per device when they open the vault (files already in
`.anthorum/` win), and still skip `.tylog/` wherever they skip `.anthorum/`.

The root contains `.anthorum/settings.json`, the marker that identifies an Anthorum
vault. Its `version` is an app compatibility gate, not this document's
contract version. Do not create or change this marker to advertise a format
revision.

A vault that lost this file, or whose file is not readable JSON, gets a new one
when it is opened, as long as `_system/tylog.typ` or `_system/anthorum.typ` is
there. The unreadable file is kept as `.anthorum/settings.damaged.json`. A file
that names another version is never replaced.

Common user data paths:

| Path | Purpose |
| --- | --- |
| `daily/YYYY/MM/YYYY-MM-DD.typ` | Daily notes; date may also be in the note header. |
| `notes/<name>.typ` | General notes and entity pages. |
| `projects/<name>.typ` | Project pages; the `projects/` path alone does not define the note kind. |
| `articles/`, `research/`, `ideas/`, `events/` | Common note groupings; article and other producers may choose a different safe path. |
| `assets/` | Images, audio, PDFs, and other attached bytes. |
| `boards/<id>.board.json` | Boards and whiteboards (see Boards). |
| `outputs/` | Generated reports and export files. |

Paths and filenames are not identities. A note's `id` is its stable identity;
renaming or moving a note should preserve that id and update references as
needed. The app may also keep dot-prefixed local state such as `.anthorum/undo/`
and `.anthorum/revision_prune.stamp`; those are not portable note data.

## Note source and header

Notes are UTF-8 Typst `.typ` files. The managed header is a Typst show rule
using `anthorum.note` from the `anthorum` helper (`tylog.note` in notes from before 0.49.1; readers accept both). `id` and `title` are recommended;
the app can parse legacy/headerless files, but external producers should emit
the managed form.

```typst
#show: anthorum.note.with(
  id: "sleep-study",
  title: "Sleep study",
  kind: "research",
  date: "2026-11-05",
  tags: ("health", "reading"),
  aliases: ("Sleep paper",),
  properties: (source: "journal", rating: 4),
)

= Sleep study

Notes and citations go here.
```

Recognized header values:

| Field | Shape and meaning |
| --- | --- |
| `id` | Stable, non-empty string. Prefer a portable slug or UUID-like value; it need not equal the filename. |
| `title` | Human-readable string. |
| `kind` | String taxonomy described below. Unknown kinds are preserved and treated as extensions. |
| `date` | Optional ISO calendar date (`YYYY-MM-DD`). Daily notes can derive this from their path when omitted. |
| `tags` | Tuple/list of strings. |
| `aliases` | Tuple/list of alternate names used for resolution and search; they do not create extra notes. |
| `project` | Optional project identifier or name retained for legacy compatibility. |
| `properties` | Open map of application or producer-specific values. Preserve keys you do not own. |

The package expands this rule into Typst metadata; the serialized internal
metadata labels and `schema` value are implementation details. Producers
should write the source form above instead of manufacturing metadata records.

### Kinds, entities, parent relations, and aliases

The standard structural kinds are `daily`, `note`, `article`, `research`,
`screenshot`, and `idea`. The standard entity-page kinds are `person`,
`organization`, `place`, `website`, `event`, `project`, and `software`. Audio notes also
use `kind: "audio"`. The vocabulary can grow; readers must preserve unfamiliar
kind strings rather than rejecting a note. A note's kind is distinct from its
folder name.

Entity parent relations are expressed in the open `properties` map as
`part_of`, containing one or more parent ids, titles, or aliases. The app
resolves those names against notes; the value is not a filesystem path.
Readers also accept `[[Title]]` and `[[id|Title]]` items; writers store the labelled
`[[id|Title]]` form for a parent they can resolve.
`project` remains accepted as a legacy parent hint. Aliases are names of the
same note and should be unique enough to resolve predictably.
The graph draws `part_of` as the Structure map; the map reads these values and never changes the files.

```typst
#show: anthorum.note.with(
  id: "chapter-one",
  title: "Chapter One",
  kind: "note",
  aliases: ("Opening chapter",),
  properties: (part_of: ("the-book", "Long Book"),),
)

= Chapter One
```

The property `first_page: true` marks the page its vault opens on ([sharing](sharing.md#what-people-see-first)).

### Details typed in the text

A line `name:: value` in a page's body is a detail of the page, wherever it
stands, also under plain text. A leading `- ` is allowed. A name starts with a
letter, is at most 40 characters and may hold digits, spaces, `_`, `-` and round
brackets (`nif (pt):: 1`); it is stored lower-cased, spaces and hyphens as `_`.
Lines of one name give the detail several values, in the order typed;
`citekey`, `github`, `import_source_name`, `relevance`, `status` and `url` keep
the first one. A value in the header wins over the body's.

Not read: indented lines (nested bullets), lines inside raw text, code blocks
and block comments, and the names `tags`, `source`, `journal-day`, `title`,
`id`, `kind` and `date`. `alias::` adds aliases and `part of::` adds parents,
both comma-separated. Below the first run of such lines at the top of a page, a
space before `::` makes the line a [flashcard](#flashcards), not a detail.

Two kinds of page read only that first run at the top, as before: a page that
came from an import (its header has an `import_…` property) and a saved article
(`articles/`, or kind `article`). Their old lines further down stay text.

A name that looks like a secret is never a detail, so its value stays out of the
index, of Details and of a share: `login`, `password`, `pass`, `pswrd`, `pwd`,
`pin`, `secret`, `token`, `backup code`, `recovery code`, `cvv`, `cvc`, and
the Russian words for password, login and secret.

A value written as `01.02.1990` or `1/2/1990` (day first) or `1990-02-01` is a
date to the app; the text in the file does not change.

### Links, tags, dates, and attachments

Use the package helpers so links and attachments remain machine-readable:

```typst
#anthorum.ref-note("sleep-study")[Sleep study]
#anthorum.tag("health")
#anthorum.date-ref("2026-11-05")[Review date]
#anthorum.attachment("assets/sleep-study.pdf", kind: "file")[Study PDF]
```

An attachment's path is vault-relative. Keep the actual bytes in the vault,
normally under `assets/`; the referenced path must remain inside the vault.
The `kind` and displayed body are descriptive metadata, not a guarantee that
the app can preview every file type. Backlinks and file references are
derived by scanning; do not maintain a duplicate backlink list.

A link can target only part of a page. `#anthorum.ref-note("<id>", heading: "Memory models")[2.3]` links to a section; `label: "<passage id>"` links to one passage. Both are optional; the app opens the page scrolled to that part.

```typst
#anthorum.ref-note("sleep-study", heading: "Memory models")[2.3]
#anthorum.ref-note("sleep-study", label: "baddeley2000-p4-a3f")[Related passage]
```

Paper pages (`kind: "paper"`, with header properties `citekey`, `doi`, `year`, and `authors`) keep marked passages as blocks:

```typst
#anthorum.passage(id: "baddeley2000-p4-a3f", page: 4, quote: "…", prefix: "…", suffix: "…", comment: none)
```

Fields are `id` (stable, readable plus random), `page` (1-based), `quote`, `prefix`/`suffix` (about 32 characters of context, used to find the passage again), and optional `comment`. It is emitted as `<tylog-passage>` metadata with `entity: "passage"`.

### Review notes

Highlights, comments, tags and entity links made on any note, chapter or shared note live outside the annotated text, so chapter files never change. Each reader keeps one app-owned review note per target: `notes/reviews/<target>.typ` (kind `review`, header property `target`), or `mine/reviews/<target>.typ` inside a shared space. The file name keeps only `a-z`, `0-9`, `.`, `_` and `-`; a target with letters outside ASCII or more than 80 characters also gets `-` and 10 characters of its SHA-256, so two targets never share a note. Marks in a note without that ending (before 0.50.2) are read by their `target`. The app rewrites its body from the list on every change. Each annotation is one line:

```typst
#metadata("{\"schema\":1,\"id\":\"a-20261215-k3x9q2\",\"target\":\"chapter-01\",\"kind\":\"comment\",\"quote\":\"…\",\"prefix\":\"…\",\"suffix\":\"…\",\"comment\":\"…\"}") <tylog-annotation>
```

followed by a readable line (the quote, the tag or link, the comment). JSON fields: `id`, `target` (note or project-file id), `kind` (`highlight`, `comment`, `tag`, `entity`), `quote`, `prefix`/`suffix` (up to 32 characters, used to find the span again; the best-matching occurrence wins, a tie is left unanchored), optional `comment`, `color`, `tag`, `entity` (note id), `author`, `created`, `resolved`. Code: `packages/anthorum_core/lib/src/annotations.dart`. Reviews installed from a review package live under `notes/reviews/from-<reviewer>-<share>/` (see docs/sharing.md, Review back).

In a shared box a person who can comment (a member in `_system/group.json` with `role: read` and `comments: true`) keeps review notes of the same shape in `notes/reviews/from-<member id>.comments/<target>.typ`, with `author` set and the note id ending in `-from-<member id>`. It is the only folder a file of changes from them may write (docs/sharing.md, Group spaces).

### Generated Related block

Writers that suggest related pages (the article pipeline's `find_related`, the
app's "Relink vault") append one block as the last thing in a note, in exactly
this shape: a blank line, the marker comment on its own line, one heading, then
one `ref-note` item per line, then a trailing newline.

```typst
// tylog:auto-related
== Related
- #anthorum.ref-note("md-aaaa")[Other Note]
```

The marker belongs to the writer: a relink removes the block (marker, heading,
and the `ref-note` items and blank lines right after it) and appends a fresh
one, so text a person types below the items survives. Write only ids that exist
in the vault; a related link is a suggestion, never a new page. Example:
`spec/fixtures/auto_related.typ`.

## Tasks and task status

Tasks are Typst `anthorum.task` calls embedded in a note. Give each task a stable
`id` unique within its note and preserve it when changing its text or dates.
`status` is one of `todo`, `doing`, `done`, or `cancelled`; priority is one of
`low`, `normal`, `high`, or `urgent`.

```typst
#anthorum.task(
  id: "review-methods",
  text: "Review the methods section",
  status: "todo",
  priority: "normal",
  due: "2026-11-12",
  dependencies: (),
  assignees: (),
  tags: ("reading",),
  properties: (:),
)
```

Optional task fields include `project`, `scheduled`, `due`, `remind`,
`timezone`, `recurrence`, `dependencies`, `assignees`, `tags`, `completed`, and
`properties`. Date values use ISO calendar dates unless a field's semantics
require a date-time. `properties` can carry extension data, including clock
tracking. The app's parsed task index is derived from note source; do not edit
an index copy to change a task.

A task that is built, but waits for a check or a last part, says so in its property
`left` (`"built; left: a try on a phone"`). Agents see it with every open task. When such a task ends, `left_done` keeps the same words: while the two are equal, what was left belongs to the earlier round and agents do not see it.

Two properties tie a task to the work it asks for. `done-when` is one line that
says what is true when the task is done. `files` is the repository files it
touches, comma-separated, each optionally with `#declaration`. The repository is
the `github` property of the task's note or of its project's note. The opened
task shows both, and `anthorum explore <vault> <file>` lists the notes whose
tasks name the file, with the task titles.

```typst
#anthorum.task(
  id: "fix-timeline",
  text: "Line up the timeline bars",
  properties: (
    "done-when": "A bar starts on its task's start day",
    files: "lib/widgets/gantt_view.dart#GanttView, tool/roadmap.py",
  ),
)
```

`pictures` is the task's pictures: comma-separated vault paths under `assets/`,
the first one shown on its card. The app stores what it adds as
`assets/boards/<board id>/<hash>.<ext>`; removing a picture from a task leaves
its file in the vault.

A page keeps its own pictures the same way, in the `pictures` property of its
header. The first one stands for the page: the round picture in the header, and
a person's face on the family tree. Without the property the first image
attached in the text is used. The app stores a person's pictures as
`assets/people/<hash>.<ext>`. A share or class pack takes the pictures of its
pages and tasks along.

### Habits

A habit is a task with a `recurrence`. Each time it is done, its time is added
to `completed`; nothing else is stored. An empty `habits` block draws every
repeating task of the same note as a year of days, in the editor, in Preview
and in the PDF:

````typst
#anthorum.task(
  id: "read",
  text: "Read ten pages",
  recurrence: "RRULE:FREQ=DAILY",
  completed: ("2026-12-22T20:10:00.000Z", "2026-12-23"),
)

```habits
```
````

An entry of `completed` is a date-time (its day is taken in the reader's time
zone) or a bare date. In the editor the box beside a habit ticks today, and a
tap on the year picks another day of the last year. Cancelled tasks are left
out. Other readers show the block as an empty code block.

## Issue lines

Issues are lines under `daily/`, `notes/`, `projects/`, `ideas/`, or `events/`
that name both a project and an issue marker. A line with only one of them is no
issue. Either can be a note link or the page's name in the text; `fixit` and
`featurerequest` are written as plain words. Markers come from `tasks.enrich.markers` in `ai.json`
(or, when it is not set, from the links that start many recent daily lines), plus
the built-in GitHub markers `fixit` and `featurerequest`; an explicitly empty
marker list turns issues off. Optional Typst metadata on the line stores the
status and GitHub number. Status values
are `todo`, `doing`, `done`, and `cancelled`; the positive GitHub number is
optional. Metadata belongs on the same source line as the issue text.

```typst
- \@fixit #anthorum.ref-note("project-alpha")[Prepare launch] #metadata(("tylog-issue-status": "doing")) #metadata(("tylog-issue-gh": 42))
```

The app updates only the relevant inline metadata and checks that the source
line has not changed. Writers should do the same: preserve the text, link,
comments, and unrelated metadata on that line.

## Format number

`_system/settings/format.json` says which format the vault has:

| Number | Since | Change |
| --- | --- | --- |
| 1 | the first version | - |
| 2 | 0.49.1 | notes call the Typst helper `anthorum` instead of `tylog` |

A version that finds a higher number than it knows (`vaultFormat` in
`packages/anthorum_core/lib/src/storage.dart`) changes nothing in the vault: it
does not open it, does not sync it, and says to update. The storage itself
checks before every write, so this holds for the app, a paired device, the
command line and agents alike. The number is read again every 30 seconds, and a
sync fetches it before anything else, so a vault converted while it is open
elsewhere stops there too.

Rules for the next conversion of notes:

1. Add a row above, raise `vaultFormat`, and call `raiseVaultFormat` before the
   first note changes. The number never goes down.
2. Versions before this check ignore the number. Either they must read the
   converted notes without harm, or the release notes and the command name the
   oldest version allowed, and the command asks for it. The check is in the
   first release after 0.50.1.
3. Sync all devices, then close the app on the others, before converting. A
   page edited elsewhere before the number arrives is still sent when the
   server has the page unchanged.
4. Python workers (`tool/`) check the number too, in `tool/vault_files.py`, and
   stop at a newer one. Raise `VAULT_FORMAT` there in the same change, and
   install the workers again (`tool/install_worker.sh`, `tool/install_lab.sh`).
   Workers installed before this check do not know it: stop them first.

## `_system/` layout

`_system/` contains app support files, shared configuration, and derived
sidecars. It is not a general-purpose place for producer-owned records.

A settings file here that is not readable JSON, or names a newer `schema`, is
never written over: a writer stops and says so (`readSettingsMap` in
`packages/anthorum_core/lib/src/settings_file.dart`). Start again in the app
moves a damaged file to `<name>.corrupt-<time>` beside it.

| Path | Role / ownership |
| --- | --- |
| `_system/anthorum.typ` | Anthorum Typst package/helper used when compiling notes. |
| `_system/tylog.typ` | The same helper under its old name, for notes that import it. Stays. |
| `_system/settings/helper.json` | The name new text is written with: `{"name": "anthorum"}`. Missing means `tylog` (a vault from before 0.49.1). |
| `_system/settings/format.json` | The vault's format, `{"format": 2}` ([Format number](#format-number)). Missing means that every version can use the vault. |
| `_system/settings/vault-id.json` | The vault's id on every device it syncs to, `{"id": "…"}`. Made before the first sync with a paired device; missing otherwise. |
| `_system/theme.typ`, `_system/export.typ` | Optional presentation and export helpers. |
| `_system/bibliography.yml`, `_system/zotero.bib` | Citation data when present. |
| `_system/settings/ai.json` | Shared AI task settings; must not contain secrets. |
| `_system/settings/ai.local.json` | Device-local override; keep private and do not sync as shared settings. |
| `_system/settings/agents.json` | Whether agents write directly or only propose ([MCP](mcp.md#agents-only-suggest-changes)), and in `online_closed` the folders that the [online door](mcp.md#online-door) does not show. |
| `_system/online/calls.jsonl` | Calls over the online door, one row each: `at` (UTC), `tool`, `client`, `notes` (ids asked for), `result` (`ok` or `error`). No note text. |
| `_system/settings/junk-urls.jsonl` | Addresses of articles rated Junk. |
| `_system/proposals/<id>.json` | Changes an agent proposed, waiting for the user. `had` in an edit: how often the note held the new lines before, so that a second yes adds nothing. |
| `_system/corrections/<device>.jsonl` | What the user corrected that something rests on. |
| `notes/records/fact/<id>.typ` | A decision. Its property `cites` lists its sources; `said` holds the person's own words from a conversation, when there are any. For a cited note, `cite_shas` holds the fingerprint of the cited paragraph and `cite_places` the fingerprints of the paragraphs before and after it (`-` where there is none), with a space between, both in the order of `cites` and empty for other sources. |
| `_system/decisions/facts-copied.txt` | Date of the exported copy of facts, written into that copy. |
| `_system/program-writes/<year>-<month>.jsonl` | Which texts a program wrote with no person taking part, one row per write: `at` (UTC), `path`, `from` and `to` (sha256 of the whole page before and after), `by`. Append only; sync joins the rows of two devices. See [What a program wrote](#what-a-program-wrote). |
| `_system/reading/<deviceId>.json` | One device's recently read pages and reading progress. |
| `_system/tag-synonyms.json` | Shared tag normalization data. |
| `_system/revisions/<envelope-id>.json` | Immutable entity revision envelope files. |
| `_system/decisions/<device>.jsonl` | Append-only user decision ledger, partitioned by device. |
| `_system/flashcards/<device>.jsonl` | Append-only flashcard answers, one file per device ([Flashcards](#flashcards)). |
| `_system/enrich/by-folder/<note folder>/mentions.json` | Derived mention and keyword suggestions, one file per note folder (note file name -> record). The old `_system/enrich/mentions/<note-path-without-.typ>.json` files are still read and are moved into these bundles. |
| `_system/enrich/feedback/*.jsonl` | Enrichment feedback. A row with `decision: forgotten` cancels every earlier answer on the same `surface` and `entity`, from any device; `recalled` takes that back. Nothing is deleted. Older apps skip both. |
| `_system/enrich/shown/*.jsonl` | Written by 0.52.0 and older: which suggestions were shown. Kept, no longer read or written. |
| `_system/derived/repo-map@1/<owner>__<name>.json` | Derived map of one GitHub repository at a pinned commit (areas, files, declarations, imports; `rules` = extraction rules revision, rebuilt on Update when older; `change` = files and areas added, removed and changed since the previous pinned commit); written by Repo map, read by the app and MCP `repo_map`. A computer with the Developer extension on and GitHub signed in updates an existing map when the default branch moves, checking at most every 6 hours; it never makes the first one. |
| `_system/health/` | Dated health reports written by 0.52.0 and older. Kept, no longer read or written. |
| `_system/heal/healer.json` | The device the owner chose to repair by itself: `host` (a computer's host name, a phone's device id), `name`, `claimed_at`, and `off: true` when automatic repairs are off. Sync keeps the newer choice. |
| `_system/heal/auto-healer.json` | A phone's own claim, same fields, used only without a `healer.json`. The phone waits 10 minutes before it repairs; another phone takes over after 7 days without a finished run. |
| `_system/heal/<device>.jsonl` | Append-only ledger of repairs: a line only when something is proposed, applied or decided. `evidence.lines` holds, for each edit, the sha1 of the repaired line and where in it the edit starts, so that an undo finds it on a page that changed. Formatting fixes are in it too; they never touch raw text, math, comments, code or addresses. Three `rejected` rows of one `detector` in a row stop its cards; a row in `_system/decisions/` with `source: heal-check` and the detector as `item` turns it on again. |
| `_system/heal/typst-cursor.json` | Which page Typst compiles next, and when the pages were last looked at. |
| `_system/heal/last-run.json` | The latest healer run, replaced each time: `at`, `host`, `by` (`app` or `job`), `refused` (reason or null), `completed_at` and `completed_by` (last run that was not refused), and `found`, `applied`, `undone` of that finished run. `by` and `completed_by` are missing in older files. Sync keeps the newer copy. |
| `_system/screenshots/status.json` | The latest report of the job that reads screenshots: `last_run` and its counts. `skipped_since` (UTC) and `skipped_why` (one sentence) are there only while the job skips its runs, for example because another run holds its lock; after two hours Incoming says so. Sync keeps the newer copy. |
| `_index/` | Rebuildable scanner, search, and graph caches; never authoritative note data. |

### A project in its own vault

[Moving a project out](project-vaults.md) leaves this in the main vault:

- `_system/moved-projects/<id>.json`: the record of the move: its files with their hashes, and in `settings` the kinds and fields the new vault began with, so that one deleted here later does not come back. It is deleted when the project is put back.
- The project's page with the same id, title, kind and aliases, and the property `own_vault: <id>`. The app opens such a page read-only.
- A `folder` mount `<id>` in `_system/settings/mounts.json` with `projectVault: true` in its `source`. Its `path` is only right on the device that made it: every device looks for the vault with the marker below. A page of `ext/<id>/` with the path of a page in the main vault is left out, and so are its journal days.

The project's own vault has the marker `_system/settings/moved-project.json` with the `id` of that record and the `page` of the project, where the app opens this vault.

There may be additional app- or feature-specific files under `_system/`.
Unknown files must be preserved. Do not copy a cache or private settings file
from another vault as if it were canonical content.

## What a program wrote

When two devices changed the same lines of a page, sync asks the person. It does
not ask when a copy holds nothing that a person typed, and `_system/program-writes/`
is how it knows. From the last text both sides had, every step to that copy must
have a row whose `from` is the text before it. So a program that writes over
something typed says nothing about the typing, and a row that is missing,
damaged or older than that common text means: ask.

- One copy is only a program's: the typed copy is kept, whichever is newer.
- Both are: the one with the later `at` is kept.
- The other copy goes to Kept copies first. When that fails, sync asks.

A job that writes pages with nobody there adds its row just before it writes the
page; a row about a text that was never written does no harm. A tool that acts
for a person, such as an assistant that writes down what it was told, adds none.
Earlier versions of the app ignore these files and go on asking.

## `.anthorum/vault.lock`

A device-local lock that lets one process at a time run a sync and reindex pass
on a vault. It is JSON with `owner`, `millis` (when it was taken) and
`expiresAt` (when the holder says it will be done). The app takes it as `ui`,
`ui-resolve` or `service` (the background sync worker). It lives in `.anthorum/`,
which never syncs.

There is no heartbeat. A lock whose `expiresAt` has passed is treated as free
and the next holder overwrites it; an unreadable lock file counts as no lock.
A lock written without `expiresAt` (older builds) expires 10 minutes after
`millis`. External producers do not need this file and must not create it.

## `_system/index/`

`_system/index/<deviceId>.json` is an index donor: a copy of one device's
scanned note index (note refs and tasks, with a schema number) that other
devices read to avoid recompiling every note. It is inside the sync allowlist,
so donors travel between devices. A note with any property outside the app's
allowlist is left out of the donor entirely, together with its tasks, so peers
parse it themselves. They are derived from the notes,
never authoritative, and can be deleted; the next scan rebuilds them. A donor
with an old schema number is skipped, not trusted.

## Notes written by other tools

Other tools may write `.typ` notes into a vault folder while the app runs
(agents' work logs, the screenshot pipeline, a file manager). The desktop apps
(macOS, Windows, Linux) watch the vault folder: a created, edited, moved or
deleted note outside `_system/` and dot folders is re-indexed about 1.5 s later
with the incremental scan, and the open note reloads if it changed on disk and
has no unsaved edits. If it has unsaved edits, the next save writes your text and
keeps both versions as a conflict to settle on the sync screen. When the app was
closed before that save, the text comes back at the next start; if the page
changed since, the page stays and the text is the other side of the conflict.
Linux has no recursive watch, so each folder gets its own
watch (up to 4000 folders). Coming back to the window also rescans, at most
once a minute. On Android a vault in shared storage rescans on resume, at most
every 5 minutes; an app-storage vault changes only through the app's own sync.

## Maintenance actions rewrite many notes

Settings → Maintenance has Import vault. Problems, Duplicates, Repair pages
automatically and Clean up imported pages are in More → Incoming. With the Developer
extension on, Maintenance also has Disk space, Rebuild index, Relink vault, Update old kinds and Turn titles like
A/B into parts of a page. Some of them can rewrite many notes in one pass.

Update old kinds and Clean up imported pages show how many notes will
change, then copy each of those notes to `.anthorum/undo/<stamp>/` first; if the
copy fails, nothing is rewritten. Turn titles like A/B into parts of a page also copies the
affected notes before applying. The app has no one-tap undo: restoring means
copying files back from `.anthorum/undo/` by hand (see
[USER_MANUAL.md](../USER_MANUAL.md#backup-and-troubleshooting)). Back up the
whole vault before running any of them, especially Relink vault and Import
vault.

## Revisions

Revision envelopes are JSON objects stored at
`_system/revisions/<envelope-id>.json`. The current envelope has a `revision`
object and may include `history` (earlier revisions in the same publication
session), `node`, and `annotation` snapshots. The `revision` object's shape is
versioned by the app's revision model; its important history relation is
`parentRevisionId`. A parent expresses ancestry and concurrency. Wall-clock
time and the filename do not select a winning revision.

```json
{
  "revision": {
    "id": "note-example-revision-id",
    "parentRevisionId": null
  },
  "node": {
    "id": "example",
    "title": "Example"
  }
}
```

This shortened example illustrates the envelope boundary, not a complete
revision payload. A real revision includes the fields required by the app's
revision model. Readers must preserve unknown fields and ancestry. Producers
that cannot create a valid revision through the app's writer must leave
revision files untouched; editing a note source does not authorize fabricating
revision history.

## Decisions ledger

Decision files are UTF-8 JSON Lines. Each non-empty line is one independent
JSON object; append one line per human action and retain prior lines. A row has
`at` (UTC ISO-8601 timestamp), `device`, `item`, `source`, and `action`, with
optional `target` and `context`. Supported action values are `sent`, `seen`,
`added-to-today`, `scheduled`, `accepted`, `rejected`, `dismissed`, and
`ignored`.

```json
{"at":"2026-11-05T14:00:00Z","device":"phone-a","item":"daily/2026/11/2026-11-05.typ","source":"incoming","action":"accepted","target":"sleep-study"}
```

Malformed or unknown-action lines are ignored by the current reader. Writers
must emit valid JSON and a trailing newline. Do not rewrite a ledger to update
one decision; append a new decision instead.

Rows with `source: "redirect"` record that a link target stopped being valid:
`item` is the old target (an id, title, alias, or file stem), `target` the id
links should point to now, or `""` when the page is gone, and `context` says why
(`merge`, `rename`, `delete`, or `dedupe-split:<path>` when a duplicate id was
split and the old id still belongs to another page). Merge, rename, delete,
and `anthorum dedupe --apply` write them; link repair reads them.

Rows with `source: "shared-id"` name a page (`target`, its path) that keeps the
id (`item`) it shares with another page: `anthorum dedupe --apply` could not
merge the two. The index gives such a page no new id.

## Flashcards

On a page with the tag `flashcards`, each line `front :: back` is a card, with
a space on both sides of `::`. `front ::: back` is two cards, one each way. A
list marker, a time and emphasis are not part of the card. Lines in the header,
in code blocks, in comments and in calls that span lines are not cards; a `//`
comment behind a card is left out.

A card's id is the first 16 hex digits of the SHA-256 of `<page id>`, a line
break and the front as the reader sees it. So correcting the back, moving the
line or renaming the page keeps the progress; changing the front starts a new
card.

Each answer is one JSON line in `_system/flashcards/<device>.jsonl`:

```json
{"at":"2026-12-24T09:00:00.000Z","day":"2026-12-24","card":"5d1c0f7a9b3e2468","rating":3}
```

`at` is the UTC time, `day` the calendar day where it was answered. `rating`
follows FSRS: 1 again, 2 hard, 3 good, 4 easy (the app writes 1 and 3); 0 takes
back the card's answer before it. The same line in two logs (a copy that a sync
left) counts once. Nothing else is stored: the next date is
worked out from the answers of all devices in time order, with FSRS-6 default
weights, 90% retention, whole days and no random offset.

## Enrichment sidecars

The external enrichment worker writes one record per note into its folder's
bundle, `_system/enrich/by-folder/<note folder>/mentions.json` (a JSON object
from note file name, such as `2026-12-20.typ`, to the record; notes at the
vault root use `_system/enrich/by-folder/mentions.json`). A journal month is
one file instead of 30, so a first sync moves hundreds of files, not tens of
thousands. Sync merges a bundle key by key, so two devices that wrote
different notes don't conflict. Up to 0.45 each record was its own file,
`_system/enrich/mentions/<note path without .typ>.json`; readers still take
those when a bundle has no record for the note, and desktops and the worker
move them into bundles (`tool/enrich_store.py <vault>` does it by hand). The
worker never edits note source. The record includes the source note path and `content_sha`, plus
`mentions`, `keywords`, and optionally `markers`. A mention has a surface,
type, source line number, optional hints, and an optional entity-id guess. The
guess is untrusted: the app resolves and verifies it before creating a link.
The hash is SHA-256 of the complete source after trailing whitespace is
normalized to one final newline. Stale sidecars must not be applied after note
content changes.

Feedback logs under `_system/enrich/feedback/` are newline-delimited records. Their exact event
properties are feature-owned; preserve rows and append through the app's
existing writer. In a feedback row `decision` is `accept`, `reject`,
`forgotten` or `recalled`. Vaults from 0.52.0 and older also hold `ignored` and
`removed` rows, which the app noticed and nobody said: they stay in the file and
every reader skips them. `linked` marks an accept that wrote its
link, and `origin` says where the
suggestion came from: `device`, `paired`, `share`, `pack`, `feed` or `agent`.
Rows in `_system/decisions/` carry the same `origin`. Only `device` and
`paired` may be accepted automatically. A mentions record has `host`, the
computer that read the note. Enrichment output is advisory and does not itself create
links, notes, or decisions.

## Typst projects

`_system/settings/typst-projects.json` is a JSON list, e.g.
`[{"root":"projects/thesis","main":"thesis/main.typ"}]` (`root` is
vault-relative, `main` is relative to root).

Each entry is one **Document**, a thing handed in (DV.1). Optional keys:
`name` (display name), `style` (citation style: a Typst built-in such as
`apa`, which is APA 7, or a `.csl` path beside the main file), `bibliography`
(beside the main file; default `references.bib`), `template` (the
`templates/<name>` folder it came from) and `deadline` (`YYYY-MM-DD`). A root
may have several entries. The build passes `style` and `bibliography` as
`--input style=…` / `--input bibliography=…`, so a template reads
`sys.inputs.at("style", default: "apa")` instead of hard-coding it.

### Templates

`templates/<name>/` holds one document template (IADE in `templates/iade/`),
outside the note roots. `template.json`: `name`, `main` (file relative to the
folder), optional `description`, `style`, `bibliography`. New document copies
the folder (without `template.json`) to `projects/<slug>/` (the name in lower case, letters of any script) and adds a
Document entry. An extension pack ships its templates the same way, as
`templates/<pack id>/`, installed and removed with the pack. Code:
`packages/anthorum_core/lib/src/document_templates.dart`.

A Final build checks citations: every `@key` or `#cite(<key>)` in the
project's `.typ` files (labels the files define, comments and raw text left
out) against the BibTeX keys of the Document's bibliography; missing keys
show after the build (`checkProjectCitations`, `lib/thesis/project_build.dart`).

The Document page (the ⋮ of an open page → Document, DV.4) reads only: chapters are the main
file's `#include` lines in order, then `.typ` files under a `chapters` folder
it does not include; words leave out code lines, comments, raw blocks, labels
and references (`typstWordCount`); the Inbox is every line of a daily page
with `#anthorum.tag("<slug of the name>")` or `#anthorum.tag("<root folder>")`.
Code: `packages/anthorum_core/lib/src/document_status.dart`.

Inside a root, a `.typ` file with an Anthorum header is a normal note (paper pages
are). A `.typ` file without a header is a project file: indexed with an id from
its relative path, title from its first `= heading` or the file stem, kind
`chapter` under `chapters/`, otherwise `typst-file`; it raises no header
problems and Anthorum never writes Anthorum headers or `anthorum.*` calls into it.

The app builds the main file with `--input final=true` for Final; output goes
to `outputs/thesis/thesis-draft.pdf` / `thesis-final.pdf`. `#draft[...]`
comes from the project's own template (`#let draft(body) = ...`), not from
Anthorum.

Sync skips any path segment `.git`, `.rag` or `build` vault-wide.

## Cards that open a page

Once a day `anthorum heal --apply`, and each time `anthorum vault-health <vault>`,
reads every page for what only a person can mend. Each finding is a row in
`_system/heal/<device>.jsonl` with `status: proposed`, no `edits`, the page as
`subject`, and in `evidence` a `problem` code such as `unreadable`,
`missing-note-header`, `auto-entities`, `plaintext-secret` (only the lines, never
the text) or `typst-compile-error`, with `line` and `message` when known.
`sha_before` ties it to the text it was found in: when the page changed, the card
waits for the next look. A finding that is gone gets a row `outdated`. A card can
be rejected or put off like every repair.

## Boards

A board is one JSON object in `boards/<id>.board.json`. A writer keeps every
key it does not know, on the board and on each thing in it. A whiteboard has
`cards`, `frames`, `edges` and `viewport`, and `strokes` once something is
drawn; a board without strokes needs no `strokes` key.

```json
"strokes": [
  {
    "id": "s1",
    "tool": "pen",
    "color": "#d32f2f",
    "width": 3,
    "points": [[10, 20, 0.4], [14.5, 22, 0.6]],
    "dash": true,
    "group": "g1",
    "locked": true
  }
]
```

A card can carry `name` (a picture's file name), `grey: true`, `flip: true`,
`crop: [left, top, right, bottom]` (fractions 0 to 1 of the picture) and, on a
text card, `shape` (`rect`, `ellipse`, `triangle`, `diamond`), `stroke`
(`#rrggbb`) and `strokeWidth` (0 is none).

Stroke keys:

| Key | Meaning |
| --- | --- |
| `tool` | `pen` or `highlighter`. |
| `color` | Colour of the line; left out for the default. |
| `width` | Line width in board units. |
| `points` | `[x, y, pressure]` in board units, pressure from 0 to 1 (0.5 if unknown). A reader skips a point that is not two or three numbers, and a stroke left with no point. |
| `dash` | `true` for a dashed line, otherwise left out. |
| `group` | Cards and strokes with the same value belong together. Also on a card. |
| `locked` | `true`: not to be moved, resized, coloured, grouped, erased or deleted until unlocked; otherwise left out. Also on a card. |

A value of the wrong type (a `group` that is no text, a `locked` that is not
`true`, a `palette` that is no list) reads as if it were not there.

Card and stroke ids are unique within a board, across both lists. Erasing a
part of a stroke can leave several strokes: the first keeps the id.

A whiteboard can keep a palette: `"palette": ["#1e88e5", "#fdd835"]`, the
colours picked on it as `#rrggbb`, the newest first, at most 24 and none
twice. A board without a palette needs no `palette` key.

## Compatibility and ownership summary

| Data | Authoritative? | Safe producer behavior |
| --- | --- | --- |
| `.typ` note source and referenced asset bytes | Yes | Create valid files; make surgical edits and preserve unknown source. |
| Revision envelopes | Yes, immutable history | Read and preserve; publish through a revision-aware writer. |
| Decision JSONL | Yes, append-only | Append one valid row per decision. |
| Enrichment sidecars and old health reports | Derived snapshots | Read as hints/evidence; preserve unknown data; do not use as note authority. |
| `_index/` caches | No | Ignore or rebuild; never author them. |
| `.anthorum/` local operational state | Usually device-local | Leave untouched unless implementing the owning app feature. |

The article pipeline and bots should pin to this document's contract version
and preserve unknown fields. They should write only files they own, validate
Typst output, and avoid modifying decision, revision, cache, or health data as
a side effect of creating an article.

## Bot vault handoff

A bot vault is a separate directory mounted by Anthorum, with `bot-vault.json` containing integer `schema: 1`. Its producer-owned Typst notes use the managed note format above. The Amadora schema-1 producer convention, including stable item and source IDs, advisory outbox JSONL records, ownership, and current interoperability limits, is specified in [bot vault contract v1](modules/workers/bot-vault.md). Anthorum mounts and displays these notes read-only, never edits them, and appends advisory accept, reject or dismiss decisions to the bot outbox (P6a). Workers that write owned records into the main vault and read decisions from `_system/outbox/<owner>/` follow [modules/WORKERS.md](modules/WORKERS.md), which also describes a worker with a vault of its own.

Records written over MCP live in `notes/records/<kind>/` and carry an `owner` property. Only that owner may change them.
