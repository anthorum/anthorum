# Graph format (draft spec, GF.0)

Status: draft, 2026-12-21. Nothing is built. Decision: [ADR 0010](adr/0010-one-readable-graph-format.md). Plan: [`plans/2026-12-21-graph-format-plan.md`](plans/2026-12-21-graph-format-plan.md). Research: [`research/2026-12-21-graph-memory-tools-comparison.md`](research/2026-12-21-graph-memory-tools-comparison.md).

One format for the three graphs Anthorum has today (repo map, vault graph, agent memory), kept in plain files that a person and an agent both read.

## 1. Words

| Word | Meaning |
|---|---|
| Source | Something a person or the world made: a note, a scan, a code file at a commit. The graph never changes a source. |
| Claim | One statement "subject, relation, object" with its proof. The only record shape. |
| Maker | Who produced a claim: a parser, a model, a person, an agent. |
| View | Anything built from sources and claims: graph screen, repo map, index page, export. A view can be deleted and rebuilt. |
| Decision row | A line a person adds to `_system/decisions/*.jsonl` (exists today for mentions and facts). The only way a claim becomes memory. |

## 2. Where claims live

1. **Written by a person: in the note.** A link (`#tylog.ref-note`), a mention, or an ontology slot of type `entity` in a note header is a claim with maker `human`. It is read from the note and is not copied anywhere.
2. **Derived by a machine: claim files.** `_system/derived/graph@1/<source-key>.jsonl`, one file per source, one claim per line, lines sorted, UTF-8, `\n`. A changed source rewrites only its own file. The folder can be deleted; the next scan rebuilds it from sources, except lines whose maker is a model (those are kept in `_system/graph/model/<source-key>.jsonl`, because re-running a model costs time and does not give the same answer twice).
3. **Decided by a person: decision rows.** As today (ADR 0009): `{at, fact, decision, hash, by: human}` in `_system/decisions/facts.jsonl`, and the mention decisions beside it. No tool an agent can call writes these files.

`<source-key>` is the source id with `/` replaced by `~` (`berlogabob~TypstSeq~lib~graph.dart`, or a note id).

## 3. One claim

```json
{"s":"berlogabob/TypstSeq:lib/graph.dart#layoutLayers","r":"calls","o":"berlogabob/TypstSeq:packages/anthorum_core/lib/src/graph.dart#buildGraph","src":{"id":"berlogabob/TypstSeq:lib/graph.dart","line":412,"sha":"9f2c0a1b33d4e5f6"},"by":"parser:repo-map@4","sure":"extracted","at":"2026-12-21"}
```

