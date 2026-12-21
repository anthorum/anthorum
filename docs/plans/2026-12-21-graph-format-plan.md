# One readable graph format: plan for the repo map and agent memory upgrade (2026-12-21)

Plan only. Nothing here is built. Research behind it: [`docs/research/2026-12-21-graph-memory-tools-comparison.md`](../research/2026-12-21-graph-memory-tools-comparison.md) (top 20 tools). Owner chose on 21 Dec 2026: build one readable graph format first; the repo map and agent memory then move onto it. Sync (G1) stays first in the queue; this starts when the owner says go.

## Why

Today we have three graphs that cannot read each other:

| Graph | Where | Shape |
|---|---|---|
| Repo map | `_system/derived/repo-map@1/` | one JSON per repo: files, declarations, imports |
| Vault graph | built in memory from `VaultIndex` | notes, backlinks, tags, hubs |
| Agent memory | `notes/records/fact/<id>.typ` + `_system/decisions/facts.jsonl` | decisions with cited files and hashes |

Plus `graphify-out/` (20 MB `graph.json`) for coding agents, made by an outside tool. The 20 tools we compared have the same split: code maps, document graphs and memories are separate products with separate stores, mostly databases a person cannot read. None joins them in plain files with a human decision on what is memory.

## The format in one page

One record shape for everything, called a **claim**: "this is linked to that, here is the proof".

```json
{"s":"repo:berlogabob/TypstSeq:lib/graph.dart#layoutLayers","r":"calls","o":"repo:berlogabob/TypstSeq:packages/anthorum_core/lib/src/graph.dart#buildGraph","src":{"path":"lib/graph.dart","line":412,"sha":"9f2c0a1b33d4e5f6"},"by":"parser","sure":"extracted","at":"2026-12-21"}
```

