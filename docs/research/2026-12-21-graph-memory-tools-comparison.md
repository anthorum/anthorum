# Graph, ontology and memory tools: top 20 compared (2026-12-21)

Owner, 21 Dec 2026: "plenty of the same graphify ontology mappers. We need to compare them. Top 20 on GitHub. How do they work? What are users writing? Pros, cons? Consolidate the best. In our app it must be readable by human and agents."

Plan that follows from this: [`docs/plans/2026-12-21-graph-format-plan.md`](../plans/2026-12-21-graph-format-plan.md).

## How this was made, and how far to trust it

- The list of 20 comes from web comparisons (sources at the end). Star counts are from those pages (Dec 2026) and move daily.
- "How it works" comes from the code: Codex on the Mac read a shallow clone of each repo (Luna model, one report per repo, same headings). Terra then re-checked **all 20** reports against the code and corrected 192 of 625 claims (31%; mem0 was worst, 20 of 28). The tables below carry the corrected version. The eight mechanisms the plan copies were confirmed separately with file and line (section "Checked mechanisms").
- Full reports: Mac `~/Documents/Anthorum-research/graph-mappers-2026-12-21/reports/` (`<name>.md`, `_matrix.md`, `_ours.md`, `_verify.md`, `_user-issues.md`; Luna's first versions in `reports_before_2026-12-21/`).
- "What users write" has two sources: public comparisons, most of them written by a vendor of one of the tools (repowise, Pharaoh, Zep, Mem0), and the 104 most-reacted GitHub issues of 13 of the tools. Reddit and Hacker News were only reached second-hand. Vendor benchmarks do not agree with each other.

## The 20

### Code maps (a graph of one repository, for coding agents)

| Tool | Stars | Licence | How it builds | Stored as | Agent side | Human side |
|---|---|---|---|---|---|---|
| graphify | ~160k | Apache-2.0 | tree-sitter for code (no model); a model pass for docs, PDFs, media; every edge labelled EXTRACTED, INFERRED or AMBIGUOUS | `graph.json` (+ optional Neo4j), `manifest.json` with a hash per file | CLI query/path/explain, optional MCP (13 tools) | `graph.html`, `GRAPH_REPORT.md`, wiki |
| CodeGraph | ~80k | MIT | tree-sitter, Rust kernel, resolvers; unresolved references kept in their own table; watcher (0.3 to 2 s) and a stale-files banner in answers | SQLite `.codegraph/` | **one** MCP tool `codegraph_explore` (more opt-in) | CLI |
| codebase-memory-mcp | ~50k | MIT | 165 tree-sitter grammars + language-server type resolution | SQLite, optional compressed snapshot in git | MCP 17 tools, Cypher-like query | Lens graph (beta) |
| GitNexus | ~49k | PolyForm Noncommercial | tree-sitter + type resolution, optional AI; every answer carries `staleness` (current, behind, diverged, unknown) | LadybugDB | MCP 19 tools (impact, trace, rename) | web graph, wiki |
| code-review-graph | ~33k | MIT | tree-sitter, heuristic call resolution, confidence tiers; says when the graph was built at another commit (not for uncommitted edits) | one SQLite file | MCP 30 tools, GitHub Action on PRs | VS Code graph, wiki |
| Serena | ~32k | GPL-3.0 (SolidLSP MIT) | no stored graph: live language servers | nothing (Markdown memories) | MCP ~53 tools, symbol edits | dashboard |
| repowise | ~8.7k | AGPL-3.0 | tree-sitter + git history, ownership, health | SQLite + LanceDB, wiki files | MCP 10 tools | wiki, reports |
| Understand-Anything | n/a | MIT | tree-sitter + model enrichment | JSON committed to git | slash commands, optional MCP | dashboard, guided tours |
| CodeGraphContext | ~4.5k | MIT | tree-sitter, optional SCIP | graph database (FalkorDB, Kuzu, Neo4j) | MCP 29 tools, Cypher | graph viewer |

### Document graphs (entities and relations out of text)

| Tool | Licence | How it builds | Stored as | Strong point | Weak point |
|---|---|---|---|---|---|
| Microsoft GraphRAG | MIT | model extracts entities and relations, clusters into communities, summarises each | Parquet | questions about a whole corpus | costly; updates take new documents by title, edits to old ones may be missed |
| LightRAG | MIT | model extraction, no community summaries; chunk ids kept | pluggable backends | cheap, incremental | name-based merging, weak on corpus-wide questions |
| Cognee | Apache-2.0 | pipelines of tasks, custom data models and ontologies | LadybugDB + vector store | schema you define | you own chunking, prompts, entity resolution |
| ontology-anything | Apache-2.0 | plain parsers per format first, then a configurable model; guided or induced ontology | text exports (JSON-LD, Turtle, Mermaid) | evidence, source location and hash per fact; quote check that holds a fact as `evidence_not_found` | an empty quote skips the check and the fuzzy mode can accept without the quote; no tracking of changed files (chunk cache only) |

### Agent memory

| Tool | Stars | Licence | How it works | Stored as | Time |
|---|---|---|---|---|---|
| Graphiti | ~34k | Apache-2.0 | model extracts facts from "episodes"; edges link back to the raw episode | graph database (Neo4j, FalkorDB) | `valid_at` / `invalid_at` (true in the world) + `created_at` / `expired_at` (when recorded and closed); a newer contradicting fact closes the old one, nothing is deleted |
| Mem0 | ~71k | Apache-2.0 | model extracts facts; adds are additive, duplicates caught only by exact hash | vector store + SQLite history | timestamps, history, expiry |
| Hindsight | ~75k | MIT | model extracts facts, experiences, observations; four searches in parallel | PostgreSQL + pgvector | occurrence intervals, history |
| MemPalace | ~61k | MIT | keeps the text verbatim (no model rewrites it; an embedding model indexes it); optional triples | SQLite + Chroma, Markdown export | `valid_from` / `valid_to`, as-of queries |
| Letta (letta-code) | ~26k | Apache-2.0 | the agent rewrites its own memory files | git-backed files (MemFS) | git history only |
| Basic Memory | ~5k | AGPL-3.0 | parses Markdown notes: entities, observations, wiki-link relations | **Markdown is the truth**; the index (SQLite or Postgres) also keeps a copy of the content | snapshots |
| agent-memory (tigerless) | ~3k | MIT | host agent distils sessions into typed records | **Markdown is the truth**, index can be deleted and rebuilt (a test does it) | `valid_from`, `invalid_at`, `superseded_by`, `--as-of` recall |

Also read as a pattern, not a repo: Karpathy's "LLM wiki" (raw sources, a model-kept Markdown wiki, `index.md` read first, `log.md`).

## What users and reviewers write

Code maps
- They pay off only on big repositories. "Under a few thousand files, this tooling is mostly ceremony"; savings on small repos are "small and noisy". TypstSeq (about 4,400 files) is over that line.
- "A stale graph is worse than no code graph": the agent trusts it and cannot tell it is wrong. Commit hooks miss uncommitted edits, which is most agent work. graphify issue 857: the cheap `update` left semantic edges stale. CodeGraph's watcher with a staleness banner is the praised answer.
- Many tools make the model pick the wrong one or pass wrong arguments. CodeGraph shows one tool by default for that reason. Serena's ~53 tools cost prompt tokens.
- Token claims are vendor numbers. graphify's "71x" is one monorepo; 6.8x to 49x is more typical and under 100 files nothing. A tool's own overview call can return ~33,000 tokens.
- graphify complaints: clusters built on shared imports (logger) are useless; no line numbers by default; natural-language queries are breadth-first walks that mix callers and callees; test and tutorial files pollute hubs; community names are placeholders without a model; a hook broke when Claude Code changed its search tools (issue 578); 529 open issues.
- An oracle benchmark against compiler call graphs (run by repowise, so read with care): graphify precision 0.97 but recall 0.43 on one Go repo; code-review-graph recall 0.03 to 0.17. High precision, many missed calls.
- Licences changed under users: Serena went MIT to GPL in Oct 2026, GitNexus is not open source.

Document graphs
- Free extraction by a model gives a noisy graph. Schema design is called the hardest and most important part.
- Duplicate entities ("Microsoft" / "Microsoft Corp") are a standing maintenance cost; all four tools match mostly by string. None ships a finished resolution step.
- GraphRAG cost: about 50 to 200 USD and 45 minutes for 500 pages, against about 0.50 USD for LightRAG (author's figures).
- Weak models give malformed extractions (reported for Graphiti).

Agent memory
- Plain files do as well as graph memory in tests: a file store scored 74% on LoCoMo against 68.5% for a specialised tool; a 2026 paper on file memory found that organising the store cuts search cost but does not reliably improve answers, and the searching agent matters more than the store.
- What files lose (Zep's critique, a vendor): history ("what did this replace and why"), contradictions sitting side by side, clashes between agents writing at once, and human review that nobody does.
- LLM-wiki users: the compiled wiki drops details (wiki-only 0.64 against 0.88 for the whole document in one test), pages silently overwrite each other, every lint pass made at least one wrong claim, and weak models spread a wrong claim through later pages. Best used as a map beside the sources.
- Our own pilot (ADR 0009, `tool/memory_pilot`): accepted decisions neither helped nor harmed on 24 tasks. Benefit unproven.

GitHub issues (the 8 most-reacted open or recently closed issues of 13 tools, 104 in all, grouped by theme)

| Theme | Issues | Mostly in |
|---|---|---|
| More integrations and connectors | 14 | LightRAG, Basic Memory, Cognee, Graphiti, Mem0 |
| More languages | 12 | GitNexus, code-review-graph, CodeGraph, graphify, Serena |
| Install and setup failures | 10 | codebase-memory-mcp, CodeGraph, Mem0, MemPalace, Serena |
| Wrong or incomplete index or graph | 10 | GitNexus, LightRAG, code-review-graph, CodeGraph, GraphRAG, Serena |
| IDE and agent integrations | 9 | GitNexus, CodeGraph, graphify, Mem0 |
| Dependencies and upkeep | 8 | GraphRAG, Serena |
| Metadata and configuration | 7 | GitNexus, LightRAG, MemPalace |
| Slow on large data | 6 | GitNexus, Basic Memory, codebase-memory-mcp, MemPalace |
| Choice of model backend | 6 | GitNexus, graphify, Graphiti |
| Storage backends | 6 | Graphiti, Mem0 |
| Editing and recovering what was stored | 4 | Basic Memory, MemPalace |

What this says: users ask loudest for more languages, connectors and backends, and report setup failures, wrong indexes and slowness. Only 4 of 104 issues are about editing or auditing what the tool stored. So proof and review are **our** requirement (trust, thesis), not something users of these tools push for; the things they do push for (setup that works, a correct index, speed on a big vault) must not be traded away for it.

## Checked mechanisms

Confirmed by Terra with file and line (`reports/_verify.md` on the Mac).

| What the plan copies | Tool | Result |
|---|---|---|
| One agent tool by default (`codegraph_explore`), more behind `CODEGRAPH_MCP_TOOLS` | CodeGraph | confirmed |
| Watcher and a banner naming files edited since the last index | CodeGraph | confirmed (debounce 0.3 s for one or two files, else 2 s) |
| Unresolved references stored with their candidates | CodeGraph | confirmed |
| Files are the truth, index deleted and rebuilt | agent-memory | confirmed (the access log in the index is lost) |
| `valid_from`, `invalid_at`, `superseded_by`, as-of recall | agent-memory | confirmed |
| Observation and relation lines in Markdown (`- [tip] text #tag`, `- requires [[Note]]`) | Basic Memory | confirmed; the index also stores the content |
| Two times per fact and closing by contradiction | Graphiti | confirmed |
| Proof fields and holding a fact whose quote is not found | ontology-anything | partly: an empty quote is not checked, fuzzy mode can accept |
| Extracted / inferred labels | graphify | partly: there is a third value, AMBIGUOUS; staleness by mtime then content hash per file |
| Freshness against git told to the agent | GitNexus, code-review-graph | confirmed; both compare commits only and miss uncommitted edits |
| Verbatim storage with validity intervals | MemPalace | confirmed; an embedding model still runs |

## Pros and cons by design choice

| Choice | Who | Pro | Con |
|---|---|---|---|
| Plain files are the truth, index is a cache | Basic Memory, agent-memory, Letta | people read and edit, git and sync work, no lock-in | search and multi-step questions need an index on top |
| Database is the truth | CodeGraph, GitNexus, Graphiti, Mem0, MemPalace | fast queries | no review, no diff, no hand edit; second store to sync |
| One big `graph.json` | graphify, Understand-Anything | inspectable, portable | 12 to 20 MB, merge conflicts, no line-level review |
| Parser only, no model | CodeGraph, codebase-memory-mcp, our repo map | repeatable, free, offline | code only; calls through dynamic dispatch are missed |
| Model extraction | GraphRAG, LightRAG, Graphiti, Mem0 | reads prose | noise, duplicates, cost, needs a check |
| Evidence on every fact (file, line, quote, hash) | ontology-anything, CodeGraphContext, Graphiti (episode) | a fact can be audited and re-checked | more to store |
| Extracted / inferred labels, confidence | graphify, code-review-graph, GitNexus | reader knows what is a guess | a label is not a proof |
| Valid from / until, supersede | Graphiti, MemPalace, agent-memory | history survives, "as of" questions | more fields |
| Watcher + freshness banner | CodeGraph, GitNexus | no silent stale map | a background process |
| One agent tool | CodeGraph | fewer wrong calls, fewer prompt tokens | less control |
| Agent writes memory freely | Mem0, Letta, Hindsight | no effort | errors compound, nobody reviews |
| Human accepts memory | ours (ADR 0009) | trusted | slower, needs a good review screen |

## Consolidated best

1. Plain files are the source of truth; every index, database and picture can be deleted and rebuilt (Basic Memory, agent-memory).
2. Three layers: sources that are never changed, claims derived from them, views built from claims (LLM wiki, Graphiti episodes).
3. Every claim carries its evidence: file, line or page, quote, content hash (ontology-anything, CodeGraphContext).
4. Every claim says how it was made: parsed, model, person, agent; a model's claim is kept only if its quote is found in the source (ontology-anything).
5. A small fixed schema, extended by packs, not free extraction (Cognee, GraphRAG lessons).
6. Portable ids from paths and note ids, never database row ids (Basic Memory's weak point).
7. Time on facts: valid from, valid until, recorded at, supersedes (Graphiti, MemPalace, agent-memory).
8. Re-index only changed files by content hash, watch local folders, always show freshness (CodeGraph, GitNexus).
9. Keep unresolved references and never merge identities by name alone (CodeGraph, MemPalace).
10. Agents get one explore tool with a token budget and an index page to read first; people get pages, a review list and a graph (CodeGraph, Basic Memory, graphify, LLM wiki).

What none of the 20 has: one format that holds code map, document facts and agent memory together, in files a person can read, with a human decision on what counts as memory. That is the gap the plan fills.

## Sources

- [Best code graph MCP servers 2026 (repowise)](https://repowise.dev/blog/comparisons/best-code-graph-mcp-servers)
- [Graphify review and alternatives (repowise)](https://repowise.dev/blog/comparisons/graphify-review-and-alternatives)
- [Code knowledge graph tools for AI coding agents (dosa.dev)](https://ai.dosa.dev/blog/code-knowledge-graph-tools-ai-coding-agents)
- [Codebase intelligence tools 2026 (Pharaoh)](https://pharaoh.so/blog/codebase-intelligence-tool-comparison-2026/)
- [Code knowledge graphs: Graphify vs CodeGraph vs GitNexus (shirokoff.ca)](https://shirokoff.ca/blog/code-knowledge-graphs-graphify-codegraph-gitnexus)
- [Graphify review and the 71x claim (roborhythms)](https://www.roborhythms.com/graphify-review/)
- [Open-source agent memory on GitHub 2026 (aiagentmemory.org)](https://aiagentmemory.org/articles/open-source-memory-systems-compared/)
- [Best AI agent memory libraries, Nov 2026 (kxdevelopers)](https://kxdevelopers.com/blogs/best-ai-agent-memory-libraries-2026)
- [GraphRAG vs LightRAG vs Graphiti vs Cognee (menuagentic)](https://menuagentic.com/blogs/graphrag-vs-lightrag-vs-graphiti-vs-cognee/)
- [Graph RAG in production 2026 (paperclipped)](https://www.paperclipped.de/en/blog/graph-rag-production/)
- [Markdown is not agent memory (Zep)](https://www.getzep.com/blog/markdown-is-not-agent-memory/)
- [File-based agent memory (N. Boschi)](https://buttondown.com/nicoloboschi/archive/file-based-agent-memory-great-demo-good-luck-in/)
- [Filesystem-based memory for LLM agents, arXiv 2607.26637](https://www.alphaxiv.org/abs/2607.26637.md)
- [LLM wiki (Karpathy gist and comments)](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f)
