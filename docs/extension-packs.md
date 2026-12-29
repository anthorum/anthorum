# Anthorum extension packs

This note describes the current data-only module pack and extension mount
contracts. A module pack is an installable, versioned bundle of notes and
assets. A mount exposes files from a local directory or GitHub repository
under `ext/<id>/`. Neither is executable code. Runtime behavior and supported
fields are defined by the app; unknown module record fields should be
preserved when editing a record. Start at [modules/README.md](modules/README.md)
(Writing an Anthorum extension) for which kind of extension to write.

## First-party extensions

Eleven first-party extensions ship inside the app and stay off in a new vault
(decision 0057): `olt` OpenLabTwin, `scan` Digitisation, `news` News desk,
`family` Family tree, `research` Research, `flashcards` Flashcards,
`web` Save from the web, `books` Books and PDFs,
`highlights` Book highlights, `ai` AI helpers and `dev`
Developer. The vault records each choice in
`_system/settings/extensions.json` as `{"enabled": {"<id>": true}, "inferred": 1}`;
`inferred` marks the one-time check that turned on what an older vault
already used. `packages/anthorum_ui/lib/surfaces.dart` lists every menu entry, Library kind (Research adds Articles to the menu after Notes),
Settings group, entity action and Today block with its owner, and
`test/app_shell/surfaces_test.dart` keeps the core within its budget. Search and the
index ignore these switches.

## Manifest

A `.anthorumpack` is a ZIP containing `manifest.json` and the files it lists.
The app opens packs of up to 200 MB. Schema version 1 requires `schema`, `id`, `name`, `version`, and `files`.
`id` matches `[a-z0-9][a-z0-9-]{0,63}` and remains stable across releases.
Each file entry has a pack-relative safe `path` under `notes/` or `assets/`, or
is `ontology.json` or `settings/ai.json` (AI setups, below),
and its lowercase SHA-256 digest. Every non-directory archive file except the
manifest must be listed; missing, unlisted, unsafe, or hash-mismatched files
are rejected. Optional `unit` (default `tasks`), `lang`, and `description`
are strings; only `unit` is retained as pack metadata by the app.

```json
{
  "schema": 1,
  "id": "demo-lesson",
  "name": "Demo lessons",
  "version": "1.2.0",
  "unit": "lessons",
  "lang": "en",
  "description": "A small lesson set",
  "files": [
    { "path": "notes/lesson-1.typ", "sha256": "<64 lowercase hex characters>" },
    { "path": "assets/audio/lesson-1.mp3", "sha256": "<64 lowercase hex characters>" }
  ]
}
```

Installation maps `notes/x` to `projects/<id>/x` and `assets/x` to
`assets/modules/<id>/x`, both inside synced vault prefixes. Note templates may
use `{{id}}` and `{{due:N}}`; the installer replaces them with the pack id and
the user's chosen start date plus N days. Packs cannot supply executable
scripts, app code, or arbitrary vault paths. Upgrade and uninstall only replace
or remove files that still match the prior installed bytes; user edits and
unowned pre-existing files are kept.

### Vault packs

A manifest with `"kind": "vault"` (default `module`) is a whole vault: its files
sit under `vault/<vault path>`, it has no `commands`, and it is never installed
into an existing vault. Allowed paths and `anthorum pack-vault`:
[modules/PACK-SPEC.md](modules/PACK-SPEC.md) (Vault packs).

### First page

