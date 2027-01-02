# Where Anthorum keeps files

On a computer Anthorum works like a portable app: everything lives in **one
Anthorum folder** (`Documents/Anthorum` unless the person
changes it on the first start). Copying that folder is a full backup; putting it on
another computer and choosing it there restores everything: `vaults.json` keeps
where the folder was (`folder`), so the vaults inside it are found at the new
place, also after a restored backup. Phones keep the
system's own folders.

```
Anthorum/
  System/        settings, vaults.json, database, backups, logs, cache,
                 bin/ (the command-line tool)
  Vault/         the first vault (other vaults can live anywhere)
```

The start page (`lib/widgets/start_page.dart`, frames `start_page`,
`start_page_desktop`, `start_existing_sheet`) is the first thing a new person
sees, on every device:

- **Start writing** makes an empty first vault and opens today's page: `Vault/`
  in the Anthorum folder on a computer, a vault in app storage on a phone. It
  asks nothing about vaults, folders or extensions; an extension
  appears with its first content (`extensionsUsed`).
- **Show me how it works** makes the same first vault and then opens the
  tutorial, which lives in app storage (`docs/sample-vault.md`).
- **I already use Anthorum** (or **I have pages or an invitation**) asks where the notes are: on another device (opens
  Add device), in a box someone shares (scans its code and puts that box beside
  the empty first one), in Nextcloud (opens the sign-in) or in a folder on this device
  (a vault, or a copied Anthorum folder with its `System/`; not on iPhone).
- On a computer one line says where everything is saved, with **Change** for
  another place (Anthorum makes its `Anthorum` folder there).

Closing a folder picker returns to the page, and nothing is written before a
choice. A phone shows the page again when its last vault is gone.

What stays outside the Anthorum folder, and why:

