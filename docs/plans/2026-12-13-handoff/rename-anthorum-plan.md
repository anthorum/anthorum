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

Phase 1 is recommended now; phases 2 and 3 are optional and can wait or never happen.

1. **Phase 1, the visible name.** Change the name on screen, in installers, release files, store text, README, user manual and docs, plus the Three muses icon (`docs/brand/name-and-logo.md`). Keep the app ID, code names, Typst functions and vault folder. Existing installs update normally on every platform. About one pull request.
2. **Phase 2, the code names.** Rename the packages, classes and CLI (tylog to anthorum), keeping the old CLI name as an alias. No change for users.
3. **Phase 3, notes and vault.** Add anthorum.\* Typst functions beside the tylog.\* ones so old notes keep working, and move .tylog/ with an automatic migration. Changing the app ID is not recommended at all, since it would make every device install a separate new app.

## Before launch

- [ ] Register anthorum.com, anthorum.app and anthorum.dev (Andre; they were free on 12 December 2026)
- [ ] Formal trademark search in the EU and Portugal (EUIPO TMview, INPI) and the US (USPTO)
- [ ] Reserve the name on GitHub, Google Play and the App Store
- [ ] Approve Phase 1 so the rename pull request can start
