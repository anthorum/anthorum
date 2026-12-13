# Tylog-Agent-Memo

> **2026-12-13: build order replaced.** Andre chose the verify-first slice (`docs/adr/0009-agent-memory-verify-first.md`, research `docs/research/2026-12-13-agent-memory-foundation.md`): fact records that cite pinned code, MCP `remember` and `recall` with verify-on-read, then a three-arm measurement on past tasks. Tasks AMS.1-AMS.6 in `docs/plans/activity-plan.md`. Phases A-I below stay as options, not commitments; the principles, research and gates in this memo still apply when one is taken up. Revised the same day after Andre's review: decisions are human-signed (hash of exact text), citations are checked by content hash, no age-based expiry, `remember` off for the pilot, four-arm pilot (ADR 0009, Revision).

## Context
TyLog grows from a personal second brain into one reproducible knowledge system with three sources of knowledge:
- the person: notes, dailies, media;
- agents: an optional memory bank, the role Mem0, Hindsight and OpenViking play;
- downloaded repositories and file collections: a code and file atlas, the role graphify, GitNexus, GitDiagram, Understand Anything and Archify play.

All three sit under one ontology and one provenance model, so any derived fact can be rebuilt from its inputs and comes out the same. The work extends the thesis model in `docs/thesis/conceptual-model.md` (Source → Item → Mention → Link → Entity + Decision, ADR 0002 states) and the graph atlas (`docs/plans/2026-11-28-graph-atlas/`). It does not replace them.

## Research basis (2026-12-09)
Reports:
- `docs/research/2026-12-09-agent-memory-systems.md`: Mem0, Hindsight, OpenViking, Letta, Zep/Graphiti, Cognee, LangMem, Supermemory, Honcho.
- `docs/research/2026-12-09-code-atlas-tools.md`: graphify, GitNexus, GitDiagram, Understand Anything, Archify, DeepWiki/Code Wiki, SCIP, CodeQL/Joern, Aider, Serena, Codebase-Memory.
- `docs/research/2026-12-09-second-brain-ux.md`: Obsidian, Tana, Capacities, Anytype, Heptabase, Notion, Mem, Reflect, Khoj; Reor archived 2026-03.
- `docs/research/2026-12-09-literature-and-vocabularies.md`: about 50 sources, DOI/arXiv checked against Crossref and arXiv; some venues are flagged "not checked".

Spot-checked against primary sources:
- Graphiti `valid_at`/`invalid_at`/`expired_at`/`episodes`, in `graphiti_core/edges.py`;
- OWL-Time is still a Candidate Recommendation Draft (2022-11-15);
- Hindsight `tags_match` any/all/exact (the repo now lives at github.com/hindsightai/hindsight).

All benchmark numbers in the field are vendor-reported. No neutral comparison exists.

### Where TyLog is different (the thesis claim)
- **Agent memory:**
  - None documented in the sources read has a propose-then-accept flow or a rule that a human decision outranks an agent write.
  - Only Letta (MemFS) and OpenViking keep memory as readable files, and neither has a rebuild-determinism gate.
  - Only Graphiti is bitemporal.
- **Code atlas:**
  - No tool links personal notes to code symbols, answers "as of" queries, or keeps human corrections across re-extraction.
  - LLM-drawn diagrams (GitDiagram, DeepWiki) are not reproducible.
- **Second-brain UX:**
  - Almost all products ship MCP. Only Capacities (mcp:read/write) and Heptabase (read-only vs write) offer real scopes.
  - Only Notion shows an editable memory store.
  - No product shows inline provenance or calibrated confidence.
- **Literature:** no peer-reviewed study found in the sources read of a human-gated promotion step for agent memory. TyLog's contribution is the Decision ledger, plus human-readable files, plus provenance to pinned inputs.
- **Licences:** GitNexus is PolyForm NC, Serena is GPL-3, the CodeQL engine is restricted, and OpenViking and Honcho are AGPL. Copy ideas only, never code.

## The primitive: Derivation
derive(source snapshot, extractor@version, config) → facts + provenance.
- The key is a full input hash: content, extractor version, model, prompt, and the context given (for example the entity candidates).
- Outputs are cached in synced `_system/derived/<extractor>@<version>/<key>.json`.
- Each pass writes a run record, `_system/runs/<run-id>.json`, with inputs, versions, output hash, counts and timings, plus the algorithm and seed for any clustering.
- The enrichment worker already does most of this (`tool/enrich_worker.py:566-596`, keyed by content_sha + PROMPT_VERSION). Two gaps: the model and the entity candidates are not in its key.
- PROV-O mapping, documented in the ADR and exported, not stored as RDF:
  - a source snapshot is a `prov:Entity`;
  - a run is a `prov:Activity`;
  - an extractor, a model or a human is a `prov:Agent`;
  - a Decision is an activity that `prov:wasInformedBy` the proposal.

