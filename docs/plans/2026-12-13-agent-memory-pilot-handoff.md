# Handoff: agent memory, release 0.38.5 and pilot stage 1 (2026-12-13)

## Done
- Research doc: "Agent memory for TyLog: foundation, competitors, literature" (Claude Doc), summary in `docs/research/2026-12-13-agent-memory-foundation.md`.
- Verify-first memory slice (PR 95) and Andre's review fixes (PR 96): ADR 0009 + Revision. Decisions are accepted only by a human decision row hashing the exact text and sources. The repo map has per-file content hashes (rules 3). `remember` is off. `recall` is read only and lists the ADRs.
- Release 0.38.5+211 published (PR 97). It also fixes a GitHub outbox race (an entry deleted between list and read).
- Pilot kit (PR 98), Claude runner with per-model scoring (PR 102). Stage 1 results are in `tool/memory_pilot/RESULTS-stage1.md`. Both models solved every task in every arm (ceiling), and no stop rule fired.

## Open
- AMS.4 transcript links, AMS.5 Incoming decision card (rule G allows it), AMS.6 rest: harder tasks first (see RESULTS "Next").
- Raw pilot data and logs: Andre's Mac `~/Documents/tylog-memory-pilot-2026-12-13/`. The pilot worktree is `~/Documents/GitHub/TypstSeq-pilot` (it can be removed with `git worktree remove`).
- The Mac's Claude Code won't push release tags on a relayed rule. Andre can add `"Bash(git push origin v*)"` to `.claude/settings.local.json` there.
