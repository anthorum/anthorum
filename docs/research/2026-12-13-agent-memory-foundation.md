# Agent memory for TyLog: foundation, competitors, literature (2026-12-13)

Full version with tables: Claude Doc "Agent memory for TyLog: foundation, competitors, literature". Builds on the 2026-12-09 reports in this folder and the arena verdict; this file adds what changed since and what they did not cover. Decision taken from it: `docs/adr/0009-agent-memory-verify-first.md`.

## Verdict
The repo map (ADR 0004), owned records, Incoming proposals and the work log (ADR 0006) are a good foundation: pinned code structure, typed records with propose-then-accept, and a stream of agent episodes. Missing: a fact unit that cites pinned code, a check at read time that the fact still holds, one `recall` verb, and a memory-off baseline. No broad new research is needed.

## Gaps
1. No read path: MCP has `search`, `get_note`, `repo_map`, but no `recall` across notes, records, work log and map.
2. No fact unit: work-log entries are prose lines on daily pages.
3. No staleness check: facts cannot cite a pinned file or declaration, though RM.8 already computes change between pins.
4. No measurement against memory-off.
5. The app's drift DB is not in `tylog_core`, so MCP/CLI cannot use its FTS5, chunks or edges.
6. Work-log summaries drop process; MemDev-Bench found raw trajectories cut tokens and steps.

## Competitors (2026)
- GitHub Copilot Memory: repo facts with citations to code, checked before use, rewritten if wrong; expire after 90 days by default (7-180) unless reinforced, reads do not extend them (an older docs copy said 28); merge rate 83% to 90% (vendor-reported). The model to copy.
- Claude Code auto memory: `MEMORY.md` index (first 200 lines / 25 KB loaded) + topic files, per machine, no provenance or staleness check.
- Cursor: automatic Memories removed in 2.1 (Nov 2025); users moved them to Rules.
- Letta Context Repositories (Feb 2026): git-backed markdown memory, reflection and defragmentation subagents (15-25 files).
- Augment Context Engine MCP: semantic code index for any agent; 70%+ quality gain claimed (vendor).
- Codebase-Memory (arXiv 2603.27277): tree-sitter graph over MCP, 66 languages; 10x fewer tokens but 83% vs 92% answer quality against a file-exploring agent.
- Basic Memory: markdown observations + relations, SQLite FTS + vectors, MCP; AGPL, no provenance or code awareness.

Nobody combines readable files, a decision ledger, provenance to pinned inputs and a code map in one store.

## Literature
- Architectures: MemGPT, Generative Agents, Reflexion, CoALA, Zep/Graphiti (2501.13956), Mem0, A-MEM, ACE (2510.04618, ICLR 2026: brevity bias, context collapse), survey "Memory in the Age of AI Agents" (2512.13564).
- Does memory help coding agents: MemDev-Bench (2610.27524: best 35.3% to 42.6% resolved, harm 4.8-9.9% offsets rescue; failure is reuse without reassessment), VibeMemBench (2609.23570: 11 of 12 pairs no gain; verified experience +1.1 to +4.5 points), DejaVuBench (2612.10884: unstable, stale notes reused unchecked), MemoryArena (2602.16313: memory and RAG do not consistently beat long context).
- Code retrieval: Aider repo map, RepoGraph (2410.14684, ICLR 2025), CodexGraph, LocAgent, Codebase-Memory.
- Not opened (ids from memory): MemGPT 2310.08560, Generative Agents 2304.03442, Reflexion 2303.11366, CoALA 2309.02427, Mem0 2504.19413, A-MEM 2502.12110.

## Sources (opened 2026-12-13)
- https://github.blog/ai-and-ml/github-copilot/building-an-agentic-memory-system-for-github-copilot/
- https://docs.github.com/en/copilot/concepts/agents/copilot-memory
- https://code.claude.com/docs/en/memory
- https://forum.cursor.com/t/are-my-memories-gone/144057
- https://letta.com/blog/context-repositories
- https://www.augmentcode.com/changelog/context-engine-mcp-in-ga
- https://github.com/basicmachines-co/basic-memory
- https://arxiv.org/abs/2603.27277, https://arxiv.org/abs/2610.27524, https://arxiv.org/abs/2609.23570, https://arxiv.org/abs/2612.10884, https://arxiv.org/abs/2602.16313, https://arxiv.org/abs/2512.13564, https://arxiv.org/abs/2501.13956, https://arxiv.org/abs/2510.04618, https://arxiv.org/abs/2410.14684