| Field | Required | Meaning |
|---|---|---|
| `s` | yes | Subject id |
| `r` | yes | Relation: a core relation (section 5) or an ontology slot of type `entity` |
| `o` | yes | Object id, or `"?name"` when the target could not be resolved (kept, never dropped) |
| `src.id` | yes | The source the claim was read from |
| `src.line` / `src.page` / `src.cell` | when known | Where in the source |
| `src.quote` | for model claims | The exact words in the source that support the claim |
| `src.sha` | yes for files | First 16 hex of the content hash of the source when the claim was made (same hash as repo map rules 3) |
| `by` | yes | `human`, `parser:<name>@<rules>`, `model:<name>`, `agent:<name>` |
| `sure` | yes | `extracted`: read directly. `inferred`: a guess, with `why`. `ambiguous`: several targets fit, listed in `maybe`. `held`: a model's claim whose quote was not found in the source, with `why` |
| `maybe` | for ambiguous | The candidate object ids |
| `why` | for inferred, ambiguous, held | One short reason |
| `at` | yes | Date recorded |
| `from`, `until` | optional | When the statement starts and stops being true in the world |
| `closed` | optional | Date the claim was marked ended or replaced (the record's time, separate from `until`, as in Graphiti) |
| `replaces` | optional | The claim (by its key) this one supersedes. The old line stays and gets `until` |
| `text` | optional | A sentence, for claims that are a decision or a fact in words (`r: "states"`) |

A claim's key is the hash of `s`, `r`, `o`, `src.id`. No database ids anywhere.

## 4. Ids

| Thing | Id | Example |
|---|---|---|
| Note, entity page | the note id | `20261221-graph-format-plan` |
| Repository | `owner/name` | `berlogabob/TypstSeq` |
| File | `owner/name:path` | `berlogabob/TypstSeq:lib/graph.dart` |
| Declaration | `owner/name:path#name` | `berlogabob/TypstSeq:lib/graph.dart#layoutLayers` |
| Scan page, PDF page | `<note id>#p<page>` | `20261217-ps4-loan-07#p1` |

These are the citation forms ADR 0009 already uses, so a memory can cite any node of the graph.

## 5. Schema

The schema is the ontology that already exists (`docs/ontology/README.md`, `anthorum_core` `ontology.dart`): core classes, domain documents in `_system/settings/ontology/`, and packs. Nothing new is invented.

- A node's kind is its ontology class. Code adds three core classes: `repository`, `file`, `declaration`.
- A relation is either an ontology slot of type `entity` (`location`, `part_of`, `places`, ...) or one of the core relations: `links_to`, `mentions`, `declares`, `imports`, `calls`, `cites`, `about`, `states`, `replaces`.
- A pack adds classes and slots the way it does today. A claim whose relation is neither core nor a declared slot fails the check. Models extract only relations the schema lists.

## 6. Rules

1. **Sources are never changed by the graph.**
2. **Fresh or labelled.** Every answer to an agent starts with one line: what was read, at which commit or date, and how many sources changed since. The state is one of `current`, `behind` (commits since the map), `edited` (local files changed since the last read, named in the answer) or `unknown`. Comparing commits is not enough: uncommitted edits count. A claim whose `src.sha` no longer matches is labelled `changed`, as `recall` does today.
3. **Only changed sources are re-read**, found by content hash. Local folders can be watched.
4. **No merging by name.** Two ids become one thing only through an alias a person wrote on the entity page or a merge a person accepted in Incoming.
5. **Unresolved is kept** as `o: "?name"` with `sure: inferred`, or `ambiguous` with the candidates.
6. **A model never writes truth.** A model's claim is kept only when its quote is found word for word in the cited source; a missing or empty quote means `held`. No fuzzy acceptance. A memory needs a decision row.
7. **Nothing is deleted.** A claim that stops being true gets `until`; a replaced one is pointed to by `replaces`.

## 7. Doors: app, CLI, MCP

Every graph feature is one function in `anthorum_core` with three doors, added in the same change. `anthorum call <vault> <tool>` and the agent skill already run the MCP server's own tool code, so a new MCP tool reaches the shell at once; what must move in the same change is the named CLI command, `skills/anthorum/SKILL.md` and `docs/mcp.md`. A test lists the core graph functions and fails when one has no CLI command or, where agents need it, no MCP tool.

| Function | App | CLI | MCP |
|---|---|---|---|
| Check the claim files | Problems list | `anthorum graph check <vault>` | none |
| Map of a repository | Repo map page | `anthorum repo-map` | `repo_map` |
| Explore around a node, with proof, in a token budget | Graph screen, neighbourhood | `anthorum explore <vault> <what>` | `explore` |
| Memory, also "as of a date" | Review list | `anthorum recall --as-of` | `recall` |
| Propose a memory (waits for the owner) | Incoming | `anthorum facts propose` | `remember` (proposal only) |
| Accept, retract, replace a memory | Review list | `anthorum facts accept|retract|supersede` | none, by design |
| Export Mermaid, GraphML | Share menu | `anthorum graph export` | none |

MCP stays on the 2026-07-28 spec (decision of 15 Dec 2026); agents that prefer a shell use `anthorum call` and the skill. Agents get two graph tools (`explore`, `recall`) plus `repo_map`; no tool per query type. Budgets count tokens. The server keeps the index between calls (MCP.7) before `explore` ships.

## 8. What a person sees

People do not read claim lines. They read: the entity page (links grouped by relation, each with its source), the repo map, an index page per repository and area (one line per item; agents read it first), and one review list of everything waiting for a decision (proposed memories, held claims, merge offers) with the proof beside each row.

## 9. Open points

- File count: one claim file per source can mean thousands of small files; measure sync cost in GF.1 on a real vault and group by folder if needed.
- `from` / `until` on code claims are not used (the commit is the time).
- Where model claims are kept (section 2) trades a clean "delete and rebuild" for cost; revisit after GF.5.
- Users of the compared tools complain most about setup, wrong indexes and speed, not about missing proof. The check command and the freshness line must stay fast on a large vault; measure in GF.1.
