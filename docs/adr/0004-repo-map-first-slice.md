# 0004 - Repo map: the first slice of the code atlas

- Status: accepted
- Date: 2026-12-11

## Context

The Tylog-Agent-Memo plan (`docs/plans/2026-12-09-tylog-agent-memo/README.md`) describes a full code atlas in nine phases (AM.A to AM.I), with a Rust tree-sitter extractor in phase D. None of it was built, and phase A waits on a review of the memo's proposed decision changes.

On 2026-12-11 Andre chose what a repo graph is for first, from four uses: orient in a repository he clipped, link notes to code, give agents a cheap map, and see change over time. Evidence from the Studio vault (2026-12-11):

- Own writing rarely names code. 3% of 4,035 notes and 1% of 1,034 dailies mention a code-like name. Thesis notes reach 14%, mostly file paths.
- Clipped pages point at repositories all the time. 326 articles are clipped GitHub pages (`url` property inside a repository), and about 7,500 github.com links appear across 5,066 articles.

So the first slice is: a clipped GitHub page or a project with `github` leads to a map of that repository, and agents read the same map over MCP.

## Decision

1. **Our own deterministic extractor, in Dart, in `tylog_core`.** `buildRepoMap` reads files, top-level declarations (with line numbers) and imports with line-based rules for Dart, Python, Rust, JS/TS, Go, Kotlin/Java, Swift, C/C++, C#, Ruby, PHP, Lua, GDScript, shell, and Markdown/Typst headings. Imports are resolved inside the repository (pubspec packages, Python packages and `src/` layouts, Rust `mod` and `crate::`, relative JS/TS, Go modules, C includes, JVM imports, Godot `res://`). It runs on every device, phones included, with no Python and no native code.
   - Not graphify import: graphify needs Python and an install on each machine, and phones could not refresh a map. Its output stays the reference for a later parity check (memo decision 9).
   - Not tree-sitter yet: phase D is still the path to `calls` edges. This slice does not trace calls and says so in the view.
2. **Areas by folder, not by clustering.** An area is a top folder. Container folders (`packages`, `crates`, `apps`, ...) and a folder holding more than a third of the code (`lib`, `src`; not `test` or `docs`) split into their subfolders. The same files always give the same areas. This follows the review's "pin the algorithm" point without needing Leiden.
3. **Pin by commit, read in memory, save the map in the vault.** "Map this repository" pins the default branch's current commit, downloads that zipball, reads it in memory (nothing written to disk), and saves `_system/derived/repo-map@1/<owner>__<name>.json`. The map carries the commit and an `inputSha` over every path and content hash. "Update" downloads only when the commit changed. The map syncs, so other devices and agents read it without downloading. This is not an extension mount: a mount would sync to every device, refresh there every six hours and index the repository's `.typ` files. Mounts join in phase C.
4. **One repository per view.** The map screen draws areas as a circle of nodes (sized by files, lines where one area imports another) only up to 24 areas; above that it is a list (memo review: node-link reads worse than a list on bigger graphs). Files open on GitHub at the pinned commit.
5. **Agents get the same map.** MCP `repo_map` and `tylog repo-map` print a plain overview within a character budget: areas and what they use, files ranked by how many files import them (Aider's repo-map idea), outside packages, or one area's files with declarations.

## Consequences

- A working repository map today, on every platform, with no LLM and no new dependency.
- Map quality is unmeasured. Declarations and imports come from line rules, so they miss multi-line signatures, macros, dynamic imports and calls. The parity check against graphify and a hand-labelled sample (memo decision 9) still apply before anything builds on these edges.
- The map file is derived and reproducible from the commit, yet it is synced (memo review decision 2 would sync only non-reproducible outputs). Phones cannot cheaply re-derive a big repository, so syncing wins for now.
- Note-to-code links, change between pins, and the move into mounts and the core DB stay in the memo's phases C, D and F.

## Update 2026-12-12: accuracy check and rules revision

- The parity check ran (`docs/research/2026-12-12-repo-map-parity.md`). graphify reads no Dart, so Dart is checked against the Dart analyzer's parser instead. The extractor stays line-based; the top misses were fixed in place.
- Maps carry `rules` (`repoMapRules`, now 2). A map with older rules is rebuilt on "Update" even on the same commit. The folder stays `repo-map@1`, since the file format did not change.
- Build output (minified JS, `*.g.dart`) is listed as `generated` and not read as code.
- Test repositories are Andre's FlowGroove app and TyLog itself. Bulk mapping of the clipped GitHub articles is dropped.

## Update 2026-12-13: content hash per file (rules 3)

Each file in a map carries the first 16 hex digits of its sha1 (`sha`), and the change between pins compares those hashes, so a body edit with the same lines and names counts as changed (Andre's review: `retries() => 3` → `0` was invisible). Maps with older rules rebuild on Update. Agent memory citations use the hash (ADR 0009).

## Update 2026-12-13: always a graph, a layers diagram, and a place in the knowledge graph

Decision 4 is replaced. Andre on 0.38.5, looking at FlowGroove's 48 areas as a list: "no real repo map? like graph thet we have?" and "graph and diagrams. it must be representative as our core concept".

- The map page always draws the areas with the app's graph view (`GraphView`, the same force layout as the vault graph). The 18 biggest and most connected code areas are drawn one by one; the rest fold into one node per top folder (`lib (6 more)`) and one "Other folders" node for folders with no code. Open on a group shows its areas; Open on an area adds its 12 most imported files with the imports between them; Open on a file goes to GitHub at the pinned commit. `lib/widgets/repo_map_graph.dart`.
- A second view, Layers, draws the same nodes with the diagram engine's layered layout (`layoutLayers`): an area sits above the areas it imports, so entry points are on top and foundations at the bottom.
- The repository is a hub (`repo:owner/name`, a work node) in both graphs. On the map page the notes about the repository link to it, and the note the map was opened from links to the files it names. In the vault graph, a repository named in a note's `github` property, or clipped two or more times, becomes a hub linked from those notes; Open on it opens the map. A single clipped page adds no hub, so the 326 clipped repositories do not bury the graph.

## Update 2026-12-21: call sites (rules 4)

Dart files in a map carry each top-level declaration's calls to repository names (`calls`) and their `export`/`part` targets; the map writes them as `calls` graph claims (GF.2b, `docs/graph-format.md`). Measured against the Dart analyzer: precision 99.9%, recall 96.0% ([research](../research/2026-12-21-call-edges-parity.md)). Maps with older rules rebuild on Update.
