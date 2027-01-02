Start: `python3 tool/brief.py [task id or words]` prints the plan and all the owner's decisions, or one task and the decisions that match. Follow them; they are private: never copy them into this repository, a pull request or a commit message.

## Working rules

- Don't wait for green: after opening your PR, turn auto-merge on and end the turn (cloud: `gh api -X PUT repos/anthorum/anthorum/pulls/N/ccr/auto_merge -f merge_method=merge`; Mac: `gh pr merge N --auto --merge`). GitHub merges when `test` passes; come back for a failure or a conflict (a conflicting PR gets no CI), then report. Checks already green: merge it yourself. A real-device check is needed: no auto-merge, ask. Auto mode blocks a merge: ask once, cite this rule. The Pictures check (goldens on a Mac) blocks no merge: a real difference is fixed in the same pull request, "not acquired by Runner" is ignored.
- A failed night comes first: when `tool/brief.py` starts with "NOBODY HAS IT", write on that issue that you take it and repair it before other work. The same for "NOBODY HAS THEM", faults between parts (`docs/dev/parts-check.md`).
- Run tests, analyze and builds as `tool/quiet.sh <command>`: a pass prints its last lines, a failure prints in full, the whole output goes to a file.
- No release per small fix; release per goal. Inside a scope the owner set, merge, push and tag without more approval (post a readiness table first, as information).
- Public repository: no real family or student data, journal-trained model weights or secrets. Made-up names in tests, `example.org` addresses; "the owner", not a name.
- Answer the owner short and simple (no code review), status as a table. Long work: one line every 15 minutes, `<wave or PR + name> · 00/00 done · ETA 14 min ~HH:MM` (Lisbon). Hide tasks dated to a later day.
- Plans, research, audits, briefs and reports go to the vault as notes, never into `docs/` (public; `tool/public_files.py` fails on one). Its Hermes folder and thesis notes are read only.

## Pull requests say what changed

Run `python3 tool/pr_notes.py --base origin/main` before a push; CI runs it too. It says what is missing: a line in `CHANGELOG.md`, a guide, a test, the feature of a new file, a frame. A way out (`No user change: <reason>`, `Guide unchanged:`, `No test:`) goes in the pull request's description or a commit message. A repair's test fails without the repair.

Code also says what the work found and learned, in a commit message (`docs/dev/lessons.md`; `python3 tool/lessons.py --check origin/main`): `Found: ID.n` (first `python3 tool/lessons.py found "one line"`) and `Learned: <one sentence>`; `nothing` is an answer to both. Never private.

## Workers: save this session's tokens

Plan, join and answer here; hand out the rest, in this order: the owner's personal Claude on the Mac, Codex, and the local model for plain text. One line, run on the Mac: `python3 tool/worker.py "task or ID" [--branch claude/... --check "command"]`. Read `docs/dev/workers.md` before the first hand-over. Changes under about 20 lines: do them yourself.

## Devices

Never install, uninstall, clear or launch `org.anthorum.app` or `org.tylog.tylog` during development. Use only `org.anthorum.app.profiletest`. Never `flutter drive`. Read `docs/dev/devices.md` before any device work or work on the Mac.

## Roadmap: one list

The vault board "Anthorum roadmap board" lists all planned work; `docs/plans/activity-plan.md` holds the detail under the same ids. Read `docs/ROADMAP.md` (One list, Ideas, Working rules) before you add, plan or sync work.
- Three lists: Now (being built), Next (ten at most), Later (the rest, read only when Now is empty). `python3 tool/roadmap.py next` prints them, `move ID now|next|later` moves a task when you start or plan it, `status` is the table for the owner, `show ID` prints one task. `merged` names open tasks that merged work already names. Never read the tracker whole.
- Owner requests and planned work go on the list the same day: ``- [ ] `G5` XX.1 text``, then `python3 tool/roadmap.py sync`. The vault board follows by itself after the merge (`docs/dev/roadmap-sync.md`): never copy it by hand.
- Ideas and questions with no order to act now (not urgent): ``- [ ] `idea` ID.n text`` in the section Ideas. They wait in Later: do not build them.
- Before work: `done-when` and `files` (`docs/vault-format.md`, Tasks). One task = one session = one PR; tick it there and sync, or end its line with `(DATE: built in PR N; left: ...)` when only a check is left (CI asks for one of the two).
- A `private` task stays in the vault.

