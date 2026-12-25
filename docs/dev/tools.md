# Tools that need a word

Most scripts in `tool/` say in their first lines what they do, and `make help` or `python3 tool/<name>.py --help` lists the rest. This page has the ones that people looked for and did not find. Workers that read recordings: [../audio-transcription.md](../audio-transcription.md). Where installed copies and logs go: [../app-folders.md](../app-folders.md).

## Measure or find a fault

Run these in `packages/anthorum_core` as `dart run tool/<name>.dart`. They only read the vault. Use a test vault or a copy, and keep the output to yourself: it can hold page titles.

| Tool | Answers | Needs |
|---|---|---|
| `scan_repro <vault>` | Which file does the scan stop at? Prints the present file every 5 seconds | a vault folder |
| `search_index_memory <vault>` | How much memory do building and loading the search index take? Writes to a temporary folder | a vault folder |
| `enrich_bench <vault>` | How long does it take to decide all suggested links? | an index, and records in the old place `_system/enrich/mentions` |
| `enrich_check <vault> <day> ...` | What was decided for the names of these days (`2026-12-25`)? | the same |
| `cluster_explain <vault> [tag ...]` | Why are these tags one topic? | an index |
| `link_misses <vault> <gold.jsonl>` | Why was a name linked, or not? | rows from `anthorum eval-links` |
| `measure_corrections [vault]` | Does a correction reach an agent? | nothing; it makes its own vault |
| `mcp_tokens [vault]` | What does the MCP server cost an agent? | nothing; it makes its own vault |

A record in the present place (`_system/enrich/by-folder/`) is not seen by `enrich_bench`: a total of 0 decisions can mean that, and not a fault.

## Clean up a vault

These Python scripts change many notes at once. The app does the usual repairs by itself (Settings > Maintenance > Repairs, and `anthorum heal`); use a script only for a kind the app does not repair.

| Script | Does |
|---|---|
| `vault_dedupe.py` | Merges duplicate articles, or a list of pages you approved |
| `vault_filenames.py` | Gives files names that fit their titles |
| `vault_article_titles.py` | Better titles for saved articles; needs the article pipeline's folder in `PIPELINE_SRC` |
| `vault_virtual_pages.py` | Makes pages that several notes link to but that do not exist |
| `dead_links.py`, `dead_link_repair.py`, `plain_names.py` | Sort broken links by cause, and repair the certain ones |

The same steps for all of them:

1. Quit Anthorum. The scripts refuse to write while it runs.
2. Run without `--apply`. This prints the plan and changes nothing.
3. Read the plan, then run it again with `--apply` and a new folder for `--backup`. Where there is a `--manifest`, give that too.
4. Open Anthorum and look at Settings > Maintenance > Problems.

To undo, use `--revert <manifest>` where the script has it, otherwise copy the files back from the backup folder.

## Workers and jobs

| What | Start | Notes |
|---|---|---|
| Suggested fixes for pages that do not compile (`format_fix_worker.py`) | `uv run python tool/format_fix_worker.py --vault <vault> [--limit 5]` | Reads the newest health report and the model under `tasks.format` in `_system/settings/ai.json`. Writes proposals to `_system/format/proposals/`; the app asks before it changes a line |
| Lab catalogue and loans (`lab_sync.sh`) | `tool/lab_sync.sh`, then `tool/lab_sync.sh --apply --staff-id <n>` | The first form only prints. Needs the OpenLabTwin repository (`OLT_REPO`) with its `.env`, and the installed `anthorum` command. `ANTHORUM_VAULT` names the vault |
| Jobs that macOS starts | `tool/launchd/install.sh [cluster enrich indexer lab roadmap-sync]`, then the `launchctl bootstrap` line it names | Writes the job files, does not start them. The transcription job has no template: see the audio guide |
| Mac copy of the workers | `tool/install_worker.sh` | Run it again after every change to a worker: the jobs run the installed copy |
| Text of new screenshots, on a Mac (`tool/screenshots_launchd/`) | `tool/screenshots_launchd/install.sh` | Every 15 minutes, and only with new pictures, with Ollama running and with `_system/settings/ai.local.json` in the vault. Needs the screenshot scripts in the Nextcloud folder. To stop: `launchctl bootout gui/$UID/org.anthorum.screenshots`, then remove its file from `~/Library/LaunchAgents` |

## Test the app on a phone with Maestro

`.maestro/run.sh <adb serial> <output folder>` runs the flows `01` to `07` (cold start, a line, a new page, search, an article, the theme, a sync error) on a phone. It needs Maestro, Java 17 and the test app `org.anthorum.app.profiletest`; it stops when any other app is in front and never clears data. Flow `03` leaves a page in the test vault. For flow `07` the fields are tapped by position, so a new layout can break it. Read [devices.md](devices.md) before you connect a phone.

## Environment variables

| Variable | Effect |
|---|---|
| `ANTHORUM_HOME` | The Anthorum folder |
| `ANTHORUM_APP_DIR` | Its `System` folder |
| `ANTHORUM_VAULT_DIR` | The first vault, when none is known yet |
| `ANTHORUM_ENGINE` | Path of the Typst engine for the command line |
| `ANTHORUM_REPOSITORY_ROOT` | Where the command line finds `typst/` when it is not beside it |
| `ANTHORUM_LAUNCHER` | Set by the Windows launcher; do not set it yourself |
| `ANTHORUM_MULTI_INSTANCE=1` | Linux: allow a second window of the app, for development |
| `FLUTTER_LINUX_RENDERER=opengl` | Linux on X11: draw with OpenGL. The app uses the software renderer there, because OpenGL filled only a quarter of the window |
| `ANTHORUM_IMPELLER=1` | Linux: use Impeller, only together with OpenGL |

On Linux the app prints lines that start with `ANTHORUM_GTK` (window size and scale); send them with a report about a wrong window size. A build with `--dart-define=ANTHORUM_JANK=true` prints slow frames as `ANTHORUM_JANK` lines.

## Start a recording from outside (Android)

`am start -a org.anthorum.app.RECORD` opens the app and starts a recording, as the tile and the shortcut do. An automation app can send the same intent.

## The Mac menu

The menu at the top of the screen is `macos/Runner/Base.lproj/MainMenu.xib`, the standard one from Flutter. The menu of the icon in the menu bar is made in `macos/Runner/AppDelegate.swift`.