Mark the page people should see first with `properties: (first_page: true)` ([rules for authors](modules/PACK-SPEC.md#rules-for-authors)).

### Requires

Optional `requires` names what the pack needs: `app` (a version range string,
for example `">=0.41.0"`; an older app refuses the pack and says so) and `builtin`, a list of
first-party extension ids (`olt`, `scan`, `news`, `family`, `research`, `flashcards`,
`web`, `books`, `highlights`, `ai`, `dev`). An unknown id rejects the pack. Installing the pack switches those
extensions on; uninstalling the last pack that needs one takes that back,
unless the user had it on before: it then shows only if the vault has something for it. A family-tree share package, for
example, declares `"requires": { "builtin": ["family"] }`.

### Short commands

Optional `commands` declares the pack's slash commands (ADR 0005). Each entry
has `name` (`[a-z][a-z0-9-]{0,31}`, not one of the editor's task commands such
as `todo`, `done` or `due`), `help` (one line, up to 120 characters), `writes`
(one line, the text written in place of `/name`), and optional `example`. A
malformed entry rejects the pack. Commands only write text, which Anthorum then
reads like anything typed; nothing executes. A name already taken by a
built-in command or an earlier pack is ignored. The slash menu, the pack's page
in Settings > Extensions and the MCP server list them.

```text
"commands": [
  { "name": "element", "help": "Link a chemical element", "writes": "#element ", "example": "Today: #element Fe" }
]
```

### AI setups

A pack may carry `settings/ai.json`, a piece of the vault's AI settings:
`connections` (servers by `id` and `url`, with optional `label`, `kind`,
`cloud`) and `tasks` (per task only its routing fields: `quality`, `model`,
`connection`, `mode`, `time`, `host`, `priority`, `fallback_connection`,
`slm`). Keys never travel: a login or query in a URL, or a field or value
that looks like a key, token or password, rejects the pack. Install merges
the piece into `_system/settings/ai.json` (or `ai.local.json` when the device
keeps its own) and stores every replaced value in the install record under
`aiSettings`; uninstall restores them unless they were changed by hand since.
A server `id` stays with its address: when the vault already has that id for
another `url`, or had it from a pack that left (`_gone_servers`), the pack's
server gets its own id (`mac-2`) and its tasks follow.
A damaged settings file stops the install or uninstall before any file is
written; it is never replaced by the piece.
`anthorum ai-pack <vault> <id> <name> <out.anthorumpack> [--connections a,b]
[--tasks screenshots]` builds one from a vault; in the app, Settings > AI >
Share as setup does the same. For the family route (processing on the owner's
machine over the share link) see [sharing](sharing.md).

Before an install the app shows what the pack brings, with the servers of an AI
setup by name. It asks for a start day only when a note counts from one
(`{{due:N}}`, [modules/PACK-SPEC.md](modules/PACK-SPEC.md)).

## Install record

The app stores one record at `_system/modules/<id>.json`. `files` maps each
installed vault path to the SHA-256 digest of the installed bytes and is the
ownership list used for safe upgrades and uninstall. This sample shows the
record shape; `source.github` is present when a GitHub update source is set.
The app may add update-check fields, and older records may omit newer fields.
`turnedOn` lists the built-in extensions this install switched on, so
uninstall takes back only those (and hands them to another installed pack that
still requires them).

```json
{
  "id": "demo-lesson",
  "name": "Demo lessons",
  "version": "1.2.0",
  "unit": "lessons",
  "start": "2026-11-05",
  "source": { "github": "example/demo-lessons" },
  "commands": null,
  "requires": { "builtin": ["family"] },
  "turnedOn": ["family"],
  "files": {
    "projects/demo-lesson/lesson-1.typ": "<sha256 of installed bytes>",
    "assets/modules/demo-lesson/audio/lesson-1.mp3": "<sha256 of installed bytes>"
  }
}
```

Treat `_system/modules/` as app-owned metadata. Do not edit its `files` map to
change note contents; edit the installed note itself. Preserve unrecognized
record keys when updating metadata.

## Update channel

An update source is a GitHub `owner/repository` saved at
`source.github`. The repository's latest GitHub Release must have a
`.anthorumpack` asset whose manifest has the installed pack's stable `id`; the
manifest `version` is compared with the installed `version`. The app checks
at most once per seven days and stores `updateAttemptedAt`, `updateCheckedAt`,
and `updateAvailableVersion` in the install record as applicable. Publishing
an update means attaching the new validated pack to a GitHub Release. A repo
branch or arbitrary URL is not the module update channel. The pack itself
does not authenticate its author: users should install from repositories they
trust.

## Registry and Browse

Settings > Extensions > Browse lists what can be installed, by category, with
a search field; a tap opens a detail page (what it adds, what it may touch,
Install, Remove for a pack, or Switch off for a built-in). It joins two lists of the same schema:

- `registry/index.json` in this repository ships with the app: the built-in
  extensions, which update with the app.
- `index.json` in [anthorum/market](https://github.com/anthorum/market)
  is read through the GitHub contents API when Browse opens: packs and vaults.
  Offline, Browse shows the built-in extensions only. The market can't replace
  or add a built-in extension.

"Start here" comes first; Lab, News and Developer come last. Schema 1:

```json
{
  "schema": 1,
  "entries": [
    { "id": "family", "kind": "builtin", "name": "Family tree",
      "category": "Family", "author": "Anthorum",
      "summary": "Family tree views on people",
      "adds": ["Family tree on a person's page"],
      "permissions": ["Reads people in this vault"] },
    { "id": "chem-lessons", "kind": "pack", "repo": "owner/chem-lessons",
      "name": "Chemistry lessons", "category": "Classes", "author": "Owner",
      "summary": "Thirty short lessons with /element", "adds": ["/element"],
      "permissions": ["Writes notes under projects/chem-lessons/"] }
  ]
}
```

`builtin` entries name a first-party extension; Install switches it on.
`pack` entries name a GitHub `owner/repo` whose release has the
`.anthorumpack`; Install downloads it and runs the usual install (start date,
`requires`). An entry with an unknown `kind`, a bad `id` or `repo`, or a
built-in id this app does not know is skipped, so one broken entry never
empties Browse. To list a pack, open a pull request in the market repository;
its README has the steps, and a check compares the entry with the pack.

A `pack` entry may also give `tag` (the release to take instead of the latest),
`version` and `sha256` (lowercase hex of the `.anthorumpack`). A `vault` entry
names a vault pack and must give `repo`, `tag`, `version` and `sha256`. A
download whose checksum, id or kind differs from its entry is refused.

A vault opens as a vault of its own in app storage, named after the pack and
its version ("Tutorial 0.49.0"). A newer version is therefore a fresh copy, and
the one before stays as it is. A pack or vault whose `requires.app` is above the
running app is refused with a line that says so.

## Mounts

Mount settings are a JSON array in `_system/settings/mounts.json`. A mount has
an `id` matching `[a-z0-9][a-z0-9-]{0,40}`, a display `name`, a `source`, and a
`push` boolean. Mount ids are unique within the workspace and form the first
segment in `ext/<id>/<relative-path>`.

```json
[
  {
    "id": "reference",
    "name": "Reference folder",
    "source": { "kind": "folder", "path": "/path/to/reference" },
    "push": false
  },
  {
    "id": "team-notes",
    "name": "Team notes",
    "source": {
      "kind": "github",
      "repo": "example/team-notes",
      "ref": "main",
      "subdir": "published"
    },
    "push": true
  }
]
```

`folder` mounts read from a local directory. `github` mounts fetch the selected
repository ref and optional subdirectory into an app cache; `ref` should be a
branch or tag. GitHub mounts are read-only when `push` is false. Only GitHub
mounts may enable push. The GitHub token is held by the app's credential
store, not in the mount JSON or vault.

A `folder` mount with `projectVault: true` in its `source` belongs to a project
that has [its own vault](project-vaults.md). It is not listed as an extension,
and each device finds the folder by itself instead of using `path`.

## Write boundaries

- Module packs can create only listed note and asset files at their mapped
  install paths, plus their app-owned install record. The manifest cannot
  grant additional write permissions.
- A read-only mount can be browsed and indexed, but edits are rejected. Local
  folder mounts have no push mode.
- A GitHub mount with `push: true` accepts edits only below its own
  `ext/<id>/` prefix. A save queues that relative file in the app-local GitHub
  outbox; it does not write mount metadata or arbitrary vault files. The app
  later commits through GitHub using the saved base revision and reports
  conflicts for explicit resolution.
- Mount settings are app configuration, module install records are app-owned,
  and `_index/` is derived data. External pack content cannot write any of
  these or other vault paths.

The mount record currently accepts extra JSON keys and preserves them through
read/write. The fields above are the supported contract; extra keys do not
grant capabilities.
