# Anthorum Module Pack (`.anthorumpack`) v1

A data-only zip. Nothing in a pack executes. Implementation:
`packages/anthorum_core/lib/src/module_pack.dart`; app flow: Settings > Extensions > Extension packs
(`lib/app_mobile/module_flow.dart`). Reference pack: [course-pt-pt](https://github.com/anthorum/course-pt-pt) `tools/pack.py`.

## Layout
```
manifest.json
notes/**.typ     Anthorum Format v1 notes (spec/tylog-format-v1.md)
assets/**        audio, images (anything)
ontology.json    optional: the pack's domain ontology (docs/ontology/README.md)
settings/ai.json optional: an AI setup, servers and task routing, never keys (docs/extension-packs.md)
```
`manifest.json`: `{"schema":1, "id":"pt-pt-a2b1", "name":..., "version":"1.0.0",
"files":[{"path":"notes/0001.typ","sha256":"<hex>"}, ...]}`.
`id` matches `[a-z0-9][a-z0-9-]{0,63}`. Every file except the manifest must be
listed and hash-verified; unlisted or traversal paths reject the pack.
Optional strings: `unit` labels progress (e.g. `"lessons"`; default `"tasks"`),
`lang` identifies the content language, and `description` describes the pack.
Optional `requires` (`app`, `builtin`) and `commands`: docs/extension-packs.md;
`category`, `homepage`, `permissions` are shown in Browse and otherwise ignored.
The install record retains `unit`; old records default to `"tasks"`.

## Kind
Optional `kind`: `"module"` (default; the rest of this page) or `"vault"`; any
other value rejects the pack.

## Vault packs (`"kind": "vault"`)
A whole vault, to be opened as its own; it is never installed into an existing
one. Every file is `vault/<vault path>`, and a module pack may not use `vault/`.
No `commands`. The date tokens of [../sample-vault.md](../sample-vault.md) work in
paths and texts and are filled in when the vault is made. Under
`_system/` only `databases/**`, `templates/**`, `bibliography.yml`,
`favorites.json`, `saved-searches.json` and `settings/extensions.json` are allowed, and nothing
under `_index/` or in a folder that starts with a dot, so a download can't bring AI servers, mounts, sync settings,
jobs or worker files.

Build: `anthorum pack-vault <folder> <id> <name> <version> <out.anthorumpack>
[--requires-app ">=x.y.z"] [--description text]`. The same input gives the same
bytes; dotfiles and links are left out.

## Install mapping (inside synced vault prefixes only)
- `notes/x` -> `projects/<id>/x`
- `assets/x` -> `assets/modules/<id>/x`
- `ontology.json` -> `_system/settings/ontology/<id>.json`
- `settings/ai.json` -> merged into `_system/settings/ai.json`; replaced values kept in the record and restored at uninstall
- record -> `_system/modules/<id>.json` (installed hashes)

## Tokens in notes (resolved at install)
- `{{id}}` pack id (use in attachment paths: `assets/modules/{{id}}/audio/a.mp3`)
- `{{due:N}}` user start date + N days, ISO. Put it in `#anthorum.task(due: ...)`
  so the lesson shows in the agenda and calendar. Packs carry offsets, never dates.

## Rules for authors
- Choose the first page. Mark the page people should see first: `properties: (first_page: true)` in its header. A trip: the plan with the dates, where you stay and a link to each day. A course: "Start here", with what the course is, lesson 1 and how to hand in work. Without it people see the list of pages. A vault pack opens on it each time; after the install of a course pack the message offers **Open**, and the vault it went into opens where it did before.
- Notes must be self-contained: the in-app Typst compile has only
  `_system/anthorum.typ` (and `_system/tylog.typ`, its old name), so no custom `#import` or layout macros.
- Audio: `#anthorum.attachment("<path>", kind: "audio")[label]`.
- Optional waveform sidecars sit beside audio: `assets/audio/a.mp3.peaks`.
  Include them in `files` with their own hash. Content is ASCII hex, two
  characters per bucket, 200 buckets (400 characters). The app reads them
  before decoding audio, falls back if missing/invalid, and never writes them.
- Stable note/task ids; never reuse an id across packs.
- Upgrade/uninstall only touch files still identical to what was installed.
- Validate: `dart run packages/anthorum_core/bin/anthorum.dart pack-validate x.anthorumpack`
