# Where Anthorum keeps files

Rule: your notes live only in the vault. Everything else goes in the system's
own folders, which a normal user never has to open. Nothing is written loose
in the home folder.

| Kind | macOS | Windows | Linux |
|---|---|---|---|
| App folder (state) | `~/Library/Application Support/org.anthorum.app` | `%APPDATA%\org.anthorum\Anthorum` | `~/.local/share/org.anthorum.app` (`$XDG_DATA_HOME`) |
| Cache | `~/Library/Caches/org.anthorum.app` | `%LOCALAPPDATA%\Anthorum\cache` | `~/.cache/anthorum` |
| Logs | `~/Library/Logs/Anthorum` | `%LOCALAPPDATA%\Anthorum\logs` | `~/.local/state/anthorum` |
| Installed app (Windows launcher) | | `%LOCALAPPDATA%\Anthorum\app`, `open-inbox` | |
| CLI binary | `~/.local/bin/anthorum` | install folder | `~/.local/bin/anthorum` |

The app folder is the one Flutter's `getApplicationSupportDirectory` returns,
so the app, the CLI and the workers agree. Code: `AppPaths` in
`packages/anthorum_core/lib/src/app_paths.dart`, `tool/app_paths.py` for the
Python workers and tools. `ANTHORUM_APP_DIR` overrides the app folder (tests).

Inside the app folder:

| Path | What |
|---|---|
| `keys.json` | AI keys mirrored for the workers (owner-only, never synced) |
| `backups/<what>-<stamp>/` | backups from `anthorum heal --apply`, `repair-merges --apply` and repair tools |
| `workers/` | installed Mac workers (transcribe, enrich), `workers/lab/`, worker state and locks |
| `typst/` | the CLI's Typst package copy (`ANTHORUM_REPOSITORY_ROOT` for the jobs) |
| `cluster-state.json` | `anthorum cluster` run history |
| `dev/` | developer tool output: `gold/`, `asr-bakeoff/`, `heal-parity/`, `persona-night/` (Windows default), `status/` |
| database, `app_log.jsonl`, `fold_state.json`, `mounts/`, `github-outbox/` | app state (unchanged) |

Inside the vault, device-local state lives in the hidden `.anthorum/` folder
(settings, sync state, conflicts, undo, local history, locks; not synced,
`.sync-exclude.lst` keeps it out of the Nextcloud client). It was `.tylog/`:
opening the vault renames it once per device (`adoptLegacyVaultState`), and
an exclude file the app wrote before gains the `.anthorum` line (a hand-written one is left alone). A new vault's default folder is
`Anthorum` (an existing `TyLogVault` is kept).

## Old TyLog paths

| Old | New |
|---|---|
| `~/.tylog/keys.json` | `keys.json` |
| `~/.tylog/backups/` | `backups/` (merged) |
| `~/.tylog/gold`, `asr-bakeoff`, `heal-parity`, `w44-vault`, `status` | `dev/<same name>` |
| `~/.tylog/worker`, `~/.tylog/lab` | `workers/`, `workers/lab/` (reinstalled by `tool/install_worker.sh`, `tool/install_lab.sh`) |
| `~/.tylog-cluster-state.json` | `cluster-state.json` |
| `~/.tylog-enrich-state.json`, `~/.tylog-transcribe-state.json` | `workers/enrich-state.json`, `workers/transcribe-state.json` |
| `~/.tylog-enrich.lock` | deleted (`workers/enrich.lock` now) |
| `~/.tylog-screenshots-pull.log` | logs folder, `screenshots-pull.log` |
| `~/Library/Logs/tylog-*.log` | `~/Library/Logs/Anthorum/*.log` |
| `~/.local/bin/tylog`, `~/.local/share/tylog` | removed by `make install-indexer` (it re-renders the cluster and indexer jobs first) |
| `org.tylog.tylog` / `%APPDATA%\org.tylog\TyLog` app data | renamed on first start (`lib/legacy_data.dart`) |
| `<vault>/.tylog/` | `<vault>/.anthorum/` (on vault open) |
| scheduled task "TyLog persona night" | "Anthorum persona night" (`night_task.ps1 -Install` removes the old one) |

How the move happens:

1. The desktop app, on start, moves everything in the first part of the
   table that exists (rename, or copy, check size, delete). A target that
   already exists is kept and the old file stays. The keys move only once
   `~/.tylog/worker` is gone, because old workers still read them.
2. `anthorum clean-legacy` lists the same moves and what is left for a
   person to check; `anthorum clean-legacy --apply` does them.
3. On the Mac, `make install-indexer` re-renders the installed jobs to the
   new paths, reinstalls the workers if they were in `~/.tylog/worker`, then
   removes `~/.local/bin/tylog` and `~/.local/share/tylog`.
4. `~/.tylog` is deleted only when it is empty.

Folders made by hand during development (`persona-night`, `tylog-gliner`,
`TyLogBackups`, `TypstRAG` on the PC) are not created by the code; move or
delete them yourself.
