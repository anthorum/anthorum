# Nextcloud remote folder + default vault name (plan, 2026-12-18)

Owner, after the 0.44.0 clean install: the vault moved out of `~/Nextcloud/TyLogVault` into
`~/Documents/Anthorum/Vault`; the app's own Nextcloud sync and P2P replace the desktop client
(the Mac client can crash, the PC can't install it). Plan only, nothing built yet.

## What happens today

- Connect Nextcloud: "Remote folder" is a free-text field, default `TyLogVault`
  (`lib/nextcloud_sync.dart:48`, `lib/widgets/nextcloud_connect_dialog.dart:41`), helper
  "Created inside your Nextcloud files." A typo silently creates a new empty folder on the server.
- First start on a computer creates `~/Documents/Anthorum/Vault` without asking
  (`lib/vault_registry.dart` first-load, `AppPaths.firstVault`); Android asks for a folder.
- `lib/vault.dart:615`: a new vault is named `Anthorum`; a `TyLogVault` made before the rename stays.

## Decisions to make

1. Remote folder picker: list the account's folders after sign-in (WebDAV PROPFIND depth 1), pick one
   or "New folder"; keep text entry as a fallback. Show file count / last change so the right one is
   obvious. Recommended: yes, it prevents the empty-folder typo and a second vault on the server.
2. Default remote folder name for a new vault: `Anthorum` (matches the app) vs keep `TyLogVault`.
   Recommended: default `Anthorum` for new connections only; existing configs keep their folder.
   Never rename the server folder automatically (phone + other devices point at it).
3. Renaming the existing server folder `TyLogVault` -> `Anthorum`: only as an explicit owner action,
   all devices re-pointed in the same step; otherwise leave it.
4. Desktop first start: ask (create new / choose existing / connect Nextcloud) like Android, instead
   of creating `Documents/Anthorum/Vault` silently.

## Checks for whoever builds it

- Frames in `design/figcraft/specs/` (light + dark) + `design/screens.json` + screen tests for the
  picker and the desktop first-start sheet.
- Sync safety: picking a different remote folder on a vault that already synced must not delete or
  re-upload everything (mass-wipe guard, cursor reset).
