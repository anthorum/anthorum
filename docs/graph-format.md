# Graph format

Status: in use since December 2026; the repo map, the graph screen, `explore` and the facts of agents read it. Numbers in this page are measurements of the day they name (most of 21 December 2026, when the repository was still called berlogabob/TypstSeq; a box that mapped it then keeps that id until it maps the repository again under its new name). What is not built is in the plan (GF.3d, GF.5 to GF.8). GF.1 built: reader, writer and `anthorum graph check` (`anthorum_core` `graph_claims.dart`). GF.2a built: the repo map writes its claims (`graph_repo_claims.dart`). GF.2b built: Dart call edges. GF.3a built: a note's own links read as claims (`graph_note_claims.dart`, `anthorum graph claims`). GF.4a built: `explore` (`graph_explore.dart`, CLI and MCP) and the server cache (MCP.7). Spec review: `research/2026-12-21-graph-format-spec-review.md`. Decision: [ADR 0010](adr/0010-one-readable-graph-format.md). Plan: `plans/2026-12-21-graph-format-plan.md`. Research: `research/2026-12-21-graph-memory-tools-comparison.md`.

One format for the three graphs Anthorum has today (repo map, vault graph, agent memory), kept in plain files that a person and an agent both read.

## 1. Words

| Word | Meaning |
|---|---|
| Source | Something a person or the world made: a note, a scan, a code file at a commit. The graph never changes a source. |
| Claim | One statement "subject, relation, object" with its proof. The only record shape. |
| Maker | Who produced a claim: a parser, a model, a person, an agent. |
| View | Anything built from sources and claims: graph screen, repo map, index page, export. A view can be deleted and rebuilt. |
| Decision row | A line a person adds to `_system/decisions/*.jsonl` (exists today for mentions and facts). The only way a fact becomes memory (a fact record cites graph ids). |

## 2. Where claims live