## Decisions (2026-12-09, step by step, research merged)
1. **Store.** One shared core DB.
   - The drift schema (`lib/database/tylog_database.dart`, schema 9: Nodes, Edges with validFrom/validTo, Sources, SourceVersions, Chunks with embeddingModel, Annotations, FTS5 `node_search_fts`) moves into `packages/tylog_core` on plain sqlite3.
   - The app, CLI, MCP and the indexer LaunchAgent share it.
   - It lives per device and is rebuilt from the synced vault plus `_system/derived`.
2. **Reproducibility.** Synced `_system/derived/` with the full-input-hash key. Enrichment migrates into this layout.
3. **Sources.**
   - Mount pin, refresh and manifests move from `lib/github/mount_fetcher.dart` to `packages/tylog_core`. Already in place: commit pin, git blob sha1 per file, safe unzip, 20/500 MB caps, push outbox.
   - Every common file type in a mount is derived: code, md/typ/txt/rst/html, PDF, images and media, json/yaml/toml/csv. Today only `.typ` under `ext/` is indexed.
   - Incremental by content hash (the Codebase-Memory model): a changed blob re-derives only that file, then communities are recomputed.
   - A mount's `codemeta.json`, when present, supplies repo metadata. DCAT 3 is the later export shape for source manifests.
   - Agents work in two opt-in modes, chosen per agent:
     - **notes-assist** is today's MCP, improved;
     - **memory mode**: the agent is a Source, writes append-only episodes to `_system/agents/<agent>/<date>.jsonl`, and facts are promoted through Decisions.
