# Rename TyLog to Anthorum: plan

Exported from the old account's Claude Doc on 2026-12-13. Dec 12, 2026

## Result

Anthorum won the final against Nodorum on 12 December 2026, after 101 names were checked over two rounds. anthorum.com, anthorum.app and anthorum.dev were all unregistered, no App Store app or GitHub project uses the name, and public US trademark listings show no exact match. The official EU (TMview) and US (USPTO) search sites could not be reached, so a formal trademark search is still open.

## Where the name lives today

"TyLog" appears about 15,500 times in 2,140 files of the app's repository. Most of it is internal and invisible to users, but some of it is stored inside every vault, so changing it would mean migrating your notes.

| Kind | Examples | Seen by users | Cost of renaming |
| --- | --- | --- | --- |
| App name shown on screen | window title, About, store listing, installer, docs, website | yes | low |
| Release files | tylog-windows, Linux and macOS download names | yes | low |
| App ID | org.tylog.tylog (Android, macOS, iOS) | no | high: becomes a new app, loses settings and the update path |
| Code names | tylog\_core package, TyLogDatabase, tylog CLI | no | medium: big mechanical change, no user gain |
| Typst functions in notes | tylog.ref-note, tylog.task, /\_system/tylog.typ | yes, in note source | high: every note in every vault must be rewritten |
| Vault folder | .tylog/ settings and sync state | no | high: needs a migration on every device |

## Phases

Updated 2026-12-16: the owner chose a full rename (he is the only user and nothing is in a store yet). Codex with the Luna model makes the bulk edits; Claude plans, reviews and tests.

- [x] **PR 1 (#198), name, app ID and command.** Screen name, download files, docs, app ID `org.tylog.tylog` to `org.anthorum.app`, command `tylog` to `anthorum`, process and Windows names. On desktop the app adopts TyLog's local data on first start. On phones it installs beside TyLog.
- [ ] **PR 2, code names and tools.** Merged code only counts when the Mac jobs are switched too (table below). Kept on purpose: `tylog.*` and the `<tylog-…>` labels in notes, `.tylog/`, share file types, local database names, device-to-device URLs, and the Gradle properties `tylogProfileSuffix`/`tylogDebugSuffix` (a stale command with a renamed property would silently build the real app ID). Dart packages (`tylog`, `tylog_core`, `tylog_engine`, `tylog_import_core`), `TyLog*` classes, `TYLOG_*` variables, LSP command ids, MCP server name, agent skill, launchd labels, `bin/tylog.dart`. After the open PRs merge: it touches over 700 files.
- [ ] **Typst packages.** Owner, 2026-12-24: now, apart from the vault rewrite, so the new name can be shared. `@preview/anthorum` 0.4.0 (source `typst/anthorum`) has its own labels `<anthorum-…>`; the scanner reads both, so nothing in a vault changes and the published version needs no change after the rewrite. `anthorum-diagram` 0.1.0 replaces the never published `tylog-diagram`. Universe never renames or removes a version, so `@preview/tylog:0.3.0` (typst/packages#6620) stays.
- [ ] **Outside the repo.** The table below, done on the day PR 2 ships.
- [ ] **Vault rewrite, the last rename step.** Planned as option C below. Building the command and testing it on a copy needs no further go-ahead; running it on the real vault waits for the owner's explicit yes, after a backup and a dry run.

## First task after the rename

- [ ] **History on a note** (owner, 2026-12-16): see earlier versions, what changed, and restore one. Start from `_system/revisions`, which already keeps versions of saved notes and syncs; check first that it covers every writer (app, CLI, MCP, sync merges) and how far back it goes. A local git history inside the vault was the first idea; take it only if the revisions can't carry this. Restore writes a new version and never deletes later ones. New screen: FigCraft frames first.

## Vault: options

Counted on 2026-12-16 in the real vault, read-only: 13,796 notes, almost all with `#import "/_system/tylog.typ" as tylog` and a `tylog.note` header, about 32,000 `#tylog.ref-note` links and 3,900 `#tylog.task` lines.

| Option | Cost | Risk |
|---|---|---|
| A. Keep `tylog.*` in notes | none | The old name stays visible in note source |
| B. New notes use `anthorum.*`, old notes stay | medium: the app, the CLI and every writer read both forms | low, but two forms for good |
| C. B, then one command rewrites all notes | B, plus the command with backup, dry run and compile check | Nearly every note syncs again to every device and is indexed again; a device on the old app can't read the new notes; article-pipeline, Hermes and the workers must switch the same day |

Planned: C, last, in its own PR, before other people use the app. It gets more expensive with every note and every new user. Until then A holds and nothing breaks.

With C, `/_system/tylog.typ` stays as an alias file, so a missed note or an old export still compiles. `.tylog/` (2.5 MB of device and sync state) moves to `.anthorum/` in the same step. The folder `TyLogVault` is the owner's own folder name: it is in the Nextcloud path, the launchd jobs and the MCP setups, so renaming it is a separate manual step with all sync clients stopped. New vaults can default to `AnthorumVault`.

## Everything else that carries the name

| What | Where | Plan |
|---|---|---|
| GitHub repo `TypstSeq` | remotes, updater URL, README, MCP docs, extension registry URL | Rename to `anthorum` after PR 2. GitHub redirects the old URLs; change the URLs in the code in the same PR. Never reuse the name TypstSeq |
| Extension registry | `registry/index.json`, read from the main branch | Author in PR 1, URL with the repo rename |
| Docs, manual, README | `docs/`, `USER_MANUAL.md` | PR 1. Dated research, audits, ADRs and the changelog keep the old name: they are history |
| FigCraft | specs, variable collection "TyLog", `tylog-screens.figcraft` | Text in PR 1. The collection and file name need a full rebuild: PR 2 |
| Background jobs on the Mac | nine `org.tylog.*` LaunchAgents, `~/.tylog`, logs | PR 2 with a script: unload old, load new. `org.tylog.health` runs `bin/tylog.dart` from the main checkout, so it breaks if that file moves first |
| MCP server name | Claude Code, Claude desktop, Codex, Hermes configs | PR 2. Until then `~/.local/bin/tylog` is a link to `anthorum` |
| Agent skill | PR 195 | Rename in PR 2 |
| Sibling repos | `tylog-form-ocr`, `tylog-pack-pt-pt`, article-pipeline (in Nextcloud), Amadora-News-Bot | Check each writer for `tylog.*` with vault option C; rename the two repos with the GitHub repo |
| Persona night run | Windows PC, package `org.tylog.tylog.profiletest`, `TyLogPersonaVault` | Reinstall under the new ID after PR 1 merges, outside run hours |
| Phones | TyLog, `.profiletest`, `.scantest` | Install Anthorum beside them; remove the old ones only after the notes are checked |
| Vault pages about the app | project note "TyLog" | Rename the title in the app and keep `TyLog` as an alias, so old mentions and `fixit TyLog` lines still link |
| openlabtwin | `scripts/export_tylog.py`, `import_form_ocr.py`, `storage_snapshot.py`, living docs | Own PR there together with PR 2. ADRs 0053 and 0054 keep the old name |

## Before launch

- [ ] Register anthorum.com, anthorum.app and anthorum.dev (Andre; they were free on 12 December 2026)
- [ ] Formal trademark search in the EU and Portugal (EUIPO TMview, INPI) and the US (USPTO)
- [ ] Reserve the name on GitHub, Google Play and the App Store
- [x] Approve the rename (2026-12-16)
