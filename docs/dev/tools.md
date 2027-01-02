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

The app does the repairs by itself (Incoming > Did by itself, and `anthorum heal`). The older scripts that changed many notes at once (`vault_*.py`, `dead_link*.py`, `plain_names.py`) have done their work and left the repository on 25 December 2026; they only knew the old note header.

## Workers and jobs

| What | Start | Notes |
|---|---|---|
| Lab catalogue and loans (`lab_sync.sh`) | `tool/lab_sync.sh`, then `tool/lab_sync.sh --apply --staff-id <n>` | The first form only prints. Needs the OpenLabTwin repository (`OLT_REPO`) with its `.env`, and the installed `anthorum` command. `ANTHORUM_VAULT` names the vault |
| Jobs that macOS starts | `tool/launchd/install.sh [cluster enrich indexer lab roadmap-sync transcribe]`, then the `launchctl bootstrap` line it names | Writes the job files, does not start them. `tool/install_worker.sh` starts enrich and transcribe |
| Mac copy of the workers | `tool/install_worker.sh` | Run it again after every change to a worker: the jobs run the installed copy |

## Questions about the code

| Question | Command |
|---|---|
| Where is a name or a text, who uses it? | `git grep -n` |
| Which code does nobody use? | `tool/explore.sh --dead [PATH...]` |
| Which files import each other in a circle? | `tool/explore.sh --cycles` |
| Which tests does this change need? | `tool/explore.sh --tests [FILE...]` |
| What has an audit read, and what not? | `tool/explore.sh --audit` ([audit.md](audit.md)) |
| How do the parts fit together? | [../parts.md](../parts.md); `python3 tool/parts_picture.py` writes it again after a change to a package, the feature list or a folder of a box |
| How are two features connected, file by file? | `python3 tool/parts_check.py path search sync_dash` ([parts-check.md](parts-check.md)) |
| What did the owner decide? | `python3 tool/brief.py ["words"]`; the decisions are private and come from the vault or its exported copy ([../mcp.md](../mcp.md)) |

## Before a push

`tool/hooks/pre-push` runs the checks of CI that need seconds (import cycles, bad habits, words, the roadmap, private data, the design queue) and stops the push when one fails. `tool/brief.py` and `tool/cloud_setup.sh` turn it on for every work tree of the checkout, unless the checkout has its own `core.hooksPath`. The changelog and guide lines are only a reminder there, because the reason may stand in the pull request. Skip it once with `git push --no-verify`.

## Test the app on a phone with Maestro

`.maestro/run.sh <adb serial> <output folder>` runs the flows (cold start, a line, a new page, an article, the theme) on a phone. It needs Maestro, Java 17 and the test app `org.anthorum.app.profiletest`; it stops when any other app is in front and never clears data. Flow `03` leaves a page in the test vault. Read [devices.md](devices.md) before you connect a phone.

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

The menu at the top of the screen is `macos/Runner/Base.lproj/MainMenu.xib`, the standard one from Flutter. The menu of the icon in the menu bar is made in `macos/Runner/AppDelegate.swift`. The same file holds the activity that keeps App Nap away while the app indexes, syncs, saves or exports; `lib/stay_awake.dart` counts the jobs.