| What | Where | Why |
|---|---|---|
| The program | wherever it is installed (`%LOCALAPPDATA%\Anthorum\app` with the Windows launcher, `/Applications`) | it is the app, not your data |
| Pointer to a non-default Anthorum folder | `HKCU\Software\Anthorum\Home` (Windows), `defaults` key `AnthorumHome` of `org.anthorum.app` (macOS), `~/.config/anthorum/home` (Linux); choosing a folder fails with a message when it can't be written | the app must find the folder before it can read it; absent for the default folder |
| Worker key mirror `keys.json` | machine folder | plain text for the Mac workers: never inside a copy of the Anthorum folder. Each key is under `<server id> <address>`, so it goes to that address only; to a server on the internet only over https |
| The name of this computer for the command line and for error reports, `cli-device-id` | machine folder | a copy of the Anthorum folder or of a vault on another computer needs a name of its own |
| Hashes of the key and the tokens of the [online door](mcp.md#online-door), `mcp-door/` (owner-only) | machine folder | a vault syncs and is shared; the key belongs to this computer |
| Developer tooling: installed Mac workers, CLI Typst copy, launchd job state, benchmark and persona output | machine folder | owner-only tools; launchd jobs cannot read `~/Documents` on macOS |
| Saved passwords | system password store | always kept there too; with an Anthorum password also locked inside `System/` (see Passwords) |
| Damaged `vaults.json`, `keys.json` or `secrets.json` | the same folder, `<name>.corrupt-<time>` | an unreadable list is put aside under a name of its own, never written over |
| Saved passwords the password store refuses | machine folder `secrets.json` (owner-only) | the Mac build is signed ad hoc, so the macOS keychain refuses its writes; a Linux session may have no keyring. Without this file the Nextcloud password and the peer-to-peer device key were lost at every restart |
| CLI command name | link `~/.local/bin/anthorum` → `System/bin/anthorum` (macOS, Linux); `System\bin` on the user `Path` (Windows) | a terminal finds commands only there; the tool itself is in `System/bin` |

The machine folder is the OS app folder: `~/Library/Application
Support/org.anthorum.app` (macOS), `%LOCALAPPDATA%\Anthorum` (Windows),
`~/.local/share/org.anthorum.app` (Linux). A normal user's machine folder
stays empty or holds only `keys.json` and `cli-device-id` (and `secrets.json` where the
password store refuses writes, and `mcp-door/` once the online door has a key).

Code: `AppPaths` in `packages/anthorum_core/lib/src/app_paths.dart` (and
`tool/app_paths.py` for the Python workers) resolves the folders;
`packages/anthorum_ui/lib/anthorum_home.dart` points Flutter's app-support and cache folders into
`System`, so plugins that store files follow, and holds back app-state writes
until the choice on the start page is made: every app-support or cache path request,
the database's included, waits for it. A `System` folder that holds only
`tylog.db` files does not count as chosen (0.43.0 opened the database early);
`adoptPreviousSupport` then puts such an early database aside when the old
folder has a larger one. `ANTHORUM_HOME` overrides the Anthorum
folder and `ANTHORUM_APP_DIR` the `System` folder (tests, launchd jobs).

Inside a vault, device-local state lives in its hidden `.anthorum/` folder
(sync state, conflicts, undo, local history, locks; not synced,
`.sync-exclude.lst` keeps it out of the Nextcloud client). It was `.tylog/`:
opening the vault renames it once per device. A list the app wrote before
gains the `.anthorum` line; a hand-written one is left alone.

## Command line

The desktop app ships the command-line tool in its bundle
(`Anthorum.app/Contents/Resources/cli`, `cli/` beside `anthorum.exe` or the
Linux binary): `anthorum`, `anthorum-engine`, `typst/`, `skills/` and a
`VERSION` file. On every start, once the Anthorum folder is settled, the app
copies it to `System/bin` when the two `VERSION` files differ (through
`bin.new`, so a cut copy never leaves half a tool), then makes `anthorum` a
terminal command: a link `~/.local/bin/anthorum` on macOS and Linux (a
separate copy there would stay old, so it moves to `System/bin-replaced` first), `System\bin` added to the user `Path` on Windows (no admin rights, entries such as `%USERPROFILE%` stay as written; new
terminals see it). Development runs have no bundled CLI and skip this. The
separate CLI downloads stay for computers without the app.

Code: `syncBundledCli`, `putCliOnPath` in
`packages/anthorum_core/lib/src/cli_install.dart`; `lib/cli_setup.dart` runs
them off the UI thread. The release workflows copy the CLI into the bundle
(macOS re-signs it ad hoc after the copy).

## File previews

A note's page 1 shows as its file icon, and as a quick preview where the
system has one. One renderer does it on every OS: `anthorum-engine thumbnail
<note.typ> <out.png> --size N` (`packages/anthorum_engine/src/thumbnail.rs`;
offline, embedded and vault fonts only; the vault root is the nearest folder
above the note with `.anthorum`, the old `.tylog` or `_system`, the same on every
system). A home folder is never a vault.
Previews and icons read only plain files inside the vault, never hidden
ones, also where a link leads to one.

| | Quick preview | File icons |
|---|---|---|
| macOS | Quick Look (space bar): `macos/TypstQuickLook`, all pages | Quick Look thumbnail: `macos/TypstThumbnail`; both read only the files the note uses |
| Windows | Explorer preview pane (Alt+P): page 1 | Explorer thumbnails |
| Linux | none on Xfce (GNOME Sushi not wired) | `.thumbnailer` entry: Thunar (tumbler), Nautilus, Nemo, Caja |

The Mac extensions are inside the app and compile in process
(`libtypst_flutter.a`). On Linux the app writes
`~/.local/share/thumbnailers/anthorum.thumbnailer` (runs the engine from
`System/bin`) and the `text/x-typst` type for `*.typ`
(`installLinuxThumbnailer`). On Windows `tool/windows_shell` builds
`anthorum_shell.dll`, a per-user COM server (thumbnail provider and preview
handler, both running the engine from `System\bin`); the app copies it to
`System\shell\<version>\` (Explorer keeps a loaded DLL locked, so never
`bin`) and runs `regsvr32 /s` on it, which writes only HKCU
(`installWindowsShell`). A note that does not compile keeps the plain icon;
the preview pane says so. Nothing undoes this when the app's folder is
deleted by hand: run `regsvr32 /u` on that DLL first.

## Passwords and encrypted backup

Settings › Sync › Lock and backup (computers only,
`lib/widgets/settings/folder_lock_page.dart`, frames `settings_folder_lock`,
`anthorum_password_set`, `anthorum_password_unlock`):

1. **Anthorum password** (saved passwords in the folder). Setting it makes a
   folder key and stores three files in `System/`: `lock.recipient` (public
   age key), `lock.key.age` (the secret key, locked with the password, age
   scrypt) and `passwords.age` (every saved password, locked to the folder
   key). Saved passwords still go to the computer's keychain as well; each
   change is also written to `passwords.age`, so a copy of the folder carries
   them. The computer keeps the unlocked folder key in its keychain (or in
   `secrets.json` when the keychain refuses it): the password is asked once per
   computer (a copied or restored folder asks at
   start; Cancel skips it for that start). The peer-to-peer device key never
   travels. Forgetting the password loses only the saved passwords, never
   notes. When the keychain does not answer while the password is set, the page
   says that what only it holds is not in the folder yet. Remove Anthorum password first keeps every one of them on this
   computer (its keychain, or `secrets.json`; a value already here wins over
   the folder's) and reads it back; when one can't
   be kept, the lock and the folder's copy stay and the page says why.
2. **Encrypted backup**: Make encrypted backup writes one
   `Anthorum-backup-<date>.age` file of the whole Anthorum folder (a tar
   inside age, passphrase chosen at backup time; `System/cache` left out).
   Notes stay plain files while you work; only the backup is encrypted. It
   opens with the official tool too: `age -d backup.age > backup.tar`.
   Restore encrypted backup unpacks it into a new `Anthorum restored` folder
   and can make it the Anthorum folder from the next start. It says so when
   the backup is damaged and files are missing (backups made up to 0.50.1
   cut names over 100 bytes, about 45 Cyrillic letters); the files after a
   damaged part come back too. An open copy in the system's temporary folder
   that a stopped backup, restore or sync left is removed at the next start of
   the app (computers only). Vaults kept outside the Anthorum folder are not
   in the backup.

Code: `FolderLock`, `writeEncryptedBackup`, `restoreEncryptedBackup` in
`packages/anthorum_core/lib/src/folder_lock.dart` (streamed through
`ageEncryptFile` / `ageDecryptFile`, so a large folder never sits in
memory); `packages/anthorum_ui/lib/folder_secrets.dart` ties the lock to the app's secure storage.

## Moving from earlier versions

| Old | New |
|---|---|
| OS app-support folder (`%APPDATA%\org.anthorum\Anthorum`, `~/Library/Application Support/org.anthorum.app`, `~/.local/share/org.anthorum.app`) | `System/` after the start page (machine-only files stay); app-local vault paths in `vaults.json` follow |
| `Documents/vaults.json` | `System/vaults.json` |
| `org.tylog.tylog` / `%APPDATA%\org.tylog\TyLog` | renamed first (`lib/legacy_data.dart`), then as above |
| `~/.tylog/keys.json` | machine folder `keys.json` |
| `~/.tylog/backups/` | `System/backups/` (merged) |
| `~/.tylog/gold`, `asr-bakeoff`, `heal-parity`, `w44-vault`, `status` | machine folder `dev/<same name>` |
| `~/.tylog/worker`, `~/.tylog/lab` | machine folder `workers/`, `workers/lab/` (reinstalled by `tool/install_worker.sh`, `tool/install_lab.sh`) |
| `~/.tylog-cluster-state.json` | `System/cluster-state.json` |
| `~/.tylog-enrich-state.json`, `~/.tylog-transcribe-state.json` | machine folder `workers/` |
| `~/.tylog-enrich.lock` | deleted |
| `~/.tylog-screenshots-pull.log` | `System/logs/screenshots-pull.log` |
| `~/Library/Logs/tylog-*.log` | stay; the reinstalled launchd jobs write to `~/Library/Logs/Anthorum/` |
| `~/.local/bin/tylog`, `~/.local/share/tylog` | removed by `make install-indexer` (it re-renders the cluster and indexer jobs first) |
| `<vault>/.tylog/` | `<vault>/.anthorum/` (on vault open) |
| scheduled task "TyLog persona night" | "Anthorum persona night" (`night_task.ps1 -Install` removes the old one) |

How the move happens: the desktop app moves the OS app-support folder into
`System/` once the Anthorum folder is settled, then the old `~/.tylog` files
(rename, or copy under a `.part` name, check size, rename, delete; an existing target is kept).
`anthorum clean-legacy` lists the same moves and what is left;
`--apply` does them. On the Mac, `make install-indexer` re-renders the jobs and
reinstalls the workers, then removes `~/.local/bin/tylog` and
`~/.local/share/tylog`. `~/.tylog` is deleted only when empty.

Folders made by hand during development (`persona-night`, `tylog-gliner`,
`TyLogBackups`, `TypstRAG` on the PC) are not created by the code; move or
delete them yourself.

## A deleted vault

The vault's folder is renamed into a hidden folder `.anthorum-deleted` beside it
(never inside another vault), so nothing is copied and nothing leaves the disk.
`deleted.json` beside `vaults.json` records it. After 30 days it is removed;
nothing is removed when the clock went backwards or that record is damaged. An
Android folder picked through the system cannot be renamed and is deleted at
once. A vault whose folder holds another listed vault is not deleted: the
question says which one to delete or move first. Code: `lib/vault_bin.dart`.

## A deleted trip, project, book or page

One page is kept the same way (a screenshot is not: its picture goes too). Before
the first file goes, all of them are copied to
`<vault>/.anthorum/undo/thing-<microseconds>/`, which never syncs: `files/` holds
them, `thing.json` names them, and `deleting` stands there until the last one is
gone. When a vault opens and finds `deleting`, everything is put back. After 30
days the folder is removed. Code: `lib/thing_bin.dart`, `lib/thing_delete.dart`.