1. **Written by a person: in the note.** A link (`#anthorum.ref-note`, or `#tylog.ref-note` in older notes), a mention, or an ontology slot of type `entity` in a note header is a claim with maker `human`. It is read from the note and is not copied anywhere.
2. **Derived by a machine: claim files.** `_system/derived/graph@1/<file-key>.jsonl`, one claim per line, lines sorted, UTF-8, `\n`. A note source has its own file (file key = `sourceKey(<note id>)`). Code sources are grouped, one file per repository area (file key = `sourceKey('<owner>/<name>:<area id>')`, the area as in the saved repo map), because thousands of small files are slow to write on Android: the map of this repository gave about 25 200 claims in 29 files. Each claim still names its own exact `src.id`. A changed source rewrites only its own file (a code file: its area's file); a file whose bytes would not change is not written. The folder can be deleted; the next scan rebuilds it from sources, except lines whose maker is a model (those are kept in `_system/graph/model/<source-key>.jsonl`, because re-running a model costs time and does not give the same answer twice).
3. **Decided by a person: decision rows.** As today (ADR 0009): `{at, fact, decision, hash, by: human}` in `_system/decisions/facts.jsonl`, and the mention decisions beside it. No tool an agent can call writes these files.

### Claims a note holds (GF.3a)

`noteClaims(index)` computes them from the saved vault index on every call; they are never written. Maker `human`, `src.id` the note id, no `src.sha`, no `src.line` (the index keeps no positions for links, slots or citations). `at` is the note's `date` (its first 10 characters when it is a day), else the day of its last edit (`modifiedMillis`, UTC), else `unknown`. A target is resolved the way the scanner resolves links (id, alias, title, file name): resolved is `extracted` with the note id as object; not found is `?<target as written>`, `inferred`, `why: target not found`; several notes is `?<target>`, `ambiguous`, `maybe` the candidate ids.

| Index data | Relation | Object |
|---|---|---|
| `NoteRef.outgoingLinks`: `#anthorum.ref-note` (older: `#tylog.ref-note`), `[[wiki]]`, legacy `source::` (targets with `://` are skipped, as in the scanner) | `links_to` | the target note, or `?target` |
| An accepted mention: the last row for (note, entity) in `_system/enrich/feedback/*.jsonl` is `accept`, and the answer was not forgotten (`at` = that row's day). Proposed but undecided mentions (`_system/enrich/by-folder/`, with legacy records in `_system/enrich/mentions/`) and rejected ones are not claims | `mentions` | the entity note |
| An ontology slot of type `entity` for the note's kind (`slotFor`), from `NoteRef.properties` and `NoteRef.partOf` | the slot name (`part_of`, `location`, ...) | the target note, or `?target` |
| `NoteRef.citations` (`@key`, `#cite(<key>)`) | `cites` | `cite:<key>` |
| `github:` or a GitHub `url:` property (`repoOfProperties`) | `about` | `owner/name` |
| A task's `files` property (`parseTaskFiles`), when its note or its project's note has a repository (`repoOfTask`); `src.quote` is the titles of the note's tasks that name it | `mentions` | `owner/name:path`, and `owner/name:path#declaration` when given |

Not claims: tags (a property of the note; tag hubs, the concept map and communities stay views), dates, attachments, tasks. A repository file a note's text names (`RepoFileMention`) needs the note's text and the saved repo maps, which the index does not hold; it is left to GF.3b.

`allClaims(storage, index)` is the one reader: note claims plus the claim files (`readVaultClaims`), one claim per key, the maker's rank deciding: `human` over `parser:` over `model:` and `agent:`; on equal rank the note's own claim, then the first file in path order.

**Against the graph screen.** `buildNoteGraph` draws the same edges from the same index: a link edge per resolved `links_to` (a mutual pair once), a citation edge to the paper page with that `citekey` or, without one, a citation hub `cite:<key>` per `cites`, a repository hub `repo:owner/name` per `about`, except a repository with one clipped page and no `github:` note (a view rule). It draws no edge for a slot set only in a note's header (`properties: (location: "lab")`): body slots (`location:: [[lab]]`) are also wiki links and are drawn as links, without the slot name. Accepted mentions are drawn because accepting writes the link into the note. Dead links are not drawn. Checked by `packages/anthorum_core/test/graph/graph_note_claims_test.dart`.

On the owner's vault (read-only, 2026-12-21: 14 006 notes, 437 feedback rows): 30 679 note claims (`links_to` 28 837, `part_of` 699, `mentions` 380, `about` 352, `parents` 174, `cites` 140, `spouse` 92, other slots 5); 268 `inferred` (`part_of` 109, `links_to` 92, `mentions` 69) and 2 `ambiguous`. `noteClaims` 0.23 s, `allClaims` 0.28 s, after 0.35 s to load the index. Against `buildNoteGraph`: 29 015 claim edges, 28 837 graph edges; only in claims 126 self-links (the graph drops a note's link to itself) and 54 accepted mentions whose link is no longer in the note; only in the graph 2 edges of the 2 note ids that two notes share (a claim names a note by id, so such notes cannot be told apart). 831 of 861 slot edges are header-only and not drawn.

### Views read the claims (GF.3b)

The graph screen draws note-to-note links, citation hubs and repository hubs from note claims (`links_to`, `cites`, `about`) through `NoteLinks` in `graph.dart`: Neighbourhood, Network (`allFiles`) and the Scope filter (PG.1). By default `NoteLinks` reads `VaultIndex.backlinksByTarget`, which the indexer builds from note claims (GF.3c, below); a caller may also supply claims directly. So neither the graph nor a filtered or scoped index resolves them again. Only `extracted` claims are drawn: a target not found (`?name`) or matching several notes (`ambiguous`) is not an edge (their review is GF.6). A note's link to itself is not drawn. Tag hubs, the concept map, Structure and Timeline stay views of the index.

### Claims made by the indexer (GF.3c)

The indexer makes each note's `links_to` claims where it builds the index (the worker isolate): `claimsByNote` in `graph_note_claims.dart`, with a `NoteClaimsCache` kept by `VaultMaintenance`, so a save resolves only the links of the notes whose bytes changed (a note keeps its claims while its file stamp, content hash and metadata source are the same and no note was added, removed or renamed: ids, titles, aliases and paths decide how a link resolves). `VaultIndex.backlinksByTarget` is made from those claims, by path (a resolved claim keeps the path its object resolved to, so notes that share an id keep their links). The UI isolate resolves nothing: `NoteLinks(index)` reads the index's backlinks, and the app's per-revision claims are gone. Every backlinks list (Linked references, entity timeline and relations, the reader, Maintenance) and rename read `backlinksByTarget`, so they read the claims without a change of their own; on the owner's vault the claim-made backlinks equal the scanner's old ones for all 6 050 targets.

The claims are not saved with `index.json`: rebuilding them from the saved index costs about 55 ms on the worker (14 006 notes) on the first scan after launch, less than reading and decoding a saved copy would, and a saved copy would need its own version and invalidation. After that a one-note save costs about 9-10 ms on the worker (the old per-scan link resolution about 5-6 ms).

On the owner's vault (read-only, median of 31 builds, same machine and run): graph build 89 ms on main before GF.3b, 96 ms now, on every build (no first-build cost: the claims arrive with the index); 16 349 nodes and 82 026 edges both. A warm worker scan (all notes reused, cold claims cache) 1 168-1 180 ms before, 1 201-1 219 ms now; the app publishes the cached index before that scan, so time to first content does not change.

**Notes that share an id.** A claim names a note by id, so two notes with one id cannot be told apart. The app never creates one (`reserveNoteId`), but a copied file keeps its id: a Finder copy, a sync keep-both copy under another name, an import. At every index build `giveDuplicateIdsNewIds` (core `duplicate_ids.dart`) gives the later note the next free `<id>-N`: of the notes sharing an id, the one with the shortest path, then the first in path order, keeps it, so links to it stay valid and every device picks the same note and the same new id (two devices fixing the same clash write the same bytes). Only the header's `id` changes, plus `attention: "new"` and an `attention_reason`, so the note shows in Incoming. Not rewritten, and left for a person (`duplicate-note-id`, in the app's Problems and as a repair card of `anthorum vault-health`): a read-only vault, a mounted folder (`ext/`), a project file, a sync conflict copy, a group keep-both copy (taking it would carry the new id over the original), a page that `anthorum dedupe --apply` left for a person to merge (a `shared-id` row in the decisions), a note without a managed header, and a note whose bytes changed since the scan read them (next scan). The index never deletes or merges: `anthorum dedupe` still does that when asked (identical article copies, daily twins). Limits: the new id is the next one free on this device, so two devices that each have a different unsynced `<id>-N` can pick different ids for the same copy (a sync conflict, no loss); a save that lands between the guard's last read and its write is lost (storage has no conditional write; the window is one file read).

