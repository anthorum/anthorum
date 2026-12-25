# 0010 - One readable graph format for repo map, vault graph and agent memory

- Status: accepted (direction); the spec is a draft
- Date: 2026-12-21
- Builds on ADR 0004 (repo map) and ADR 0009 (agent memory, verify first). Both stay in force.

## Context

Anthorum has three graphs that cannot read each other: the repo map (one JSON per repository), the vault graph (built in memory from the index) and agent memory (fact records plus human decision rows). Coding agents also use `graphify-out/`, made by an outside tool.

On 2026-12-21 the owner asked for a comparison of the top 20 graph, ontology and memory tools and a consolidated design that people and agents can both read (`docs/research/2026-12-21-graph-memory-tools-comparison.md`). Findings: the tools split into code maps, document graphs and memories with separate stores, mostly databases; users complain about stale maps, noisy model extraction, duplicate entities, too many agent tools and memories nobody reviews. None joins the three in plain files with a human decision on what is memory.

## Decision

The owner chose (card, 2026-12-21): one readable graph format first; repo map and memory then move onto it. He answered yes to four questions the same day.

1. One record shape, the claim: subject, relation, object, proof (source, place, quote, hash), maker, sureness (extracted, inferred, held), time (recorded, from, until, replaces). Spec: `docs/graph-format.md`.
2. Plain files are the source of truth. Derived claims are text files with one claim per line, one file per source; people read the pages built from them. Every index and picture can be rebuilt.
3. The schema is the existing ontology (classes and entity slots) plus a short list of core relations. No free extraction.
4. Agents may propose memories again; only the owner accepts them, in Incoming, through a decision row. ADR 0009's rules are unchanged: no agent tool writes a decision.
5. Every feature has three doors in the same change: app, CLI, MCP. MCP stays on the 2026-07-28 spec.
6. The spec is written now; the build (GF.1 to GF.7) starts after sync (G1).
7. graphify stays in the repository until our own `explore` is measured as equal or better on the same questions.

## Consequences

- A fact can cite any node, and any claim can be audited back to a line or a quote.
- More files in `_system/derived/`; sync cost must be measured before the layout is fixed.
- The memory pilot showed no gain from accepted decisions (stage 2). GF.7 measures again on tasks whose answer lives only in decisions; if there is still no gain, GF.4 is cut back to what the review list needs.
- We take ideas, not code, from the compared tools (several are noncommercial, GPL or AGPL).