4. **Extractors.**
   - A native tree-sitter extractor goes into the Rust crate `packages/typst_flutter/rust`. Deterministic structure; an LLM only for summaries and community names (the Understand Anything split).
   - Node fields: id `<repo>@<commit>/<path>#<kind>:<qname>`, kind (repo, dir, file, module, class, interface, enum, function, method, field, heading, doc, external), label + norm_label, file, start/end line, lang, origin (ast, llm, note, agent), extractor/version/input_sha.
   - Edge fields:
     - relation: contains, defines, imports, calls, inherits, implements, references, exports, tests;
     - confidence: EXTRACTED / INFERRED / AMBIGUOUS + score (graphify's levels; a path is only as strong as its weakest hop);
     - context, evidence file and line, extractor/version;
     - valid_from/valid_to taken from commit pins.
   - Communities are computed after extraction, with the algorithm and seed pinned in the run record and names taken from content, never from numeric ids. Hyperedges come later, from an LLM or a human only.
   - Languages in this order: Dart, Rust, Python, TS/JS; then Kotlin, Swift, Shell, data files (yaml/toml/json), doc headings (md/typ/rst); after the first parity gate: Go, Java, C/C++, C#.
   - The highest-value edge is note → symbol or note → file: a mention resolved to a code node. It carries a score and a human Decision that can supersede it.
   - Heavy runs (LLM, OCR, ASR, big AST) happen on the Studio, and the Mac only coordinates. Phones replay `_system/derived`, so the schema stays small and flat.
5. **Ontology.**
   - Keep the current pack format (the thesis basis). Add an optional `relations` block (domain, range, inverse, transitive, cardinality) only where needed. Code relation names come from the extractor list above.
   - Ship `code` and `memory` packs, auto-enabled by use.
   - Vocabularies:
     - **Now:** PROV-O (derivation mapping + export), schema.org (optional `schema` name per kind and slot), Dublin Core (~8 terms where schema.org has none: `source`, `hasVersion`, …), SKOS (aliases, tag hierarchy), a Wikidata id slot (identifier only; no lookups in the indexer).
     - **Later:** W3C Web Annotation for mention export (copy its exact/prefix/suffix selector into the Mention span format now), DCAT 3, CodeMeta.
     - **Skip:** SEON and CodeOntology (cite as precedent for core + packs; CodeOntology is Java-only and idle since 2021), OWL-Time (still a draft; store ISO 8601), FOAF.
   - Export: schema.org JSON-LD for Entities. That also covers Google's Knowledge Graph format (schema.org JSON-LD), the most likely meaning of "Google open knowledge format".
6. **Memory lifecycle.**
   - Consolidation is a scheduled derivation, nightly on the Studio plus an on-demand MCP `consolidate`. Its outputs are proposed in Incoming; exact restatements skip the LLM and are applied as auto (Graphiti does the same).
   - Facts are bitemporal, following Graphiti: valid_from, valid_to, recorded_at, superseded_at, and a `source_episodes` list.
     - Supersede: search same-scope candidates, one judge call, close the old fact's validity, never remove it.
     - A human Decision outranks an agent's. Recall can be asked as of a date.
   - Scopes: four explicit fields on every episode and fact, never inferred.
     - `agent`: the writer, and also its directory.
     - `session`: one run or conversation.
     - `visibility`: `private` (that agent only), `vault` (default: all agents and the human), or `pinned` (set by a human Decision).
     - `tags`: free scopes such as `project:tylog`, with any/all/exact match.
   - Scope rules:
     - There is no user or org field: the vault is the account.
     - An MCP connection binds one agent id. The agent reads `vault` plus its own `private`, and writes only its own episodes.
     - A fact inherits the narrowest visibility of its episodes, so a private episode can't leak through a vault fact. This rule is TyLog's own; no surveyed system has it.
   - Forgetting:
     - `forget`/`retract` writes a tombstone episode and supersedes the fact. There is no hard-delete tool for agents.
     - True erase (secrets, legal) is a separate human-only command. It rewrites the episode file, re-derives, and is logged in a run record.
     - Deletes need an explicit target; an empty filter is an error (Mem0's rule).
   - Secrets are redacted to placeholders on write, with detection on by default (OpenViking-style).
   - Seeds already exist: `save_conversation` (an episode), `upsert_record` (with owner), `propose_mention` (feeds Incoming).
7. **Query.** Local stdio MCP first.
   - Fixed verbs, no query language; under ~10 verbs in the first release.
     - Read: `recall(query, filter, as_of, budget)` (hybrid FTS + vector), `get`, `why` (provenance chain), `neighbours(id, relation)`, `history(entity)`, `affected`.
     - Write: `episode`, `propose`, `consolidate`.
   - One shared filter {agent, session, tags + match, kinds, origin, valid/recorded ranges}. `as_of` cuts both valid time and record time.
   - Answers are tiered within a token budget: L0 is id + one line, L1 is the fact + provenance ids, L2 is the source text. Ranking follows the reference graph (Aider's repo-map) so answers fit a small budget. Exit codes signal an ambiguous name or no match (as graphify does).
   - Facts are also MCP resources (`tylog://fact/<id>`), but tools stay the guaranteed path.
   - Read-only SQL views on the CLI only, for debugging and gold-set building. No SPARQL or Cypher.
8. **Views.**
   - **Agent mode picker** per agent: off / read-only / notes-assist / memory, shown as a status chip. Every agent write is reversible for 30 days.
   - **Source lens:** new origins `code`, `file`, `agent`, hidden by default. Every row and node carries an origin badge, and hidden origins show an "n hidden" counter, so nothing disappears silently.
   - **Repo atlas map:** opens scoped to one repo or community, never the whole vault. Coloured by community, edges labelled with relation and confidence, visible nodes capped behind "show more". No whole-graph hairball (graphify itself aggregates above 5,000 nodes).
   - **Memory timeline:** an editable list of episodes and facts with an as-of date picker, supersede and forget actions, and the Decision that promoted each fact.
   - **Cross-links view:** grouped by origin (human / extractor / agent), with extractor@version and score on each row, one-tap accept or hide, and restorable hides.
   - **Incoming:** batched by source and run. Accept-all only for exact restatements. Provenance shown inline (source file, extractor@version), and a count in the dock. A rejection stops the same proposal from returning.
   - Scores are labelled "extractor score", not probability, until calibration is measured.
9. **Gates.**
   - **Replay determinism:** replaying the recorded outputs gives the same derived facts, on the Mac and on the phone. A byte-identical DB hash is not claimed (arena 2026-12-09).
   - **Extractor parity vs graphify** on 3 pinned commits (one Dart, one Rust or Python, one mixed):
     - Gold is `graphify extract --code-only` at the commit, with the same ignore rules.
     - Normalise node keys as (file, norm_label, kind) and edge keys as (src, relation, dst). Drop LLM-derived nodes.
     - Report precision and recall per language, kind and relation, on EXTRACTED edges only; INFERRED is reported separately.
     - Read the top-50 misses and top-50 extras by hand.
     - Starting targets (unmeasured guesses): node and defines/imports/contains recall at least 0.95; calls/references at least 0.80.
   - **Memory benchmarks:** our own recall@k gold set, plus LongMemEval/LoCoMo run by us. Vendor numbers are never used as ranking evidence.
   - **Scale and speed:** index time per 1k nodes, DB size, recall latency on the Mac and the P30 `.profiletest`, with a ratchet. Reference points: graphify on this repo is 27.5k nodes / 40k links; Codebase-Memory does Django (49k nodes) in about 6 s.

## Still open
- Encrypt `private` agent memory at rest? Not researched.
- Is graphify's own output byte-identical across runs on one commit? Test locally before using it as gold.
- "Google open knowledge format": confirm with the supervisor (Knowledge Graph Search API or Data Commons).
- Unread sources to close before the related phase is designed:
  - for Phase D: GitNexus ARCHITECTURE.md, the `scip.proto` field list, and Understand Anything's language list;
  - for Phase G: Letta archival memory, Cognee permissions, Zep deletion and ACL, and OpenViking dedup.
- R3: move the literature list into thesis section 9 (outside `projects/thesis`, which is the Hermes folder).

## Blind spots: claims without evidence, and the literature review they need (2026-12-09)
Checked against the four reports and against what the thesis literature already cites (`docs/thesis/literature-2026-11.md` has Bergman and Whittaker and nothing else below).

**Critical: these could change a decision.**
1. **Memory poisoning and prompt injection through episodes.** Agents write episodes, and consolidation feeds them to an LLM. Nothing covers malicious or injected content becoming a "fact", or one agent poisoning another through `vault` visibility.
   - Review: memory and RAG poisoning (AgentPoison, MINJA, PoisonedRAG), indirect prompt injection (Greshake et al. 2023), MCP security analyses.
   - Affects decisions 6 and 7 and Phase G.
2. **Review fatigue.** The whole design rests on a human promoting facts through Incoming, and no source measures the cost.
   - The UX report warns of queue floods; the literature covers mixed-initiative design but not attention load at scale.
   - Review: alert and notification fatigue, automation bias and complacency (Parasuraman & Manzey 2010), calibrated trust (Lee & See 2004), triage cost in PIM.
   - Affects the RQ ("attention measurable") and the Incoming design.
3. **Note-to-code linking is traceability link recovery**, a mature software-engineering field (IR and ML methods, precision/recall protocols) that the reports missed entirely.
   - Review: Antoniol et al. 2002, Cleland-Huang et al. (traceability grand challenges), recent LLM-based trace recovery, plus entity linking (Wikification, BLINK-style) for mention → entity.
   - Affects decision 4 (the highest-value edge) and its gate.
4. **graphify as gold is unvalidated.** Parity measures agreement with another tool, not correctness. Static call graphs for dynamic languages (Python, JS) are known to be unsound.
   - Review: call-graph soundness and precision (PyCG 2021, Reif et al. "Judge" 2019, Sui et al.), plus how to build a small hand-labelled ground truth.
   - Affects the decision 9 parity gate.
5. **Erasure vs append-only.** "Never delete", plus synced derived caches, collides with GDPR Art. 17 and the right to be forgotten for third parties named in notes. MemoryBank already argues for decay.
   - Review: machine unlearning and erasure in append-only and log-structured stores, contextual integrity (Nissenbaum 2004), privacy in PKM and lifelogging.
   - Affects decision 6 (forgetting) and the synced `_system/derived`.

**Important: these weaken the evaluation.**
6. **Method for n = 1.** Every gate runs on one person's vault. External validity is missing, and so is a stated research method.
   - Review: design science research (Hevner et al. 2004, Peffers et al. 2007), single-case and autoethnographic HCI evaluation, longitudinal diary studies in PIM.
   - Affects the whole thesis.
7. **No benchmark measures what TyLog claims** (provenance, decisions, as-of recall). LongMemEval and LoCoMo are chat QA graded by an LLM judge.
   - Review: test-collection construction (Voorhees; Sanderson 2010), LLM-as-judge reliability and bias (Zheng et al. 2023, later critiques), temporal QA benchmarks (TimeQA, TempLAMA).
   - Affects the Phase G gate design.
8. **Private-scope inheritance** ("narrowest visibility of its episodes") is our own rule with no precedent.
   - Review: information-flow control and lattice models (Denning 1976), taint tracking, label propagation in provenance (provenance-based access control).
   - Affects decision 6 and the scope-leak test.
9. **Reproducibility of LLM extractors.** The literature report says no provenance work treats nondeterministic extractors; "same hash" holds only because outputs are cached. Temperature 0 is not deterministic across hardware or batching.
   - Review: LLM nondeterminism studies (2024–2025), evaluation drift across model versions, caching as a reproducibility strategy.
   - Affects decision 2 and the thesis wording.

**Useful: these sharpen the design.**
10. **Hybrid retrieval on personal data.** Fusion is assumed, not justified.
    - Review: RRF (Cormack et al. 2009), personal and desktop search (Dumais et al., Stuff I've Seen 2003), re-finding (Teevan).
    - Affects decision 7 `recall`.
11. **Agent tool-surface size.** "Under 10 verbs" and tiered L0/L1/L2 output are unmeasured.
    - Review: tool selection at scale (Gorilla, ToolLLM, RAG-MCP 2025), long-context degradation (Liu et al. 2023, "Lost in the Middle").
    - Affects decision 7.
12. **Community detection stability.** Pinning the algorithm and seed fixes determinism, not meaningfulness.
    - Review: Leiden vs Louvain (Traag et al. 2019), the resolution limit (Fortunato & Barthélemy 2007), naming clusters with LLMs.
    - Affects decision 4 and the Topics map.
13. **Graph and atlas visualisation usefulness.** Evidence is product docs and forum opinion only.
    - Review: sensemaking (Pirolli & Card 2005), graph readability and hairball reduction (aggregation, focus+context), knowledge-map evaluation.
    - Affects decision 8.
14. **End-user ontology cost.** Product evidence only.
    - Review: end-user and lightweight ontology engineering, folksonomy vs taxonomy (Golder & Huberman 2006), semantic desktop lessons (NEPOMUK, Haystack, Gnowsis): why they failed.
    - Affects decision 5. The semantic desktop is the closest historical precedent and is absent.
15. **Local-first sync of the derived cache.** There is no evidence that a synced cache stays consistent across devices.
    - Review: local-first software (Kleppmann et al. 2019), CRDTs for append-only logs.
    - Affects decision 2.

**Not evidence-backed, and measurement settles it rather than literature:** 14-min P30 index scale with derived nodes added, SQLite FTS5 + vector size on the phone, Rust tree-sitter Dart grammar quality, whether graphify's output is byte-identical across runs.

### Review findings (2026-12-09): proposed changes, awaiting the user's decision
**Security and scopes (1, 8)**: `docs/research/2026-12-09-blind-security-scopes.md`. 32 sources, all checked against Crossref or arXiv; abstracts only; background claims marked `[bg]`.
- **8, the visibility rule has precedent.** "Narrowest visibility" is Denning's lattice join, and FIDES (Costa et al. 2025) is the closest precedent for labels on LLM-derived data.
  - Change: an enum is too coarse. Following Myers–Liskov, a fact's readers are the intersection of its episodes' reader sets.
  - Change: the label covers everything in the consolidator's prompt, not only `source_episodes`.
- **8, two leaks in decision 6.**
  1. A `private` episode closing a `vault` fact leaks through `valid_to`. Instead it produces a `private` successor.
  2. `pinned` by a human is a declassification and is logged as one.
- **1, an integrity label.** MINJA poisons memory through normal queries only, so "agents write only their own episodes" is no defence.
  - Add `origin_trust` per episode. A fact inherits the lowest trust of its episodes.
  - Below `human`, a fact is never auto-applied and never supersedes a human or pinned fact.
  - Episodes with external content (web, files) default to `private`.
- **1, a quarantined consolidator** (CaMeL, the Design Patterns paper): no tools, schema-bound output, spotlighted input.
- **Decision 7:** `recall` and `why` filter by reader before ranking.
- **Phase G gate:** add an AgentDojo-style injection set plus a scope-leak property test, run on a local model.
- **Still unknown:**
  - the injection success rate against a consolidation write path (no paper measures it);
  - label creep and aggregation leaks;
  - whether spotlighting holds on local models against adaptive attacks. Nasr et al. 2025 suggests it doesn't, on its own.

**Privacy, sync, retrieval, tools (5, 10, 11, 15)**: `docs/research/2026-12-09-blind-privacy-sync-retrieval.md`. DOIs and arXiv ids checked. Unverified: the GDPR text, CJEU cases and Nissenbaum (sites blocked); EDPB guidance by title only; many arXiv findings from memory; Nextcloud conflict behaviour not read.
- **5, erasure.** The household exemption covers the owner, but a rewritten note survives in Nextcloud versions and trash, derived caches, embeddings and backups.
  - Add a human-only `erase`:
    - find everything derived from the target, using the run records;
    - rewrite it without content hashes;
    - write a synced `_system/erasures` tombstone that each device acknowledges;
    - follow a checklist to purge server versions and trash.
  - Add a `subjects` field for erasing everything about one person.
  - Crypto-shredding (`seal`) is deferred.
- **10, hybrid retrieval.** Fusion is unproven on small personal corpora, and there is no study for ru/en/pt.
  - Keep RRF as the default. A convex combination beats it once a gold set exists (Bruch 2022).
  - Add an ablation to Phase F: FTS only, dense only, RRF, convex.
- **11, tool surface.** Fewer tools is supported (RAG-MCP: 13.6% vs 43.1% selection accuracy), and so is putting key content first or last (Lost in the Middle).
  - "Under 10 verbs" has no threshold in the literature, and L0/L1/L2 tiers are unmeasured. Call both a design choice and measure them in Phase F.
- **15, synced `_system/derived`.** Changes decision 2. Failure modes:
  - the same key with different LLM output;
  - torn files;
  - dangling run records;
  - deletes resurrecting files;
  - keys that miss the model or the entity candidates.
  - Fix: write-once files named `<key>.<outhash>.json`, and sync only non-reproducible outputs (LLM, OCR, ASR). This reverses "phones replay" for AST output: deterministic derivations are recomputed per device, or the phone gets them another way (open question).

**Method and evaluation (6, 7, 9)**: `docs/research/2026-12-09-blind-method-evaluation.md`. About 75 sources, DOIs and arXiv ids checked. Two guessed DOIs resolved to the wrong papers and were dropped; two more did not resolve. Figures come from abstract-level reading, so check them before quoting.
- **6, method.**
  - Frame: design science research, with Peffers' six steps as chapter headings and FEDS evaluation episodes.
  - Generalisation is argued analytically (Lee & Baskerville, Flyvbjerg), with public benchmarks as a bridge.
  - Gate thresholds are committed to git before each run (pre-registration).
  - The report lists a 10-section method chapter.
- **7, benchmarks.** LongMemEval and LoCoMo don't measure provenance, decisions or as-of recall, so they stay only as a bridge to public work.
  - Gold set: 120 items in 4 strata, scored by rules rather than an LLM judge where possible, with a sealed test split.
  - Sizing check (arena): 30 items per stratum gives a 95% Wilson interval of about 63-91% at 80% accuracy, not ±9 points. Size each set by the smallest paired difference worth finding; the replay stratum needs no human labels.
  - Single annotator: re-label 25% blind after 14 days to get a kappa, plus a 20-item external spot check.
- **9, determinism.** Changes the wording of decision 2, decision 9 and Phase G.
  - The gate becomes **replay determinism**: the same hash over a recorded extractor cache. Extractor determinism is not claimed.
  - Fresh-run agreement is measured separately.
  - Every extraction records the model revision, prompt hash and seed.
- **Still unknown:**
  - how large the nondeterminism is on our local models;
  - whether the Mac and the P30 give the same hash from the same cache;
  - whether an LLM judge works on mixed ru/en/pt text;
  - whether the committee accepts pre-registered gates.
  - No peer-reviewed work on caching as an LLM reproducibility strategy was found.

**Attention, HCI, visualisation, ontology cost (2, 13, 14)**: `docs/research/2026-12-09-blind-hci-attention.md`. 73 sources, nearly all checked against Crossref or arXiv.
- UNVERIFIED: Pirolli & Card 2005, Groza 2007 (NEPOMUK), and Anthropic's 97% figure.
- Many lines are marked "recall" (from memory), and the 2026 agent-oversight papers are mostly unreviewed arXiv.
- **2, review fatigue.** Supported: batching, precision first, a per-day cap, and sample audits of auto-accepts.
  - Not supported: treating human approval as safety.
  - Argued against: learning auto-accept rules from accept history (Salerno 2026).
  - Changes decision 6 and Incoming: a daily proposal cap, an audit trigger when the accept rate goes above 90% (a logged starting value, not a rule), and accept / ignore / seconds-per-decision as logged metrics. The last feeds the RQ's "attention measurable".
- **13, graph usefulness.** No controlled study shows that a graph view helps personal re-finding.
  - Readability work supports aggregation, edge filtering, expand on demand, and a list or matrix fallback above about 50 nodes (a logged starting value, not a rule).
  - Changes decision 8: call the atlas a navigation aid, add the fallback, and add a usefulness gate to Phase H (task-based: re-finding time and success, graph vs list).
- **14, ontology cost.** Sauermann & Heim 2008 (Gnowsis, n=8): a small relation set (has-part, is-related) was enough. Handa's 2015 semantic-desktop post-mortem blames a heavy central store, RDF complexity, and apps treating the layer as optional.
  - Changes decision 5: about 6 visible relations at most (a logged starting value, not a rule), free tags as the entry path, and a minutes-per-pack-entry gate.
  - Supports keeping RDF as an export only.

**Code linking, call graphs, communities (3, 4, 12)**: `docs/research/2026-12-09-blind-code-linking.md`. 70 sources; 50+ DOIs and 20 arXiv ids checked (author, title, year).
- No verified id for LiSSA.
- Some figures come from search snippets: Sui median recall, Antal, FTLR 55.5%.
- Antoniol 2002, Marcus 2003 and Moran 2020 carry no numbers (abstracts unreadable).
- **3, note-to-code links.**
  - Explicit code mentions with scope context reach about 96% precision and recall (RecoDoc, Dagenais & Robillard 2012, Java API docs).
  - Prose-to-code links reach only F1 0.2–0.55 (LiSSA, ICSE 2025), and recall falls to 0.03–0.06 on the largest repos.
  - Changes decision 4: split **explicit mentions** (auto-applied above a measured precision gate) from **prose mentions** (suggestions only), and scope candidates to one repo before ranking.
  - Signal order: exact identifier, then scope context, then lexical IR. Embeddings or an LLM only re-rank.
- **4, graphify is not a valid reference.** Agreement measures consistency, not correctness.
  - Static call-graph recall is about 0.70 for Python (PyCG), 0.88 for Java (Sui), and above 0.90 for JS on a union-of-tools baseline (Antal).
  - The 0.80 calls/references target is unmeasured and may be unreachable for Python. No published accuracy exists for tree-sitter name resolution.
  - Changes decision 9: graphify parity stays as a consistency check. Correctness comes from a hand-labelled sample of about 139 edges per stratum (±0.05 at p = 0.9, 95%; our own arithmetic, normal approximation, rechecked) plus recall from an independent source (test-run traces).
  - Agreement is reported as F-measure or positive specific agreement (Hripcsak & Rothschild 2005).
- **12, communities.**
  - Pin Leiden and never fall back to Louvain silently; Louvain left up to 25% of communities badly connected (Traag et al. 2019).
  - Modularity misses small modules, and no resolution setting fixes that.
  - Add a stability gate: VI or NMI across 20 seeds and across adjacent commits. The literature gives no threshold, so set one by pre-registration.
  - LLM community names store the prompt, model and member list.
  - Even the best software clustering matches hand-recovered architectures only modestly, so communities are a navigation aid, not "the architecture".

### Review summary: decisions that would change
- **Decision 2:** sync only non-reproducible outputs, as write-once `<key>.<outhash>.json` files; the gate wording becomes replay determinism.
- **Decision 4:** split explicit and prose code mentions; scope to one repo; pin Leiden.
- **Decision 5:** about 6 visible relations (logged value, not a rule); tags as the entry path; RDF as export only.
- **Decision 6:**
  - reader-set labels (Myers–Liskov) covering everything in the prompt;
  - `origin_trust` integrity label;
  - a quarantined consolidator;
  - private successors instead of closing vault facts;
  - pinned = declassification;
  - human-only `erase` with tombstones and device acks;
  - a `subjects` field;
  - a daily proposal cap and accept-rate audit.
- **Decision 7:** filter by reader before ranking; a retrieval ablation; "under 10 verbs" is a design choice that gets measured.
- **Decision 8:** the atlas is a navigation aid, with a list fallback above about 50 nodes (logged value, not a rule).
- **Decision 9 and gates:**
  - graphify parity becomes a consistency check;
  - correctness comes from a hand-labelled sample plus traces;
  - community stability gate;
  - a 120-item rule-scored gold set with a blind re-label kappa;
  - injection and scope-leak tests;
  - a graph-vs-list usefulness test;
  - pre-registered thresholds.
- **Thesis:** design science research method (Peffers, FEDS).

**Suggested order for the extra review:** 1, 2, 3, 6 first (they can change decisions or the thesis method), then 4, 5, 7, 8, 9, then 10–15. Each round becomes a file in `docs/research/` and is merged back here.

## First slice built (2026-12-11)
Repo map, before phase A: `docs/adr/0004-repo-map-first-slice.md`. A deterministic Dart extractor in `tylog_core` (declarations and imports by line rules, areas by folder), the map saved in `_system/derived/repo-map@1/`, a scoped map page in the app and MCP `repo_map`. It does not trace calls and has no gate yet; phases C, D and F replace or absorb it.

## Phases (deferred 2026-12-13, see ADR 0009; each merges alone and passes its gate; one release at the end)
- **A. Contract.**
  - ADR "Derivation, runs and sources": the PROV-O mapping, key format, run record.
  - Provenance columns (source, derivation, extractor, version, input_sha, status) in the schema; `kVaultIndexVersion` bump.
  - Enrichment re-keyed. The Mention span uses the Web Annotation selector shape.
  - Gate: replaying a copy of the real vault twice gives the same derived facts (replay determinism).
- **B. Core DB move.**
  - The drift schema moves to `tylog_core` (sqlite3), and the app, CLI and MCP switch to it.
  - The FTS5 + vector hybrid (`lib/retrieval/hybrid_search.dart` `fuseSearchHits`, `semantic_search_controller`) moves with it.
  - Gate: the app's search results are unchanged on fixtures, and the MCP `search` becomes hybrid.
- **C. Sources in core.**
  - Mounts in `tylog_core`, a manifest per source, and Sources/SourceVersions fed by mounts. `codemeta.json` is read when present.
  - The `agent` source kind with episode files and the four scope fields.
  - Gate: re-pinning an unchanged repo is a no-op, and a changed file re-derives only that file.
- **D. Extractors.**
  - The Rust tree-sitter extractor, with the schema and language order in decision 4.
  - Document, PDF, media and data extractors are registered with versions.
  - Gate: the parity protocol in decision 9, a determinism hash, and the speed ratchet.
- **E. Ontology packs.**
  - Optional `relations` block, `code` + `memory` packs, auto-enable.
  - `schema` alignment names and the SKOS/DC/PROV-O export (TTL + schema.org JSON-LD); a Wikidata id slot.
  - Gate: the HermiT check passes on TyLog's own TTL (`tool/ontology_hermit_check.py`), and existing packs load unchanged.
- **F. Query service.**
  - One service with the verbs in decision 7, through the CLI subcommands and stdio MCP tools + fact resources.
  - Gate: an MCP test answers a cross-source question with `why` chains back to pinned inputs, within a token budget.
- **G. Memory mode.**
  - Episodes, nightly consolidation, bitemporal facts, supersede/retract/erase, scopes, secret redaction.
  - Gate: recall@k on our gold set, our own LongMemEval/LoCoMo run, the same episodes give the same facts on rerun, and a scope-leak test (a private episode never surfaces to another agent).
- **H. Atlas views and agent settings.**
  - Mode picker, Source lens, repo atlas map, memory timeline, cross-links view, Incoming batching.
  - Gate: a macOS verify-skill run, no layout shift, a single scroll.
- **I. Eval ratchet.** All four gate families wired into run records and CI (fixture vault + fixture repo).

## Checks carried from earlier problems
- Any index content change bumps `kVaultIndexVersion`.
- Writer tests compile the Typst output; parsing alone is not enough.
- The index does not sync: DBs are per device and rebuilt from synced inputs.
- Do not overload the Mac: heavy work runs on the Studio. There is one Flutter tree and a free-disk guard.
- Derived and external pages are read-only, and enrichment skips them (the OLT rule).
- Measure on the P30 `.profiletest` profile build only, never on the prod package.
- Never write inside `projects/thesis`, the Hermes folder.
- Releases: one release at the end, after all phases.

## Delegation
Work goes in small traceable pairs: one implementation step plus its gate test.
- codex luna/terra: Dart and Rust implementation.
- A Sonnet agent driving Ornith 35b on the Studio: Python extractors and consolidation prompts.
- Haiku: run-log checks.
- Background research agents: close the open sources before Phase D and Phase G.
- Flutter gates run locally.

## Critical files
- `docs/thesis/conceptual-model.md`, `docs/adr/` (new ADR)
- `lib/database/tylog_database.dart` → `packages/tylog_core` (store)
- `lib/retrieval/hybrid_search.dart`, `lib/retrieval/semantic_search_controller.dart` (search)
- `packages/tylog_core/lib/src/mounts.dart`, `lib/github/mount_fetcher.dart` (sources)
- `packages/typst_flutter/rust/src/api/` (new tree-sitter extractor next to `embedding.rs`)
- `packages/tylog_core/lib/src/ontology.dart`, `docs/ontology/*.json` (packs)
- `packages/tylog_core/bin/mcp.dart`, `packages/tylog_core/bin/tylog.dart` (query surface)
- `tool/enrich_worker.py` (re-keyed stochastic extractor)

## Verification (end to end)
Steps:
1. Mount this repo and a papers folder.
2. Write agent episodes over MCP in memory mode and run consolidation.
3. From one stdio MCP session, ask: "which notes discuss the code that handles sync conflicts, and what did I decide about it, as of last month".

Pass when:
- the answer matches gold;
- every `why` chain resolves to pinned inputs;
- replaying on the Mac and the P30 gives the same derived facts;
- the speed numbers stay within the ratchet.

## Arena findings (2026-12-09)
Verdict: `docs/research/arena/2026-12-09/verdict.md` (Astra r3 skipped to save quota). All four agents put Phase 0 first: unified against per-source lookup, with the ledger on and off, cut rules committed before the run. Verdicts: 1, 2, 3, 4, 7, 8, 9 change, and 5 and 6 keep their core. Each verdict waits for the user, one at a time.
