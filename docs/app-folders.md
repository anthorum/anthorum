# Where Anthorum keeps files

On a computer Anthorum works like a portable app: everything lives in **one
Anthorum folder** that the person picks on the first start (default
`Documents/Anthorum`). Copying that folder is a full backup; putting it on
another computer and choosing it there restores everything. Phones keep the
system's own folders.

```
Anthorum/
  System/        settings, vaults.json, database, backups, logs, cache
  Vault/         the first vault (other vaults can live anywhere)
```

The first-start sheet (`lib/widgets/anthorum_home_sheet.dart`, frame
`anthorum_home`) offers Documents › Anthorum, another folder (Anthorum makes
its `Anthorum` folder there), or an existing vault (settings still go in
Documents › Anthorum). A new vault then asks what it is for.

What stays outside the Anthorum folder, and why:

| What | Where | Why |
|---|---|---|
| The program | wherever it is installed (`%LOCALAPPDATA%\Anthorum\app` with the Windows launcher, `/Applications`) | it is the app, not your data |
| Pointer to a non-default Anthorum folder | `HKCU\Software\Anthorum\Home` (Windows), `defaults` key `AnthorumHome` of `org.anthorum.app` (macOS), `~/.config/anthorum/home` (Linux) | the app must find the folder before it can read it; absent for the default folder |
| Worker key mirror `keys.json` | machine folder | plain text: never inside a copy of the Anthorum folder (until the password lock lands, see below) |
| Developer tooling: installed Mac workers, CLI Typst copy, launchd job state, benchmark and persona output | machine folder | owner-only tools; launchd jobs cannot read `~/Documents` on macOS |
| Saved passwords | system password store | until the password lock lands |
| CLI command | `~/.local/bin/anthorum` (macOS, Linux) | the usual place for user commands |

The machine folder is the OS app folder: `~/Library/Application
Support/org.anthorum.app` (macOS), `%LOCALAPPDATA%\Anthorum` (Windows),
`~/.local/share/org.anthorum.app` (Linux). A normal user's machine folder
stays empty or holds only `keys.json`.

Code: `AppPaths` in `packages/anthorum_core/lib/src/app_paths.dart` (and
`tool/app_paths.py` for the Python workers) resolves the folders;
`lib/anthorum_home.dart` points Flutter's app-support and cache folders into
`System`, so plugins that store files follow, and holds back app-state writes
until the first-start choice is made. `ANTHORUM_HOME` overrides the Anthorum
folder and `ANTHORUM_APP_DIR` the `System` folder (tests, launchd jobs).

Inside a vault, device-local state lives in its hidden `.anthorum/` folder
(sync state, conflicts, undo, local history, locks; not synced,
`.sync-exclude.lst` keeps it out of the Nextcloud client). It was `.tylog/`:
opening the vault renames it once per device. A list the app wrote before
gains the `.anthorum` line; a hand-written one is left alone.

## Planned: password levels

1. Saved passwords move into `System/` as one file encrypted with an
   Anthorum password (age); each computer remembers the unlock key, so the
   password is typed once per computer or after a restore.
2. Backup writes one age-encrypted file of the whole Anthorum folder that only
   that password opens. Notes stay plain files while you work.

## Moving from earlier versions

| Old | New |
|---|---|
| OS app-support folder (`%APPDATA%\org.anthorum\Anthorum`, `~/Library/Application Support/org.anthorum.app`, `~/.local/share/org.anthorum.app`) | `System/` after the first-start choice (machine-only files stay); app-local vault paths in `vaults.json` follow |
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
| `~/Library/Logs/tylog-*.log` | `~/Library/Logs/Anthorum/*.log` (launchd job logs) |
| `~/.local/bin/tylog`, `~/.local/share/tylog` | removed by `make install-indexer` (it re-renders the cluster and indexer jobs first) |
| `<vault>/.tylog/` | `<vault>/.anthorum/` (on vault open) |
| scheduled task "TyLog persona night" | "Anthorum persona night" (`night_task.ps1 -Install` removes the old one) |

How the move happens: the desktop app moves the OS app-support folder into
`System/` once the Anthorum folder is settled, then the old `~/.tylog` files
(rename, or copy, check size, delete; an existing target is kept).
`anthorum clean-legacy` lists the same moves and what is left;
`--apply` does them. On the Mac, `make install-indexer` re-renders the jobs and
reinstalls the workers, then removes `~/.local/bin/tylog` and
`~/.local/share/tylog`. `~/.tylog` is deleted only when empty.

Folders made by hand during development (`persona-night`, `tylog-gliner`,
`TyLogBackups`, `TypstRAG` on the PC) are not created by the code; move or
delete them yourself.