On the owner's vault (read-only, 2026-12-21, 14 006 notes): 16 348 nodes and 82 025 edges before, 16 348 and 82 021 after (links 27 651 -> 27 647: a claim names a note by id, so the links of the notes that share an id are left out rather than given to the wrong note; tags 54 158 and citation/repository hubs 216 unchanged; 970 mutual). Graph build 85 ms before; 89-92 ms after with the revision's claims at hand, 140-146 ms on the first build after an index change (claims 52-61 ms).

`<source-key>` is the source id made safe as a file name on every system, and reversible: first `%` becomes `%25` and `~` becomes `%7E`; then `/` becomes `~`; then `< > : " \ | ? * #`, control characters, a trailing dot or space, and the first letter of a Windows reserved name (`CON`, `NUL`, `COM1`, ...) become `%XX` (`anthorum~anthorum%3Alib~graph.dart`, or a note id, which is usually unchanged). Ids that differ only by case and names over 255 bytes are not handled yet.

## 3. One claim

```json
{"s":"anthorum/anthorum:lib/graph.dart#layoutLayers","r":"calls","o":"anthorum/anthorum:packages/anthorum_core/lib/src/graph.dart#buildGraph","src":{"id":"anthorum/anthorum:lib/graph.dart","line":412,"sha":"9f2c0a1b33d4e5f6"},"by":"parser:repo-map@4","sure":"extracted","at":"2026-12-21"}
```

