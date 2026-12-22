# Handoff: moving to a new Claude account (2026-12-13)

> History. New sessions start at [`AGENTS.md`](../../AGENTS.md), not here.

Andre continues this project from a different Claude account from 2026-12-14. The new account cannot see the old account's project chat, threads, project memory, project files or Claude Docs. Everything a new session needs is in this repository (this file first, then `docs/plans/activity-plan.md`) and in the vault work log.

Read order for a fresh session:
1. This file.
2. `AGENTS.md` (dev rules) and `CONTEXT.md` (engineering rules).
3. `docs/ROADMAP.md`: goals, order and exit tests (draft 2026-12-20).
4. `docs/plans/activity-plan.md`: the live tracker. The newest sections are at the bottom.
5. The handoff of the area you work on (list under "Handoffs" below).

State at handoff: `main` at `3653f1a` (PR 102), version `0.38.6+212` published. PR 104 (memory pilot results) and PR 105 (this file) merged on 2026-12-13.

## Working rules carried over from the old project

These were Andre's standing rules in the old project. They hold until he says otherwise.

| Rule | Detail |
|---|---|
| Merge without asking | Merge a finished PR once CI is green and report it merged. No merge confirmation cards. If an auto mode blocks a merge, ask once and cite his rule. |
| Release scope | Once Andre has set a release's scope, every merge, push and tag inside that scope needs no further approval. A readiness table is still posted before a release, as information, not as a gate. |
| Thesis work log | Log every finished piece of work (what, why, decision, PR) into the vault's TyLog project note `20261102-104635-tylog`, linked from that day's daily page. Use TyLog MCP `save_conversation` (mode summary, `project`, `date`, `agent` required). See "Work log from a cloud session" below. |
| Codex for bulk work | Heavy or bulk work goes to Codex CLI on the Mac, with the models he calls "terra" (`gpt-6.1-terra`) and "luna" (`gpt-6-luna`), to save Claude tokens. |
| Status while work runs | Every 15 minutes, one line, no prose: `<wave or PR + name> · 00/00 done · ETA 14 min ~HH:MM` (Lisbon time). |
| Short answers | Andre does not review code. He wants short, simple answers and a table when he asks for status. |
| Dated tasks stay hidden | A task moved to a date (for example "Tuesday") is not shown in status before that date. |
| Vault access | Mac vault `~/Documents/Anthorum/Vault` (the real one since 2026-12-18; `~/Nextcloud/TyLogVault` is no longer synced). The Hermes folder and the thesis notes there are read only. Don't ask for folder access to the vault from every thread: do vault work from one session on the Mac. |
| Compact UI | Show content, not UI: never stack control rows under a field or chip row; pin controls at the chip row's end or in the app bar; view toggles icon only. |
| FigCraft | Every new or changed screen gets its FigCraft frame (AGENTS.md rule, enforced by `test/design/screen_inventory_test.dart`). |
| Privacy | Real family, student names and numbers, journal-trained model weights and secrets never go in this public repo. Use made-up names in tests. |

## Done (2026-12-10 to 2026-12-13)

| Date | Release / PR | What |
|---|---|---|
| 12-13 | PR 102 | Memory pilot: Claude runner, score per model (`tool/memory_pilot/`) |
| 12-13 | **0.38.6+212** (PR 103) | Release: PRs 99, 100, 101 |
| 12-13 | PR 101 | Family tree reads plain-id relatives (Logseq `lsq-…` ids) and linked `key::` body lines as fields (index v29) |
| 12-13 | PR 100 | Repo map always a graph, Layers diagram, `repo:` hubs in the knowledge graph (RM.9) |
| 12-13 | PR 99 | Table view shows the first column's name when pinned |
| 12-13 | PR 98 | Memory pilot kit and pre-registration (AMS.6) |
| 12-13 | **0.38.5+211** (PR 97) | Release: PRs 95, 96, outbox race fix |
| 12-13 | PR 96 | Agent memory review fixes: human-signed decisions, content hashes (ADR 0009 Revision) |
| 12-13 | PR 95 | Agent memory: verify-first facts, MCP `recall` (ADR 0009) |
| 12-13 | **0.38.4+210** (PR 85) | Release: PRs 79, 82, 86-94 |
| 12-13 | PRs 79-94 | Family tree board, diagram engine rewrite, journey diagrams, family fence in notes, graph topics (ADR 0007), software page kind (ADR 0008), search speed, Search inside Library (ADR 0007), self-heal and `repair-merges`, compact layout |
| 12-13 | **0.38.3+209** (PR 78) | Release: PRs 73-77, 80, 83 (automatic work log, ADR 0006) |
| 12-12 | **0.38.2+208** | Release: P2P sync, line merge, repo map, short commands, MX Linux build (PRs 63-72) |

