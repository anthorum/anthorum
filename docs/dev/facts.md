# Facts about machines, releases and the work log

Collected on 13 December 2026, corrected on 25 December. Check a fact before you build on it.

## Machines

- Mac (main; the real vault; release tags), Studio PC (Windows, local models), an Android phone for tests (only `org.anthorum.app.profiletest`), a small Linux machine that is always on.
- A cloud container: `bash tool/cloud_setup.sh` installs Flutter and Typst.
- `dart format` on a whole folder rewrites many unrelated files: format only the files you touched.

## Releases

- Device checks go before a new version: `python3 tool/roadmap.py status` starts with the built tasks that wait for a check, and `tool/release_check.py --release` says when the last version is less than three days old while such tasks wait. It is a word, not a stop: say why the version can't wait.
- `make release` on the Mac; run `tool/setup_typst_native.sh` first when `rust/` changed. Merge the release pull request right before the tag, or other merged work rides along. When the Android job gets a 429 from Maven Central, run it once more.
- A `release.yml` run on a branch is a full test build that publishes nothing. The Android updater (`lib/android_updater.dart`) needs the `.apk.sha256` asset or GitHub's own digest; a Google Play build leaves the updater out. Linux has none.
- Don't wait for GitHub's Macs: before the tag, run on our own Mac `tool/quiet.sh python3 tool/mac_release.py build COMMIT` with the full commit that gets the tag. It builds the Mac files, runs the golden pictures and the Mac integration tests, and puts the files in a draft release `mac-COMMIT` that `release.yml` takes and deletes. It leaves the real app alone, starts only with 20 GB free, stops itself below 8 GB and removes its own files at the end. Mac off, too full or a test red: no draft, and GitHub's Macs do the work as before. Mac tests that passed on GitHub on the same commit don't run again either.
- The two iPhone and iPad files always come from GitHub ([ios-legacy.md](../ios-legacy.md)) and join the release later, when a Mac was free.
- Our computers are never GitHub runners: the repository is public, so a stranger's pull request could run on them (`tool/test_mac_release.py` holds it).
- Before the readiness table, on the Mac: `python3 tool/release_check.py --fix --release`. `--fix` runs every update that a script can do (the lists in `design/`, `docs/commands.md`, the roadmap's copies, the saved FigCraft file) and has the plan read beside the code (`tool/plan_check.py`, below); commit what it changed. `--release` then says `BEHIND` for what a person or a session has to write: a new feature without a command or an agent tool, a guide that kept every word while its feature changed by 100 lines or more, waiting frames, a plan that nobody read beside the code since the last version, a website or a tutorial that does not show the last version, the packages on Typst Universe, an extension for VS Code or Zed that changed under the same version (`--fix` raises it) or is older in its store. `mac_release.py` runs it before it builds, `release.yml` before anything is published. Up to 0.54.0 only the commands and tools stop a release, after it all of them. Its lines are the row **Everything that follows the app**.
- The plan checks itself: `python3 tool/plan_check.py` on the Mac lets Claude and Codex read the open tasks beside the code, side by side, with the merged work that may belong to each. It ticks a task only when both say that it is finished; else its line says what is left. Only tasks whose line changed, or with new work near them, are read again: `plan_check.py due` names them for 0 tokens. It commits nothing: read `git diff` and what it prints under "A reader says less than the line", then open the pull request. `docs/roadmap/plan-check.json` keeps what was read at which commit; never edit it by hand.
- After a release that raised the version of an editor extension: Actions > **Stores** > Run workflow (`gh workflow run stores.yml`) puts the VS Code one in the VS Code Marketplace (Trusted Publishing for `stores.yml`, no key) and in Open VSX (secret `OVSX_TOKEN`). The Zed one is a pull request to `zed-industries/extensions` from a person's fork: the submodule `extensions/anthorum-lsp` at the release's commit, and in `extensions.toml` its version and `path = "editors/zed"`. A person tests it in Zed first and writes the pull request and the answers in their own words: Zed closes those of agents (its `AI_POLICY.md`). Neither is there yet (LSP.21).
- One thing may wait with a reason in a commit message: `May wait: guide of vaults, only moved to another file`. Every night the same check runs without `--release`: only commands and tools make the night red.
- No check covers these, a person does them: the upload to Google Play, the pictures in the website's guides, the newcomer round.
- The readiness table of a release has the row **Newcomer round**: who (a role, never a name), when, and what was found, or "not run" with the reason. The round is five jobs in twenty minutes with a person who has not used the app ([testing.md](testing.md), The newcomer round). The row **Newcomer role** below it is one goal at a time played by a model (`tool/persona_audit/README.md`): when, on which version, where it stopped.

## Work log

- On the Mac the Anthorum MCP (`save_conversation`) or the `SessionEnd` hook writes it ([mcp.md](../mcp.md), Work log). A cloud session has no vault: it hands the text to a session on the Mac.

## Decisions worth knowing

- Search is a place of its own beside Journal, Library and More (ADR 0011). Short commands write readable words (ADR 0005). Students from loan lines go to OpenLabTwin, never to person pages.
- Clipped GitHub articles are notes: don't map their repositories in bulk.
- A real vault holds about 14,000 notes: measure speed at that size.

## Finished experiments

- Left main on 25 December 2026, to a private archive of the owner, folder `experiments-2026-12-25` (with the paths they had here): the agent memory test, the comparisons of local models, the training of a small model, the measurements of search by meaning, and the Python link repairs that the app's own repairs replaced. Ask the owner for access. The last commit that holds them here is `db53ba3`.
- App code that nothing reached is in the same archive, folder `app-code-2026-12-25`: opening a PDF at a quoted place from Search, cutting a recording, and the test pages for sync. `removal.patch` there puts it back.
- An experiment that is over goes there too, not into `tool/`.