| Field | Required | Meaning |
|---|---|---|
| `s` | yes | Subject id |
| `r` | yes | Relation: a core relation (section 5) or an ontology slot of type `entity` |
| `o` | yes | Object id, or `"?name"` when the target could not be resolved (kept, never dropped) |
| `src.id` | yes | The source the claim was read from |
| `src.line` / `src.page` / `src.cell` | when known | Where in the source |
| `src.quote` | for model claims | The exact words in the source that support the claim: an exact substring of the note's raw `.typ` text (no normalising, no whitespace folding) |
| `src.sha` | yes for code files | First 16 hex of the sha1 of the source's bytes when the claim was made (the repo map's hash since rules 3; not the index's sha256 of a note) |
| `by` | yes | `human`, `parser:<name>@<rules>`, `model:<name>`, `agent:<name>` |
| `sure` | yes | `extracted`: read directly. `inferred`: a guess, with `why`. `ambiguous`: several targets fit, listed in `maybe`. `held`: a model's claim whose quote was not found in the source, with `why` |
| `maybe` | for ambiguous | The candidate object ids |
| `why` | for inferred, ambiguous, held | One short reason |
| `at` | yes | Date recorded |
| `from`, `until` | optional | When the statement starts and stops being true in the world |
| `closed` | optional | Date the claim was marked ended or replaced (the record's time, separate from `until`, as in Graphiti) |
| `replaces` | optional | The claim (by its key) this one supersedes. The old line stays and gets `until` |
| `text` | optional | A sentence, for claims that are a decision or a fact in words (`r: "states"`) |

A claim's key is the first 16 hex of sha256 over the UTF-8 of the JSON array `[s, r, o, src.id]`. No database ids anywhere.

One line is canonical: keys in the table's order (`src` inside in the order `id, line, page, cell, quote, sha`), fields without a value left out (never `null`), no spaces. Lines in a file are sorted by UTF-8 byte order and an identical line appears once.

### Repo map claims (GF.2a)

Written by `writeRepoMapClaims` whenever a map is saved into a vault (the app's Repo map "Update", `anthorum repo-map --out <vault>/_system/derived/repo-map@1/<owner>__<name>.json`). Maker `parser:repo-map@<rules>`, `at` the date the claim was first recorded (a later map keeps it while the line is otherwise unchanged, so a new map date does not rewrite every file), `src.sha` the file's hash in the map. A map without hashes (rules below 3) gives no claims.

Each area file also names the map it was made from (GF.3c): one `mapped_at` line, subject the repository, object `commit:<map commit>`, `src.id` `owner/name:<area>`, `src.sha` the commit, maker `parser:repo-map@<rules>`. A reader takes the files of a repository from the claims only when every area file has the saved map's commit and rules (`repoPathsFromClaims`; the app's `RepoFileMention` index), and reads the map otherwise, for example while a map synced from another device has no claims on this device yet. `anthorum graph check` warns `stale-map` on a `mapped_at` line from another map.

| Relation | Subject, object | Extractor | `src.line` | `sure` |
|---|---|---|---|---|
| `declares` | file, `owner/name:path#name` | top-level declarations (headings left out); Dart from rules 5 also top-level `const`, `final`, `var` (kind `constant` / `variable`) and functions with record return types | declaration line | `extracted` |
| `imports` | file, imported file | resolved imports; Go folder imports are skipped until GF.2b | none | `extracted` |
| `imports` | file, `?<package>` | imports from outside the repository, `why: outside the repository` | none | `inferred` |
| `runs` | file, script of the repository | (rules 8) build files and settings (workflows, Makefile, plist), shell, PowerShell, and the strings of Python and Dart files that start processes; documents run nothing | none | `inferred`, `named in the text` |
| `part_of` | file, `owner/name` | every file | none | `extracted` |
| `calls` | `owner/name:path#from`, `owner/name:path2#name` | Python and Rust: see below. Dart (GF.2b, rules 4): `name(`, `name<T>(`, `Type(`, `Type.named(` and `Type.static(` inside the top-level declaration `from` (a method's call counts for its class) | first line of that call in `from` | see below |
| `uses_type` | `owner/name:path#from`, `owner/name:path2#Type` | Dart only (rules 5, GF.7b): a class, mixin, enum, typedef or extension type of the repository written inside `from` outside a call: parameter, field, return, generic argument, `extends` / `with` / `implements`, `is` / `as` (`X(`, `X<T>(`, `X.y` and `@X` are left out; a declaration naming itself too) | first line of that use in `from` | as `calls` |

Area files of the repository that no longer have claims are deleted.

**Calls (GF.2b).** The map keeps, per Dart file, each top-level declaration's calls to names that some Dart file of the repository declares at top level, once per (caller, name) at its first line, plus the file's `export` and `part` targets. Text-based: comments and string contents are skipped (code inside `${...}` is read), keywords, declarations (`void f(`, `String? f(`), constructor declarations, switch-arm patterns (`Foo() =>`), annotations and member calls on an object (`x.f(`, `x..f(`) are not calls; `Type.member(` counts only when `Type` is a top-level type of the repository. The call is resolved to a declaration:

| Where the name is declared | `sure` | `why` |
|---|---|---|
| the calling file, or another file of its library (`part` / `part of`) | `extracted` | |
| exactly one file the library imports or exports (or a file that one of those exports, one level only; `show`/`hide` are not read); a `_name` never through an import | `inferred` | `by name through an import` |
| several such files | `ambiguous`, `maybe` lists them all, `o` is the first in path order | `several imported files declare this name` |

**Calls in Python and Rust (FAST.42, rules 7).** `call_sites.dart` reads them the same way; a name is looked up among the files of its own language. Python: `name(`, `module.name(` of an imported module, `Class.name(` and `self.name(` (to `Class.name`); a call from a script's top level has the file as its subject. The target is in the same file or one the file imports (through an `__init__.py` one step further). Rust: `name(`, `module::name(`, `Type::name(` (a call to `Type`) and `name!(`; the target is in the same file, a file it uses, or, `inferred`, the same crate. A method of any other object is not recorded: its type is not known. Rules 8: Rust `super::`, `self::`, `crate::` and `other_crate::` calls go to the file at that path that declares the name, or that a `pub use` there points to (`inferred`, `by its path`), and `#[path = "…"] mod x;` imports that file. Python: a module not found by its path is found by its name when only one file in the importing file's folder or above has it, or when the importing file changes `sys.path` and only one file of the repository has it.

**Documents (FAST.56, rules 8).** A Markdown, reStructuredText or Typst file `names` the repository files in its code spans, links and calls (`doc_edges.dart`), once each at the first line; these claims are derived too, not written. Typst `#import` and `#include` are `imports`.

**Members and other uses (FAST.50, FAST.51, rules 8).** The map also keeps the members of Dart classes, mixins, enums and extensions (`dart_members.dart`, named `Type.member`) and, per declaration, the uses that are neither a plain call nor a type: a function passed on, a constant or variable read, `Type.member`, `x.member`. `repoMapUseClaims` turns them into `calls` (methods, named constructors) and `reads` (everything else) claims. They are **not written to claim files**, which they would more than double: `explore` derives them from the map. A member of an object is matched by its name, so it is `inferred`, or `ambiguous` when two to four types have it; more types than that, and names every object has (`commonMembers`), are left out. A call through an import prefix (`p.f(`) is an ordinary `calls` claim since rules 8.

Not recorded: calls to names outside the repository's top-level declarations (SDK and package functions, local functions), calls in a top-level variable's initializer, and names reached only through a second re-export. Self-calls (recursion) are kept. Measured against the Dart analyzer on TypstSeq: `extracted` precision 100%, `extracted`+`inferred` precision 99.9% and recall 96.0% (`research/2026-12-21-call-edges-parity.md`). Call extraction supports Dart, Python and Rust; calls in other languages are not extracted.

## 4. Ids

| Thing | Id | Example |
|---|---|---|
| Note, entity page | the note id | `20261221-graph-format-plan` |
| Repository | `owner/name` | `anthorum/anthorum` |
| File | `owner/name:path` | `anthorum/anthorum:lib/graph.dart` |
| Declaration | `owner/name:path#name` | `anthorum/anthorum:lib/graph.dart#layoutLayers` |
| Scan page, PDF page | `<note id>#p<page>` | `20261217-ps4-loan-07#p1` |
| Cited work (no note) | `cite:<key>` | `cite:smith2020` |

These follow the citation forms of ADR 0009 with two differences: a note is cited there as `note:<id>` and here as the bare id, and a code citation there may carry `@<commit>` after the repository while a graph id never does (the version is in `src.sha`). So `note:X` is `X`, and `owner/name@abc1234:path#decl` is `owner/name:path#decl`.

## 5. Schema

The schema is the ontology that already exists (`docs/ontology/README.md`, `anthorum_core` `ontology.dart`): core classes, domain documents in `_system/settings/ontology/`, and packs. Nothing new is invented.

- A node's kind is its ontology class. Code adds three core classes: `repository`, `file`, `declaration`.
- A relation is either an ontology slot of type `entity` (`location`, `part_of`, `places`, ...) or one of the core relations: `links_to`, `mentions`, `declares`, `imports`, `runs`, `calls`, `uses_type`, `cites`, `about`, `states`, `replaces`.
- A pack adds classes and slots the way it does today. A claim whose relation is neither core nor a declared slot fails the check. Models extract only relations the schema lists.

## 6. Rules

1. **Sources are never changed by the graph.**
2. **Fresh or labelled.** Every answer to an agent starts with one line: what was read, at which commit or date, and how many sources changed since. The state is one of `current`, `behind` (commits since the map), `edited` (local files changed since the last read, named in the answer) or `unknown`. Comparing commits is not enough: uncommitted edits count. The repo map's line (GF.2a, `repoMapFreshness`) is `Map of owner/name at <commit>, as of <date>` when nothing newer is known, and `...; state: current` or `behind` only when the caller knows the repository's head. A claim whose `src.sha` no longer matches is labelled `changed`, as `recall` does today.
3. **Only changed sources are re-read**, found by content hash. Local folders can be watched.
4. **No merging by name.** Two ids become one thing only through an alias a person wrote on the entity page or a merge a person accepted in Incoming.
5. **Unresolved is kept** as `o: "?name"` with `sure: inferred`, or `ambiguous` with the candidates.
6. **A model never writes truth.** A model's claim is kept only when its quote is found word for word in the cited source; a missing or empty quote means `held`. No fuzzy acceptance. A memory needs a decision row.
7. **Nothing a model or a person stated is deleted.** Such a claim that stops being true gets `until`; a replaced one is pointed to by `replaces`. Parser claims are a view of their source: a rescan rewrites the file, and a claim the parser no longer finds is gone (the source's history is the commit or the note's history).

## 7. Doors: app, CLI, MCP

Every graph feature is one function in `anthorum_core` with three doors, added in the same change. `anthorum call <vault> <tool>` and the agent skill already run the MCP server's own tool code, so a new MCP tool reaches the shell at once; what must move in the same change is the named CLI command, `skills/anthorum/SKILL.md` and `docs/mcp.md`. A test lists the core graph functions and fails when one has no CLI command or, where agents need it, no MCP tool.

| Function | App | CLI | MCP |
|---|---|---|---|
| Check the claim files | Problems list | `anthorum graph check <vault>` | none |
| Read all claims (note claims + claim files) | Graph screen reads note claims (GF.3b) | `anthorum graph claims <vault>` | none (agents use `explore`) |
| Map of a repository | Repo map page | `anthorum repo-map` | `repo_map` |
| Explore around a node, with proof, in a token budget | Graph screen, neighbourhood | `anthorum explore <vault> <what>` | `explore` |
| How two nodes connect; what is close to one but not linked (GT.1) | Graph screen, a chosen page > How it connects | `anthorum explore <vault> <what> --to <other>`, `--near` | `explore` with `to`, `near` (no new tool) |
| Memory, also "as of a date" | Review list | `anthorum recall --as-of` | `recall` |
| Propose a memory (waits for the owner) | Incoming | `anthorum facts propose` | `remember` (proposal only) |
| Accept, retract, replace a memory | Review list | `anthorum facts accept|retract|supersede` | none, by design |
| Export Mermaid, GraphML (GF.6) | Graph screen, Views menu: Export as Mermaid / GraphML | `anthorum graph export` | `explore` with `format` (no new tool) |

MCP stays on the 2026-07-28 spec (decision of 15 Dec 2026); agents that prefer a shell use `anthorum call` and the skill. Agents get two graph tools (`explore`, `recall`) plus `repo_map`; no tool per query type. Budgets count tokens. The server keeps the index, claims, maps and decisions between calls (MCP.7, built with `explore`).

### Explore (GF.4a)

`exploreGraph(storage, what:, depth:, relation:, budget:)` (`graph_explore.dart`) answers "what does this connect to" from `allClaims`, the saved repo maps, the saved index and the decisions. Doors: `anthorum explore <vault> <what> [--depth 1|2] [--relation r] [--budget n]` and the MCP tool `explore`. Reads only.

**Resolving `what`**, first rule that matches: an exact node id (note id, claim subject or object, `owner/name`, `owner/name:path`, `owner/name:path#decl`, or `path` / `path#decl` without `owner/name:` when a saved map has it; several maps: the candidates list); an exact note title or alias; a declaration name, file name or file path in a saved repo map; a class member by its own name (`save` for `Store.save`); every word of `what` in a note title, declaration name or file path. When a single word matches only by the last rule, the answer says `No node is named "<what>". A guess, ...`. Several matches inside the first rule that matches: up to 8 lines `- <id>  (<kind>, <where>)` (most connected first) and `Call explore again with one of these ids`, nothing else. No match (GF.7b): a word fallback first. `what` is split into words (camelCase and snake_case split, a plural `s` dropped, stop words such as `where`, `how`, `the` left out) and compared with the words of note titles and aliases, file paths and declaration names; up to 5 nodes sharing the most words follow the line `No node is named "<what>". Word matches (not graph facts):`, each with its kind, place and the shared words, then `Call explore again with one of these ids. Nearest names: ...`. Only when no word is shared: one line `Nothing matches "<what>". Nearest names: a, b, c` (edit distance over note titles, note ids and declaration names). The map keeps no doc comments and the vault's full-text search index is not read: titles and names only.

**Output**, plain ASCII lines, never a line cut in half:

1. Freshness: `Map of owner/name at <commit>, as of <date>` for a code node (rule 2), `Vault index as of <date of the saved index>` for a note; both, code first, when the node's claims come from both. From the CLI and MCP (GF.7b) the code line goes on with what a checkout says: the working directory and each `--checkout <dir>` count when their git `origin` is the mapped GitHub repository (`--checkout owner/name=<dir>` when it says something else). `; fresh: ...` when its HEAD is the mapped commit and no mapped file differs from the map (an edit that was there when the map was made counts as mapped); `; STALE: checkout HEAD <sha> is not the mapped commit` and/or `; STALE: uncommitted edits to N mapped files (a, b, c, ...)`; `; freshness not checked: no checkout of owner/name on this disk` when none is found. A renamed mapped file counts as edited; when `git status` fails the line says `uncommitted edits not checked` instead of `fresh`. The app passes no checkout and keeps the plain line.
2. When every code id of the answer is inside one repository, the line `Ids below are inside owner/name:` and those ids without `owner/name:` (note ids, `?name` and ids of other repositories stay whole; also in the candidates list). Then the header: `<id>  <kind>` (the note's kind, `repository`, `file`, `declaration`, `work`, `unresolved`), then title and path, `<def kind> <name> - <path>:<line>`, a file's language, lines and area, or a repository's file count.
3. `Decisions (accepted):` that cite the node: a note as `note:<id>`; a file by any citation of it or of its declarations; a declaration by a citation of it or of its whole file (not of a sibling declaration); a repository by any citation into it. At most half the budget, then `... N more decisions`, each `- [<label>] <statement> · <fact id>` with the label `recall` prints (`same`, `changed`, `missing`, `unchecked`); undecided ones only as `Not yet decided: N`. Decisions that rest on text the person changed or removed are not shown, only counted: `Held back: N decisions rest on text the user changed or removed.` (ADR 0013).
4. Groups, a heading per relation and direction (`links to` / `linked from`, `mentions` / `mentioned in`, `calls` / `called by`, `uses type` / `type used by`, `reads` / `read by`, `runs` / `run by`, `names` / `named in`, `imports` / `imported by`, `declares` / `declared in`, `part of` / `has parts`, `about` / `subject of`, `cites` / `cited by`; other relations by name). A file's answer starts with who uses it, `used by app (N)`, `used by tools (N)`, `used by tests (N)`, followed through `part` files and libraries that only export it (`file_users.dart`), and `tests that reach it: N`; a library that exports it stands under `exported by`, the plain importers only with `relation: imports`. One line per item: `- <id>`, its place (a note's path; `line N` for a declaration, whose id already names its file; under `called by` and `type used by` the line of the first call or use, GF.7), and a marker only when the claim is not `extracted`: `(inferred: <why>)`, `(one of: a, b)`, `(not found)` for a `?name` link target, or the claim's own `why` for other `?name` objects. Imports from outside the repository are not items: the `imports` group ends with one line `outside: crypto, dart:convert` (eight names, then `+N`); each counts as a shown claim. Items sorted by how many claims the other node has, then id. `relation` keeps only that relation's groups.
5. `depth: 2`: `One step further:` with the five most connected neighbours, one line each with their claim count and group sizes.
6. Budget in tokens (characters / 4, 200-10 000, default 1 500). The groups share it round-robin, so none starves; a shortened group ends with `... N more (ask with relation=<r>)`. Last line always: `N claims around this node, M shown`.

The MCP server (MCP.7) keeps what explore reads (index, claims, maps, decisions) between calls and reloads it when the saved index's size or date, or the newest date in the claim folders, the repo-map folder or the decisions, changes. `anthorum call` reads fresh each time.

Shorter ids and the `outside:` line cut `explore checkClaims` on the map of this repository from 1 801 to 1 543 characters and `explore packages/anthorum_core/lib/src/graph_claims.dart` from 2 180 to 1 714.

Cost on a temp vault holding the repo map claims of this repository (33 139 claims, no notes): an `explore` call that loads everything takes 95-150 ms in process; with the cache a second call takes 1-2 ms in process and 2-3 ms as an MCP round trip (the first round trip, 1.9 s, includes starting `dart run`).

### Ways (GT.1)

`GraphWays` (`graph_paths.dart`) walks edges in both directions. `between(a, b)` is the cheapest way: a step costs 1, and passing through a node costs a quarter of the natural logarithm of its number of neighbours on top, because a plain shortest way runs through the busiest tag and says nothing. A direct edge always wins. `closeTo(a)` ranks what shares neighbours with a node but has no edge with it, a shared neighbour counting less the more neighbours it has (Adamic and Adar). The app walks the graph of the pages (`waysOfBox`); `explore` walks the `extracted` and `inferred` claims, the tags on two notes and more, and the repo maps. It passes only through nodes that are there: a name that only a claim holds (a missing page, a page closed to an online chat) is no step. Ideas compared on 2 January 2027: mThreads (shortest path, closeness), the Obsidian plugins Path Finder, Graph Analysis and Journey (skipping busy notes); no code was taken.

### Exports (GF.6)

`exportClaims(claims, format:, unsure:)` (`graph_export.dart`) writes claims as `mermaid` (a `graph LR` flowchart) or `graphml`. One edge per claim, sorted, so the same claims give the same text. `extracted` claims are solid (`-->`, GraphML `style` `solid`), `inferred` dashed (`-.->`, `dashed`); `ambiguous` and `held` are left out unless `unsure` is set, and then an ambiguous claim also draws a dashed edge to each `maybe` id. Labels are the ids; GraphML edges keep `relation`, `sure` and `by`. `claimsAround(claims, id, depth:)` keeps the claims within 1-2 steps of a node.

Doors: `anthorum graph export <vault> [--format mermaid|graphml] [--about <id>] [--depth 1|2] [--unsure] [--out <file>]` (`--about` resolves like `explore`; several or no matches print explore's list and exit 1); MCP `explore` with `format: mermaid|graphml` (and `unsure`) returns the export around the one matching node instead of the text answer, so agents get no extra tool; the graph screen's Views menu has Export as Mermaid and Export as GraphML for the claims touching the notes on screen (save dialog on desktop, share sheet on phones).

### Review of unsure claims (GF.6)

No new screen: each kind waits where its kind already lives.

| Kind | Where | Row | Action |
|---|---|---|---|
| A note's link that fits several notes (`ambiguous`) | Problems, `ambiguous-link` | note, `ambiguous link: <target>` | Pick: a sheet lists the notes it may mean; the pick rewrites that note's `#anthorum.ref-note("<target>")` calls and `[[<target>]]` links to the id (label kept, `[[id|target]]`) as a heal record (`pickTargetRecords`, detector `pick-target`, tier 2) through the heal ledger, with Undo on the snack bar |
| A link to no note (`?name`) | Problems, `broken-link` | note, `unresolved link: <target>` | tap opens the note; Triage creates pages |
| A model or agent claim `held`, or `ambiguous` with `maybe` | Problems, `unsure-claim` (info) | the note it comes from, `s r o`, then `Held` or `Could be a, b`, who made it, why, the quote, the line | tap opens the note; deciding waits for GF.5 (none exist yet) |
| A proposed memory | Incoming, decision tiles | statement; `New decision · agent · source · from/until · cites` | Accept, Retract (existing) |

The parser's own ambiguous code calls (repo map) are not listed: nothing in the app can settle them. With no claim files the `unsure-claim` group is simply absent.

## 8. What a person sees

People do not read claim lines. They read: the entity page (links grouped by relation, each with its source), the repo map, an index page per repository and area (one line per item; agents read it first), and one review list of everything waiting for a decision (proposed memories, held claims, merge offers) with the proof beside each row.

## 9. Decided after the spec review (2026-12-21)

Review: `research/2026-12-21-graph-format-spec-review.md`. Choices of the plan's author; the owner can overrule any of them before the step that builds it.

| Review item | Choice | Built in |
|---|---|---|
| 1. Claim folders would sync and conflict | `_system/derived/graph@1/` stays local: it is left out of sync (`sync_paths.dart`, which Nextcloud and P2P both use) and each device rebuilds it from its own sources (cheap, no model); the app writes a repo map's claims also when the saved map is current, so a map synced from another device gets them. `_system/graph/model/` syncs, with a line-union merge (lines are sorted and unique, so a union is safe) | exclusion done in GF.2a, merge GF.5 |
| 2. Rewrite vs nothing deleted | Rule 7 now covers model claims and decisions only | done in this spec |
| 5. Same key at several lines | One key per subject, relation, object and source; `src.line` is the first place | GF.2 |
| 6. Decision rows decide facts, not claims | A memory stays a fact record (ADR 0009 unchanged) that cites graph ids; decision rows keep their shape. No new row type | GF.4 |
| 7. Repo map cannot fill every field | GF.2 names the extractor per relation; `at` is the scan date | GF.2 |
| 10. `src.sha` for notes | Not required for note sources | done in GF.1 |
| 11. Relation check without the subject's kind | Accept a relation when any slot of that name has type `entity`, until claims carry kinds | done in GF.1 |
| 12. Quotes on code sources | `graph check` warns `quote-unchecked`; the writer that has the file bytes (GF.2 update, GF.5) checks the quote and holds the claim when it is not found | warning in GF.1 |

## 10. Open points

- File count: code sources are grouped by repository area (GF.2a, section 2); notes still have one file each. Measure on a real vault before grouping notes.
- `from` / `until` on code claims are not used (the commit is the time).
- Where model claims are kept (section 2) trades a clean "delete and rebuild" for cost; revisit after GF.5.
- Users of the compared tools complain most about setup, wrong indexes and speed, not about missing proof. The check command and the freshness line must stay fast on a large vault; measure in GF.1.