Full detail per release: `CHANGELOG.md`. Per feature: the matching section of `activity-plan.md`.

## In progress when the account changed

### Agent memory pilot (AMS.6): stopped 2026-12-13 22:11 Lisbon
- Kit: `tool/memory_pilot/` (PR 98 + PR 102). Results and deviations: `tool/memory_pilot/RESULTS-stage1.md` and `docs/plans/2026-12-13-agent-memory-pilot-handoff.md` (PR 104, merged). Stage 2 kit: see the pre-registration's "Stage 2" (2026-12-14).
- Stage 1, arms B (repo map), C (+ unchecked decisions), D (+ checked decisions): Codex `gpt-6.1-terra` 72/72 runs; Claude `opus` 65/72 (stopped). Every run solved its task in every arm: the tasks are too easy (given tests make arm B hit the ceiling). Codex used about 9% fewer input tokens with decisions; not established from one run per cell. No stop rule fired (rule G: continue).
- Raw data (transcripts, not for the repo): Mac `~/Documents/tylog-memory-pilot-2026-12-13/`. Pilot worktree: Mac `~/Documents/GitHub/TypstSeq-pilot` (remove with `git worktree remove` when done).
- Vault note: "Agent memory - release 0.38.5 and pilot stage 1".
- Next, if resumed: harder tasks (hide the solution's tests, or pick tasks where B fails), fix token capture on timeout, then stage 2 (`gpt-6-luna` + arm A) and repeats. Also open: AMS.4 (work-log entries keep PR link and transcript path), AMS.5 (Incoming card to accept or retract decisions, with a frame).

### Rename to Anthorum
- Andre picked **Anthorum** on 2026-12-12 (final against Nodorum). Name search: `docs/plans/2026-12-13-handoff/name-championship.md`. Rename plan: `docs/plans/2026-12-13-handoff/rename-anthorum-plan.md` (Phase 1 = visible name only).
- Waiting on Andre: register anthorum.com / .app / .dev (free on 12-12), a formal trademark search (EUIPO TMview, INPI, USPTO), then his go for Phase 1.
- Google Play: Andre now has a Play Console account. The app ID (`org.tylog.tylog` on Android, macOS, iOS) can't change after the first Play upload, so decide it before the first upload. The plan recommends keeping it (changing it makes every installed device a separate app). Then the Play setup and the 14-day closed test with 12 testers.
- Deferred by Andre to Tuesday 2026-12-15.

## Open items

| Area | Item | Where |
|---|---|---|
| Repo map | RM.4: "Since…" line after the next FlowGroove push, look of the map page on the Mac, time to map on the P30 `.profiletest` | activity-plan "Repo map" |
| Phone checks (Tuesday) | P30: family tree on the real family (TG.4 Incoming topic cards too), AU.5/AU.6 audit; search frame timing (PR 92) | activity-plan "App audit", "Family tree", "Graph topic cards" |
| Family tree | Delete the empty one-person boards made by 0.38.4/0.38.5 (before PR 101) in the vault; FT.4 optional | activity-plan "Family tree spouse" |
| Loan sync (Tuesday) | Move `org.tylog.lab` (every 30 min, `tool/install_lab.sh --staff-id 4`) from the Mac to the always-on Linux MX node; SC.8 first real loan through the sync | activity-plan "Short commands" |
| Models | Qwen 4 championship, then distillation into a phone enrich model (deferred to Tuesday) | `docs/plans/2026-12-13-handoff/distill-qwen4-plan.md` |
| Diagrams | FlowGroove user flow diagram; DL.6, DL.7, DL.9, DL.10, DL.13 | activity-plan "Diagram layout audit" |
| Self-heal | SH.4b, SH.6b, SH.7-SH.10 | activity-plan "Self-improve and self-heal audit" |
| Sync | P2P battery cost and real-vault decision (test on the second user's vault first); watch `auto-merged-lines` for a week | activity-plan "P2P", "Sync merge" |
| Design | Frame the 27 unframed screens (Settings batches 1 and 2 done); Database phone header still stacks two control rows | activity-plan "FigCraft sync screens" |
| Agent memo | AM.A-AM.I code atlas: deferred by Andre ("come back later") | `docs/plans/2026-12-09-tylog-agent-memo/` |
| Thesis template | IADE master's thesis Typst template (thesis + MOD-175 submission form). It lived only in the old project's files; a copy is on the Mac in `~/Documents/tylog-handoff-2026-12-13/iade-thesis/` (fonts and margins are assumptions: no official IADE rules found; REG-008 Art. 29: 100 pages max, digital delivery) | Mac |
| Paper archive | Paper and photo archive (Studio results, checking forms): moved to Monday 2026-12-14 | none in repo |

## Facts a new session would otherwise have to ask

Environment
- Machines: Mac (main; real vault; release tags are pushed from `~/Documents/GitHub/TypstSeq`), Studio PC (Windows; Unsloth Studio, Android SDK, Maestro; Windows vault), P30 phone (test only on `org.tylog.tylog.profiletest`), Linux MX node (always on, video wall).
- A cloud container has no Flutter or Dart: clone Flutter tag 3.50.0 to `~/flutter` (CI pin); install Typst 0.15.0 (musl tarball) to `/usr/local/bin` before `tylog_core` CLI tests. Full `flutter test` is about 9 minutes.
- `dart format` or `test` in `tylog_core` reformats about 90 unrelated files: format only the files you touched.
- GitHub auto-merge is off on this repo; merge through the API once CI is green.

Releases
- `make release` on the Mac (run `tool/setup_typst_native.sh` first when `rust/` changed). Merge the release PR right before tagging, or other merged PRs ride along. The Android job can hit Maven Central 429: re-run once.
- A `release.yml` dispatch on a branch is a full test build that publishes nothing. Linux has no in-app updater; Android has one since PR 127 (`lib/android_updater.dart`): it needs the `tylog-android.apk.sha256` asset or GitHub's asset digest, and a Play Store build must drop it (Play forbids self-updates).
- The Mac's Claude Code refuses to push `v*` tags on a relayed rule: add `"Bash(git push origin v*)"` to `.claude/settings.local.json` on the Mac.

Work log from a cloud session
- Stage the vault marker `.tylog/settings.json`, today's daily `.typ` and `_system/decisions/mcp.jsonl` from the Mac vault into a small temp vault (plus an empty `notes/`), pipe JSON-RPC `initialize` + `tools/call save_conversation` into `dart run bin/tylog.dart mcp <tempvault>` from `packages/tylog_core`, then copy the new note, the daily, `mcp.jsonl` and `.tylog/index_dirty/*.json` back to the Mac. On the Mac itself, the TyLog MCP or the SessionEnd hook (`.claude/session-log.sh`) does it directly.
- To register TyLog MCP in the Mac's Claude Code (not done yet, Andre's call): `claude mcp add --transport stdio --scope user tylog -- ~/.local/bin/tylog mcp ~/Nextcloud/TyLogVault`.

Product decisions worth knowing
- Search is part of Library (ADR 0007); short commands write readable words (ADR 0005); students from loan lines go to OpenLabTwin people, never to TyLog person pages (SC.9).
- Don't bulk-map the clipped GitHub articles: they are notes. Repo map test repos: TyLog itself and `berlogabob/flutter-FlowGroove-app`.
- The vault's 2026-11-13 bulk merge damage was repaired on 2026-12-13 (`tylog repair-merges`, backups in `~/.tylog/backups/`).
- Real vault scale (2026-12-13): about 13,700 notes, 127k embedded chunks, app DB 864 MB.

## Handoffs

Newest first: `2026-12-13-agent-memory-pilot-handoff.md` (PR 104, merged), `2026-12-11-repo-map-handoff.md`, `2026-12-10-app-audit-handoff.md`, `2026-12-10-agent-memo-fixes-handoff.md`, `2026-12-10-windows-check-handoff.md`, `2026-12-09-thesis-proposal-handoff.md`. Older ones are in `docs/plans/`.