## Decisions

- `python3 tool/brief.py --remember "what" --why "why" --cite PATH --source "owner, 1 Dec 2026" --said "the owner's own words"` proposes one in a cloud session; with the vault at hand, MCP `remember`. The owner decides.
- With the vault at hand, `anthorum facts <vault> export <folder> --repo berlogabob/TypstSeq` (the id the vault knows) refreshes the copy that cloud sessions read.

## Before you change things

- Skills in `.claude/skills/<name>/SKILL.md`; read the file when your session does not list them. `ponytail` before you write code (the smallest complete change), `diagnosing-bugs` when a cause is not clear, `grill-me` only when the owner asks to be questioned. Where they come from: `docs/dev/skills.md`.
- Tests: read `docs/dev/testing.md` before you write a widget test.
- A script in `tool/` needs a caller (code, CI, a guide in `docs/`) or goes; a one-off is deleted once it has run.
- New feature or tool: first compare GitHub tools that do it, check licences before copying, record what we took and left in a vault note. Not for bug fixes.
- Screen, sheet or dialog: the same change updates its frame (light and dark, `design/figcraft/specs/`) and its test. A new one says `// Frame: <frame>` on the line above it, a new menu entry or page `// Surface: <feature>`, a new code file `// Feature: <id>` at its top. Then `dart run tool/screen_lists.dart` writes the lists in `design/`: never edit those by hand. Never save the `.figcraft` file from a worktree; commit `build.py audit --queue` output.
- Any UI: read `docs/design-system.md` first.
- Something that can fail in a screen: `guarded` (a button), `LoadView` (something that loads), `withProgress` (long work), `UnsavedGuard` (typed values), `limitedClient` (network). `docs/design-system.md` → When something can fail; `tool/ratchet.py` holds it in CI.
- A list of content (files, notes, people, tasks) is a `ContentList` (`packages/anthorum_ui/lib/table/content_list.dart`), never its own list.
- Startup, indexing, editor layout, sync, release tooling: read `CONTEXT.md`, Engineering rules.
- Machines, releases, cloud work log: read `docs/dev/facts.md` (check a fact before you use it).
- Token proxy (optional): `docs/dev/pxpipe.md`.

## Sessions

A coding session changes vault pages only as suggestions; `save_conversation`, tasks and the roadmap stay direct (`docs/mcp.md`, Agents only suggest changes).

`/session:end` (plugin `session@berloga`) closes, `/session:continue` resumes. Handoffs go to the vault, in a cloud session to the project files, never into this repository. Project steps: `.claude/session-end.sh` (fast-forwards main). Log each finished piece of work with Anthorum MCP `save_conversation` (summary: what, why, decision, PR; `date`, `project`; no personal names); else the `SessionEnd` hook logs commits and PRs (`docs/mcp.md`, Work log).

Cloud session without Flutter: `bash tool/cloud_setup.sh` once.

## explore

A name, a text, who uses something: grep. `tool/explore.sh` is for what grep cannot answer:
- `--dead [PATH]`: code nobody uses. It compares names, not types: check a finding before you delete.
- `--tests [FILE]`: the tests a change needs.
- `--audit`: the list of a total audit, what is read and what is not (`docs/dev/audit.md`).
- `--cycles`: import cycles, imports against the layers and the biggest libraries. CI fails on any cycle or upward import, and when the biggest library grows: put new code in a library of its own, in the right layer (`LAYERS` in `tool/cycles.py`), not into `lib/app_mobile.dart`.
