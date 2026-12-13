# 0009 - Agent memory starts as a verify-first slice

- Status: accepted
- Date: 2026-12-13
- Replaces the build order of `docs/plans/2026-12-09-tylog-agent-memo/README.md` (phases AM.A-AM.I). Its principles and research stay.

## Context

The agent memo planned nine phases (Derivation contract, core DB move, sources, Rust tree-sitter extractors, ontology packs, query service, memory mode, atlas views, eval ratchet). None was built. What exists: the repo map (ADR 0004), owned records (`upsert_record`), Incoming proposals (`propose_mention`) and the automatic work log (ADR 0006).

The 2026-12-13 research (`docs/research/2026-12-13-agent-memory-foundation.md`) found:

- Coding-agent memory benchmarks from 2026 (MemDev-Bench, VibeMemBench, DejaVuBench, MemoryArena) show that memory systems often do not beat a memory-off baseline, and can lower success on tasks the agent already solves. The main failure is reusing a memory without checking it still applies. Verified experience did help.
- GitHub Copilot Memory, the only product with a measured gain, stores repo facts with citations to code, checks the cited code before use and expires unused facts after 28 days. Cursor removed its automatic Memories in 2.1 (Nov 2025) in favour of explicit rules.

On 2026-12-13 Andre chose the smaller verify-first slice over keeping the nine phases.

## Decision

1. **A fact is an owned record of kind `fact`** (`notes/records/fact/<id>.typ`, written through `upsert_record`'s path rules). Properties: `statement`, `reason`, `cites` (one or more `owner/name:path` or `owner/name:path#declaration`, plus the map commit at writing time), `source` (work-log note id, PR link or transcript), `status` (`proposed`, `accepted`, `superseded`, `retracted`), `agent`, `recorded_at`, `last_verified`. Files stay the source of truth; nothing new is synced beyond the record page.
2. **Agents propose, Andre accepts.** New facts start as `proposed`. Only `accepted` facts are returned as memory; proposed ones are listed separately so Andre can review them (CLI first, an Incoming card later with its FigCraft frame). A human change always wins over an agent's.
3. **Verify on read.** `recall` checks every citation against the saved repo map for that repository: the file must exist and, when a declaration is cited, a declaration with that name must be in that file. Each fact comes back as `ok`, `changed` (file in the map's last change, declaration moved or the map commit is newer than the fact's) or `broken` (file or declaration gone). A fact not used or verified for 28 days (Copilot's period, a logged starting value) is `stale`. `changed`, `broken` and `stale` facts are returned with that label first, never as plain truth.
4. **Two MCP verbs first.** `remember` proposes a fact. `recall(query, repo?, budget)` returns accepted facts with their verification, then matching notes and work-log entries from `search`, then a repo map overview when `repo` is given, within a character budget. The memo's other verbs (`why`, `neighbours`, `history`, `consolidate`) wait.
5. **Work-log entries keep their process.** `save_conversation` summaries gain the PR link and, where the client gives it, the transcript path, so a fact's `source` can point to the trajectory.
6. **Measure before building more.** 20-30 past tasks from the work log are replayed (Codex on the Mac) in three arms: no memory, repo map only, repo map + accepted facts. Scored: resolved, harm (solved without memory, failed with it), tokens, steps. Cut rules are committed before the run; a null result is reported.
7. **Deferred, not dropped:** the core DB move (memo B), the Rust tree-sitter extractor (D), ontology packs (E), consolidation and bitemporal facts (G), atlas views (H). Each comes back only when the measurement or a real task needs it.

## Consequences

- Agents get a checked memory in one small step, on every platform, with no LLM in the write path.
- The memo's research, security review (reader sets, origin trust) and gates still apply when phase G returns; the fact record keeps `agent` and `source` so those labels can be added later.
- Facts that cite notes, not code, are only checked for existence of the note.
- The repo map keeps no per-file content hash, so `changed` is coarse: it can flag a fact whose file changed in a way that does not touch the fact.
