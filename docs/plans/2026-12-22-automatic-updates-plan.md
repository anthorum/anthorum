# Tools, roadmap and docs stay current by themselves (G11) (2026-12-22)

Owner, 22 Dec 2026: command line, MCP server, roadmap, website and documentation stay up to date without anybody thinking of it. Tracker: FAST.28, FAST.30, FAST.31, FAST.32, FAST.33. Each part below says what must be true at the end. The parts are built side by side, so keep to the files named.

## What others do

| Project | Take | Leave |
|---|---|---|
| [black's changelog check](https://github.com/psf/black/blob/main/.github/workflows/changelog.yml) and [pylint's](https://github.com/pylint-dev/pylint/blob/main/.github/workflows/changelog.yml) | a pull request without a changelog entry fails, with one named way out | a label as the way out: nobody sees why. We ask for a reason in words |
| changelog fragments, one file per change | no merge conflicts in the changelog | not now: release tooling and the website read `CHANGELOG.md` |
| Generated reference pages (`go generate`, then a comparison) | the page is made from the same table the program uses, and a test compares | - |
| [Backlog.md](https://github.com/MrLesk/Backlog.md), [beads](https://github.com/steveyegge/beads) | the plan lives in git, next to the code | their board lives in the repository; ours is the vault's, with private tasks |
| Two-way file sync | a third copy, the last state both sides agreed on, tells who changed what | a silent "last one wins" |

The gap this closes: none of them keeps a private board and a public copy equal while holding back what is private.

## FAST.30 The roadmap syncs by itself

Files: `tool/roadmap_sync.py`, `tool/test_roadmap_sync.py`, `tool/launchd/`, `docs/dev/roadmap-sync.md`. every 15 minutes on the Mac: compare the vault board, the copy on main and the last agreed copy, field by field. Changes made in the repository go into the vault note; changes made in the vault go into one pull request, which the job merges when its checks are green. It stops, changes nothing and says so when both sides changed the same field of a task. Only known fields of tasks that the tracker names leave the vault; new text outside tasks is held back.

## FAST.28 The tools follow the app

Files: `packages/anthorum_core/lib/src/cli_install.dart`, `bin/anthorum.dart` (only `--version`), `bin/mcp.dart` (only `_serverInfo`), the release workflow, `Makefile`. `anthorum --version` and the MCP server say the app's version; the app replaces an old separate copy after a backup.

## FAST.33 A pull request that changes the app says so

Files: `tool/pr_notes.py`, `tool/test_pr_notes.py`, one step in the job `tools` of `.github/workflows/ci.yml`, a short section in `AGENTS.md`. Python standard library only.

- App change = a changed file under `lib/`, `typst/`, `packages/*/lib/`, `packages/*/bin/`, `packages/*/src/`, `packages/*/rust/src/`, `android/`, `ios/`, `macos/`, `linux/`, `windows/` or `assets/`. Tests, docs, design, tools and workflows are not.
- An app change needs at least one added line in `CHANGELOG.md`, or a line `No user change: <reason>` in the pull request's description or in a commit message of the pull request. An empty reason does not count.
- Guides: one table in the script maps paths (globs) to the guide page that describes them. Only clear cases, taken from what the guide says: for example the MCP server and `docs/mcp.md`, sharing and `docs/sharing.md`, the folders and `docs/app-folders.md`, editors and `docs/editors.md`, the note format and `docs/vault-format.md`, the graph and `docs/graph-format.md`, extension packs, backup, audio transcription, phone sync trouble. Read the guides to fill it. A test checks that every glob matches a file and every guide exists.
- When a mapped file changed and its guide did not, the check fails and names both, unless the description or a commit message has a line `Guide unchanged: <reason>`.
- `python3 tool/pr_notes.py --base <ref>` runs it anywhere from git alone. In CI, only for `pull_request` events, it also reads the live description through the GitHub API (`GITHUB_TOKEN`, `GITHUB_REPOSITORY`, the number from `GITHUB_EVENT_PATH`), so that re-running the job after an edit of the description is enough. The API failing falls back to the event's description. The checkout in that job needs enough history for the pull request's commit messages. A description is untrusted text: never put it in a shell command.
- The failure message says in plain words what to add and shows both ways out. The step comes before the slow test step.

## FAST.32 Tool and command pages come from the code

Files: `packages/anthorum_core/bin/anthorum.dart` (the help text), `packages/anthorum_core/lib/src/command_docs.dart`, `packages/anthorum_core/tool/command_docs.dart`, `packages/anthorum_core/test/command_docs_test.dart`, `docs/mcp.md`, `docs/commands.md`, `site/hugo.toml`, `site/layouts/` if needed, `.github/workflows/site.yml` (paths only).

- The help text becomes one constant table: for each command its name, usage lines and one or more help sentences, in groups (vault, notes, sharing, graph and memory, packs, checks, editors). `anthorum --help` prints from it, with each explanation under its own command (today some are under the wrong one). Every command in the `switch` of `runTylog` is in the table and the other way round; a test checks that. Keep usage and meaning of every command; write a plain sentence for those without one, after reading what it does.
- `docs/commands.md` is generated completely from that table, with a first line that says so and how to make it again.
- In `docs/mcp.md` the table under "Available tools" is generated from `mcpTools` between two marker comments: name, arguments with type and whether required, and the tool's own description. What the hand-written table says beyond that moves unchanged below it, under "Details", one paragraph per tool. Lose nothing.
- `dart run tool/command_docs.dart` in `packages/anthorum_core` writes both; the test fails when a file differs and names this command.
- The website gets the page "Commands" at `/commands/` from `docs/commands.md` through a Hugo module mount, plus a menu entry, and `site.yml` also runs when that file changes. `docs/commands.md` needs the front matter for that. Mounts replace the defaults, so list the default folders too.
- Do not change the MCP server's behaviour.

## FAST.31 Every feature has its doors

Files: `packages/anthorum_core/test/doors_test.dart`, `packages/anthorum_core/test/graph_doors_test.dart` (its table moves into the new file, then it goes).

- One table of features. Each names the source files in `packages/anthorum_core/lib/src/` that hold it, its command (or none), its MCP tool (or none), and a reason in words for each one that is missing.
- Every Dart file under `packages/anthorum_core/lib/src/` is named by exactly one feature, or is in a list of helper files with a reason of a few words. So a new file fails the test until somebody decides.
- Every feature map `test/features/*.yaml` of the app is named by at least one feature, also those whose code is only in the app.
- Named commands exist in the command line and named tools in `mcpTools`. The checks of the graph table stay.
- Reasons are true and short: "device only: needs the camera", "no agent needs it", or "missing: FAST.27" when the tracker already plans the door. Read the code before you write one; "missing" without a task is allowed only as "missing: no task yet", and the answer lists those.
- No change outside the tests.
