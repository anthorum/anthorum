> **Start here:** a new session (or a new Claude account) reads [`docs/plans/2026-12-13-account-handoff.md`](docs/plans/2026-12-13-account-handoff.md) first: working rules, what is done, in progress and open.

## Roadmap: one list

The vault board "Anthorum roadmap board" is the one list of planned work; `docs/plans/activity-plan.md` holds the detail of the same items under the same ids. Details: `docs/ROADMAP.md`, One list.
- Start work from it: `python3 tool/roadmap.py next` lists what can start, `python3 tool/roadmap.py show ID` prints one task with its section; never read the tracker whole. Anything the owner asks to do or a plan adds goes on it the same day: add ``- [ ] `G5` XX.1 text`` to the tracker (a unique id and a goal tag) and run `python3 tool/roadmap.py sync`.
- Before work starts, a task gets `done-when` and `files` (`docs/vault-format.md`, Tasks); one task = one session = one pull request.
- An idea, check or question the owner raises without a direct instruction to do it now (and not urgent) goes to Ideas instead: ``- [ ] `idea` ID.n text`` in the tracker section Ideas, the first column of the board. Do not build it. A planning session with the owner gives it a goal, links it to a feature or drops it; planned work comes first. Details: `docs/ROADMAP.md`, Ideas.
- Tick the tracker item in the pull request that finishes it, and run the sync. CI fails when the two differ (`tool/test_roadmap.py`).
- When the owner's vault is reachable, run `python3 tool/roadmap.py sync <board note>` on a fresh copy of the note and write it back only if the note has not changed meanwhile. Give an id to every task it lists.
- The repository is public: a private task keeps the tag `private` and stays in the vault.

## Look before building

Before planning or building something new, search GitHub for tools that already do it and compare them with what we have. Take the best practice, check the licence before copying any code, and write down what we took and what we left (`docs/research/`, and a note in the vault). Start from the comparisons already there. A bug fix needs none.

## Dev tooling

Cloud session (Linux) without Flutter: run `bash tool/cloud_setup.sh` once (under 2 minutes); it installs Flutter, Typst and the packages for `tool/explore.sh` and the tests.

### On-device profiling (Android)
On the P30, use only the isolated `org.anthorum.app.profiletest` package for device builds and measurements. Never install, uninstall, clear, or launch `org.anthorum.app` (the real app) or `org.tylog.tylog` (the old TyLog, until the owner removes it) during development; verify its recorded `firstInstallTime` remains unchanged before and after device work. The `.profiletest` app already has a real-vault copy for measurements.

For integration tests, prefer `flutter test integration_test/<test_file>.dart -d <device-id> --no-uninstall`. If the test requires a separately installed APK, build with the `.profiletest` suffix and run it with `adb install -r` plus `adb shell am instrument`; do not use `flutter drive` on phones that have the real app, because it can uninstall the production package. Keep profile measurements release-signed when the matching key is available:
```bash
cd android && ./gradlew :app:assembleProfile -PtylogProfileSuffix=.profiletest && \
  ~/Library/Android/sdk/platform-tools/adb -s <device-id> install -r app/build/outputs/apk/profile/app-profile.apk
```
Use this APK with DevTools or `integration_test/support/editor_frame_metrics.dart` for Flutter frame timings. `dumpsys gfxinfo` measures platform decor and cannot establish Flutter jank. Never use `svc power stayon` or `flutter drive` for device work.

Cold-start measurements: after `adb install -r` Android relaunches the isolated `.profiletest` app if it was in the foreground, so a following `am start` only reaches the running instance ("intent delivered to currently running top-most instance") and its `ANTHORUM_STARTUP` marks are not a cold start. Always `adb shell am force-stop org.anthorum.app.profiletest` and wait a few seconds before `adb shell monkey -p org.anthorum.app.profiletest 1`; enlarge the log buffer first on noisy phones (`adb logcat -G 16M`).

New UI and FigCraft move together: a new or changed screen, sheet or dialog updates its frame in `design/figcraft/specs/` (light and dark), `design/screens.json` and its screen test in the same change, and a new one is listed under `framed` in `design/screen_inventory.json` (`test/design/screen_inventory_test.dart` fails otherwise). Behaviour with no screen of its own (a sync rule, a merge) needs no frame. See `docs/design-system.md` → Design pipeline.

One list system: a new or changed list of content (files, notes, people, tasks) is a `ContentList` (`lib/table/content_list.dart`), never its own list with its own chips, sort or menus. See `docs/design-system.md` → `ContentList`.

One FigCraft file: `design/figcraft/tylog-screens.figcraft` on main, built only by `build.py all --save` from every spec. Never save it (or a copy) from a worktree or another folder; a spec or token change commits the spec plus `build.py audit --queue` output (`design/figcraft/rebuild-queue.txt`), which CI checks. See `design/figcraft/SPEC.md` → The one FigCraft file.

Persona fleet: `test/personas/<id>.yaml` personas walk the main screens in CI (`persona_screens_test.dart`) against a `known_findings` ratchet; a UI change that adds a finding fails until it is fixed or listed. Lenses and the Codex reviewer dispatch: `tool/persona_audit/README.md`.

Engineering policies and their local test gates live in [CONTEXT.md → Engineering rules](CONTEXT.md#engineering-rules); read them when changing startup, indexing, editor layout, sync, or release tooling.

### pxpipe (optional token-cost proxy)
`pxpipe-proxy` renders bulky context to images to cut token cost (~59-70% on dense workloads). It is a proxy, **not** a Claude Code skill, and can only be used at session launch:
```bash
npx pxpipe-proxy                                   # starts proxy on 127.0.0.1:47821
ANTHROPIC_BASE_URL=http://127.0.0.1:47821 claude   # in a new terminal
```
Caveat: imaging is lossy — byte-exact recall of long hex/IDs/secrets is imperfect, so keep those as text. Metrics log to `~/.pxpipe/events.jsonl`.

## Sessions
`/session:end` (plugin `session@berloga`) closes a session; `/session:continue` resumes. Task list: `docs/plans/activity-plan.md`. Handoffs: `docs/plans/YYYY-MM-DD-<topic>-handoff.md`. Project steps: `.claude/session-end.sh` (main fast-forwarded after the push). Work log: log each finished piece of work with Anthorum MCP `save_conversation` (mode summary: what, why, decision, PR; `date`, `project`; no personal names). If you don't, the `SessionEnd` hook `.claude/session-log.sh` logs the session's commits and PRs (docs/mcp.md → Work log).

## explore

For code questions (who calls X, what breaks if X changes, where X is declared, where type X is used, what a file imports and who imports it) run `tool/explore.sh <name | path | path#decl>` before grep. It maps this checkout from the files on disk (only the Dart SDK needed; about 9 s the first time, then 0.2 s, 3 s after an edit) and answers from the map with line numbers.
- Read the first line: `STALE` means the map is older than HEAD or mapped files have uncommitted edits. The script rebuilds when HEAD or tracked files change, so its map already holds your edits; trust a STALE line from a saved vault map less.
- "Word matches (not graph facts)" are hints from names and paths. Check them before you rely on them.
- Before a push, `tool/explore.sh --tests [FILE...]` lists the tests your change reaches through imports (default: everything changed since `origin/main`). Root tests go to stdout (`flutter test $(tool/explore.sh --tests)`), the commands for package tests to stderr. `all` means run every test; no output means no root tests, so do not run a bare `flutter test`. CI still runs everything.
- Free text, string literals, design JSON and widget internals are not in the map: use grep for those.