| Field | Meaning | Taken from |
|---|---|---|
| `s`, `r`, `o` | subject, relation, object. Ids are readable and portable: a note id, `repo:owner/name:path#declaration`, `entity:<id>`. Never a database row id | Basic Memory (and its weak point) |
| `src` | evidence: file, line or page, exact quote for text, content hash of the source | ontology-anything, CodeGraphContext |
| `by` | who made it: `parser`, `model:<name>`, `human`, `agent:<name>` | graphify, ADR 0009 |
| `sure` | `extracted` (read directly), `inferred` (a guess, with the rule), `held` (a model's claim whose quote was not found, with the reason) | graphify labels, ontology-anything quote check |
| `at`, `from`, `until`, `replaces` | recorded date; when the fact starts and stops being true; the claim it replaces. Old claims are closed, never deleted | Graphiti, MemPalace, agent-memory |
| `status` | only for memory: `proposed`, `accepted`, `retracted`. Accepted only by the human decision row (ADR 0009 stays) | ours |

Three layers, so that nothing a person wrote is ever rewritten by a machine:

1. **Sources**: notes, scans, code at a commit. Never changed by the graph.
2. **Claims**: text files, one claim per line, sorted, one small file per source (`_system/derived/graph@1/<source-id>.jsonl`). Line-per-claim means `grep` works, sync and git merge line by line, and a changed source rewrites only its own file. Links a person writes in a note (`#tylog.ref-note`, properties, mentions) stay in the note and are read as claims with `by: human`; they are not copied.
3. **Views**: the graph screen, the repo map, an index page per repo and per area (one line per item, read first by agents, like the LLM wiki's `index.md`), exports (Mermaid, GraphML). All can be deleted and rebuilt.

Schema: the ontology that already exists (`docs/ontology/README.md`): a node's kind is its ontology class, a relation is an entity slot or one of a few core relations (`links_to`, `mentions`, `declares`, `imports`, `calls`, `cites`, `about`, `states`, `replaces`). Packs add classes and slots as they do today. A claim with an unknown relation fails the check; no free extraction. Full spec: [`docs/graph-format.md`](../graph-format.md), decision: ADR 0010.

Rules taken from what users complain about in the other tools:

- **Fresh or labelled.** Every answer to an agent starts with the state of the map: commit, date, "3 files changed since". Local folders are re-read by content hash, only changed files. A stale map is worse than none.
- **No merging by name.** Two things become one only through an alias a person wrote or a merge a person accepted in Incoming.
- **Unresolved is kept.** A call or link that could not be resolved is a claim with `sure: inferred` or an open target, not dropped.
- **Few agent tools.** `recall` (exists) and one new `explore(what, budget)`. Budgets count tokens, not characters.
- **A model never writes truth.** A model's claim needs its quote found in the source; a memory needs the owner's accept.

## Steps

| Id | Step | Done when |
|---|---|---|
| GF.0 | Spec `docs/graph-format.md`, schema file, ADR 0010 (supersedes nothing; ADR 0009 rules stay) | owner has read and accepted the spec |
| GF.1 | Core reader, writer and `anthorum graph check <vault>` in `anthorum_core` (sorted lines, schema check, evidence check: file exists, hash matches, quote found) | tests; check passes on a real vault copy |
| GF.2 | Repo map onto claims: line numbers, call edges (RM-OA.1, Dart first) with `extracted` / `inferred`, unresolved kept, freshness line, changed-files-only update for local folders | call edges measured against the Dart analyzer like RM.5: precision and recall written down; old map JSON still readable |
| GF.3 | Vault graph onto claims: note links, mentions and entity links read as claims; index page per area; graph screen reads the same data | graph screen shows the same counts as today on the owner's vault |
| GF.4 | Memory onto claims: decisions get `from` / `until` / `replaces`, `recall` can answer "as of <date>", `explore` tool, token budgets. `remember` comes back as **proposals in Incoming** that only the owner accepts | ADR 0009 tests still pass; no MCP tool can write an accepted fact |
| GF.5 | Text extraction with the local model (Qwen 4 on the PC) under the fixed schema, with the quote check (RM-OA.2); test on the colleague's thesis data (RM-OA.4) | precision and recall on a hand-checked sample; held claims listed with reasons |
| GF.6 | Review screen: one list of claims waiting for a person (proposed memories, held claims, merge offers) with the evidence beside each; exports (RM-OA.3). FigCraft frames light and dark, `screens.json`, screen test | frames and tests in the same change |
| GF.7 | Measure: memory pilot stage 3 on tasks whose answer lives only in decisions; compare `explore` with graphify on the same questions (tool calls, tokens, right answers) | numbers reported, also if they show no gain; graphify stays in the repo until ours is at least equal |

Order: GF.0 can be written any time (text only). GF.1 to GF.7 wait for sync (G1). GF.5 needs the PC, so not before 4 Jan 2027.

## What we do not take

- A graph database as the store (CodeGraphContext, Graphiti, GitNexus): a second store to sync, nothing a person can read.
- Community summaries by a model (GraphRAG): cost, and a rebuild on every change.
- Free memory writes by agents (Mem0, Letta): errors compound and nobody reviews.
- Code from GitNexus (noncommercial), Serena (GPL) or the AGPL tools. We take ideas, not code.

## Risks

- All 20 Codex reports were re-checked against the code (31% of claims corrected) and the mechanisms we copy were confirmed with file and line. Two were only partly true and the spec is stricter than the original: ontology-anything lets an empty quote through, and git-based freshness in GitNexus and code-review-graph misses uncommitted edits.
- Users of these tools ask for working setup, a correct index and speed far more than for proof (4 of 104 top issues). Proof is our own requirement; it must not make the graph slow or hard to set up.
- JSON lines are readable but not pretty. People read the views (pages, review list); the lines are for agents, grep and sync.
- Per-source files can become many small files; sync cost must be measured in GF.1 on the real vault.
- Our pilot showed no gain from memory yet. GF.7 decides how much of GF.4 is worth keeping.
- GF.7 verdict (2026-12-21, explore vs graphify, 30 questions, blind scoring): **explore is better** (24/30 vs 11/30 right, 168 vs 36 of 189 gold items); better on callers, impact and type uses, equal on imports, slightly worse on declarations (no top-level constants), both fail free text. Memory stage 3: designed, not run (Codex budget). `docs/research/2026-12-21-explore-vs-graphify.md`

## Doors: app, CLI, MCP

Every graph feature is one core function with three doors added in the same change (table in `docs/graph-format.md` section 7), with a test that fails when a door is missing. MCP stays on the 2026-07-28 spec (decision of 15 Dec 2026); no protocol change is needed. MCP.7 (keep the index between calls) moves into GF.4, before `explore`.

## Answered by the owner (2026-12-21, 11:22)

1. Claims as one-line-per-claim text files, people read the pages built from them: yes.
2. Agents may propose memories again, only the owner accepts them in Incoming: yes.
3. Write the spec (GF.0) now, build after sync: yes.
4. Keep graphify until our `explore` is measured as equal or better: yes. Met on 2026-12-21 (GF.7b held-out: explore 9/12, graphify 4/12); graphify left the agent instructions and the session-end step, `tool/explore.sh` replaces it.
