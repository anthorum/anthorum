# Writing an Anthorum extension

Anthorum keeps a small core (Journal, pages, people, tasks, calendar, audio,
screenshots, boards and tables, search, graph, sync, sharing) and adds the
rest as extensions (decision 0057, plan
[../plans/2026-12-15-core-extensions-plan.md](../plans/2026-12-15-core-extensions-plan.md)).
An extension is a package: nothing in it runs inside the app. This page says
which kind to write and where the details are.

## Three tiers

| Tier | What it is | Pick it when | Example |
|---|---|---|---|
| Data pack | A `.anthorumpack`: notes, assets, an ontology, short commands | You add content or vocabulary: lessons, templates, a domain's kinds | Meu português, a chemistry course |
| Pack + built-in | A data pack whose manifest `requires` a first-party extension | Your content needs screens Anthorum already has behind a switch | A family tree share needs Family tree |
| Pack + worker | A data pack plus a program elsewhere that writes records and reads decisions | Logic must run on a schedule or talk to another service | Amadora news bot and the News desk; [feeds](workers/feeds.md); [readings](workers/readings.md) from small boards |

Start with a data pack. A new built-in (app code) is for screens no pack can
make; propose it in an issue first.

## What a pack can add, and where it shows

| Contribution | Manifest / file | Where the user sees it |
|---|---|---|
| Notes and assets | `files` under `notes/`, `assets/` | Library, search, graph, tasks |
| Kinds and properties | `ontology.json` | New page types, record properties, tables and boards by kind |
| Short commands | `commands` | The `/` menu in a note, the extension's page in Settings > Extensions |
| AI setup (servers, task routing, never keys) | `settings/ai.json`, `anthorum ai-pack` | Settings > AI, the tasks that use them |
| Built-in screens | `requires.builtin` | The built-in's own tabs and menus, switched on at install |
| Scheduled study | `unit`, `{{due:N}}` tokens | Tasks and Calendar |

Search and the index always cover every note. An extension that is off hides
only its UI.

## UI budget

- No new bottom-bar item, ever.
- At most one Library kind, one More entry and one Settings page per built-in.
- Built-in UI uses the design system (`lib/widgets/ds`) and has FigCraft
  frames, light and dark, in `design/figcraft/specs/` (see
  [../design-system.md](../design-system.md)).
- `test/surfaces_test.dart` fails when the core goes over its budget.

## The manifest

Fields, types and rules: [../extension-packs.md](../extension-packs.md) >
Manifest, and the JSON schema [manifest.schema.json](manifest.schema.json).
Besides the required `schema`, `id`, `name`, `version`, `files`:

- `requires`: `{ "app": ">=0.41.0", "builtin": ["family"] }`.
- `commands`: short commands (ADR 0005).
- `category`, `homepage`, `permissions` (one line each on what it may touch):
  shown in Browse; the app ignores fields it does not know.

## Check, publish, test

- **Check:** `anthorum pack-validate <file.anthorumpack>` (manifest, hashes, paths,
  imports, and the `requires` line). Build from a vault with
  `anthorum pack-build` ([AUTHORING.md](AUTHORING.md) > Building).
- **Publish:** attach the pack to a GitHub Release; users install it from
  the release, and updates come from newer releases
  ([../extension-packs.md](../extension-packs.md) > Update channel). To be
  listed in Settings > Extensions > Browse, add one entry to `index.json` in
  the [market](https://github.com/anthorum/market) with a pull
  request; its README has the steps. Put a
  README with one screenshot in the pack's repository.
- **Test:** on a fixture vault, install, upgrade, then uninstall, and check
  that files you edited by hand are kept (`packages/anthorum_core/test/module_pack_test.dart`
  shows the cases).

## Packs and shares are different

A `.anthorumpack` (schema 1) installs into your vault under `projects/<id>/` and
`assets/modules/<id>/`. A `.anthorumshare` (schema 2, `kind: share`) is a copy of
part of someone's vault that opens as its own read-only space
([../sharing.md](../sharing.md)). Both can carry `requires.builtin`.

## Personal packs

A pack made on your own vault (for example by `tool/phrase_notes.py`) has no
GitHub source. It shows in the Installed list as "personal" and gets no
updates.

## Licence and privacy

- A pack's licence is its author's choice; say it in the pack's README.
- No personal data in a public pack: no names, numbers or addresses of real
  people unless they agreed.
- The Anthorum app itself is AGPL-3.0. A contributor licence agreement for
  outside contributions to the app is planned but not in place yet; packs
  are not app contributions and need none.

## More

- [AUTHORING.md](AUTHORING.md): a pack step by step.
- [PACK-SPEC.md](PACK-SPEC.md): the pack format in one page.
- [WORKERS.md](WORKERS.md): the worker contract.
- [../extension-packs.md](../extension-packs.md): manifest, install record,
  updates, registry, mounts.
