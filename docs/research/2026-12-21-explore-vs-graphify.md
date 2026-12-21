# explore vs graphify on TypstSeq (GF.7, 2026-12-21)

The plan says graphify stays in the repo until `explore` is measured at least equal on the same questions. This report is that measurement.

## Verdict

**explore is better overall.** It is better on callers, impact and type uses, equal on imports, slightly worse on declarations (it misses top-level constants), and both tools fail all three free-text questions.

| Category (questions) | explore: correct yes / partly / no | explore: gold items found | graphify: yes / partly / no | graphify: found | Result |
|---|---|---|---|---|---|
| Who calls X (8) | 7 / 1 / 0 | 39 / 40 | 0 / 0 / 8 | 0 / 40 | explore better |
| Where is X declared (5) | 4 / 0 / 1 | 4 / 5 | 5 / 0 / 0 | 5 / 5 | graphify slightly better |
| What does file X import (5) | 5 / 0 / 0 | 32 / 32 | 5 / 0 / 0 | 29 / 32 | equal (explore complete) |
| What breaks if X changes (5) | 5 / 0 / 0 | 83 / 83 | 0 / 0 / 5 | 0 / 83 | explore better |
| Type uses (4) | 3 / 1 / 0 | 10 / 21 | 1 / 1 / 2 | 2 / 21 | explore better, both incomplete |
| Free text (3) | 0 / 0 / 3 | 0 / 8 | 0 / 0 / 3 | 0 / 8 | equal (both fail) |
| **All (30)** | **24 / 2 / 4** | **168 / 189** | **11 / 1 / 18** | **36 / 189** | **explore better** |

Scoring note (GF.7b check): T1 (both tools 1 of 2) and T4 (explore 4 of 8) are `yes` with half the gold because the pre-set rule reads "yes = everything stated is right and at least half of gold found". The rows follow that rule and stay as scored. Read strictly (yes = all gold found), T1 moves to `partly` for both tools and T4 to `partly` for explore: types become explore 1 / 3 / 0, graphify 0 / 2 / 2, and the totals explore 22 / 4 / 4, graphify 10 / 2 / 18. The verdict does not change. The GF.7b held-out run below uses the same rule, so its numbers compare with this table.

Cost per answer: explore returned 37 376 characters for all 30 questions (median 0.10 s per call, saved map, no server cache), graphify 60 030 (median 0.79 s; free-text queries alone printed 35 587 characters without a right answer).

## Method

- 30 questions written before either tool was asked (`questions` below): 8 callers, 5 declarations, 5 imports, 5 impact, 4 type uses, 3 free text. 11 come from today's real lookups (explore-dogfood rows 1-19), 17 from what the GF.2-GF.6 commits touched, 2 are new.
- Gold, written before scoring: callers and impact-by-callers from the Dart analyzer (`tool/repo_map_parity/dart_gold/bin/calls.dart` over `lib`, `test`, `packages/anthorum_core/{lib,bin,test}`; resolved calls grouped by calling top-level declaration); declarations, imports and importers from the source; type uses by reading every file that names the type; free text by reading the code.
- Tree: branch `claude/project-thread-4jq32z` at c08acb4d (GF.7 part 0, which only changed the caller line explore prints, before any question was run).
- explore: `anthorum explore <vault> <what>` (compiled CLI), default budget 1 500 tokens, on a map built fresh from that tree. One call per question.
- graphify 0.9.125: `graphify update .` (code extraction, no LLM) in the same tree, then `graphify explain X` (callers, declarations, imports, types), `graphify affected X` plus `graphify explain X` (impact: both, best counted), `graphify query "..."` (free text). When graphify answered "Ambiguous" (3 times: `mcp.dart`, `graph_claims.dart`, `graph_note_claims.dart`) it was asked again with the node id it offered; explore never asked to choose. Characters and seconds include every call.
- Scoring was blind: each question's two answers were shuffled into A and B (seed 721) with the tool commands removed, and Codex `gpt-6.1-terra` scored them against the gold without being told the tools (rules: same file and calling declaration counts as found; a choice list or "nothing matches" finds 0; `yes` = all stated items right and at least half of gold found). I checked B2, B5 and D4 by hand; they agree.
- Nothing in explore was changed after the answers were seen; the improvements below are listed, not built.

## Misses

**graphify**
- No cross-file Dart calls: every caller and impact question found 0 (0 of 123 items). `explain` lists only `defines` from the file; `affected` lists the defining file. The one-file freshness probe (a new function calling `exportClaims`) was also recorded without its call edge.
- Files as nodes collide with same-named import nodes (`graph_claims.dart` = the file and the import string), so file questions need a second call, and `affected` on the file id still found no importers.
- Type uses: only the declaration (T2, T4), one file for `AgentFact`.
- Imports: 3 of 32 missing (`atlas_views.dart`, `fact_store.dart`, `bin/anthorum.dart` - relative and `show` imports).
- Free text: 6-17 k characters of loosely related nodes per question, none of the gold places.

**explore**
- Top-level constants and variables are not in the map: `detectorTier` is "Nothing matches" (D4).
- Type uses are not edges: only constructor calls show, so `AgentFact` 4 of 10 files, `HealCard` 4 of 8, `NoteClaimsCache` 1 of 2 (scanner.dart takes it as a parameter type).
- `buildRepoMap` misses its caller `lib/repo_map_service.dart#updateRepoMap` and lists one test helper the gold groups differently (C5, 13 of 14).
- Free text finds nothing (only names match): F1-F3 "Nothing matches".

## Freshness after a one-file edit

| | Rebuild after the edit | Full build | Says when it is stale |
|---|---|---|---|
| explore | 2.7 s (whole repo map; no incremental path) | 2.8 s | Partly: the first line names the map's commit (`Map of berlogabob/TypstSeq at c08acb4`), so a reader can compare it with HEAD; nothing warns about an uncommitted edit, and the new function was simply "Nothing matches" until the rebuild |
| graphify | 8.4 s (`graphify update .`, 1 of 3 984 files re-extracted, reclusters) | 20.8 s | No: `explain` on the edited symbol said "No node matching" until the update, with no staleness line |

After the rebuild explore showed the new function and its call; graphify showed the function but not its call.

## Improvements for explore (listed in GF.7; 1-4 built in GF.7b, see below)

1. Top-level `const` / `final` / `var` declarations as map defs (D4): small, about 40 lines in the Dart scanner plus a test; rules version bump.
2. Type-use edges (`uses_type`: parameter, field, return and generic types) so "where is X used as a type" and impact cover them (T1-T4): medium, about 150-250 lines plus tests; rules bump; check parity with the analyzer's element references.
3. Free-text fallback: when no name matches, search note titles, declaration doc comments and file paths for the words and return the top 5 nodes (F1-F3): medium, about 100 lines reusing the search index for notes; doc comments need the map to keep them (size grows).
4. A stale warning: compare the map's commit with `git rev-parse HEAD` (and a dirty tree) when the repository is on disk, print one line: small, about 30 lines.
5. Incremental map update for one changed file: medium; only worth it if 2.7 s becomes a problem on bigger repositories.

## Raw table

| Q | Category | Question | Gold | explore found | explore correct | explore chars | explore s | graphify found | graphify correct | graphify chars | graphify s |
|---|---|---|---|---|---|---|---|---|---|---|---|
| C1 | callers | Who calls pickTargetRecords? | 2 | 2 | yes | 1252 | 0.17 | 0 | no | 346 | 0.78 |
| C2 | callers | Who calls readFactRecords? | 6 | 6 | yes | 1184 | 0.16 | 0 | no | 333 | 0.77 |
| C3 | callers | Who calls allClaims? | 4 | 4 | yes | 1093 | 0.1 | 0 | no | 358 | 0.77 |
| C4 | callers | Who calls exportClaims? | 4 | 4 | yes | 761 | 0.1 | 0 | no | 337 | 0.78 |
| C5 | callers | Who calls buildRepoMap? | 14 | 13 | partly | 2653 | 0.1 | 0 | no | 319 | 0.78 |
| C6 | callers | Who calls giveDuplicateIdsNewIds? | 2 | 2 | yes | 1306 | 0.1 | 0 | no | 362 | 0.78 |
| C7 | callers | Who calls applyHealRecord? | 4 | 4 | yes | 994 | 0.1 | 0 | no | 343 | 0.77 |
| C8 | callers | Who calls refNoteCalls? | 4 | 4 | yes | 999 | 0.1 | 0 | no | 523 | 0.78 |
| D1 | declared | Where is NoteClaimsCache declared? | 1 | 1 | yes | 491 | 0.1 | 1 | yes | 473 | 0.78 |
| D2 | declared | Where is factDecisionSubtitle declared? | 1 | 1 | yes | 620 | 0.1 | 1 | yes | 317 | 0.81 |
| D3 | declared | Where is AtlasBar declared? | 1 | 1 | yes | 979 | 0.1 | 1 | yes | 409 | 0.79 |
| D4 | declared | Where is detectorTier declared? | 1 | 0 | no | 87 | 0.12 | 1 | yes | 332 | 0.78 |
| D5 | declared | Where is LinkResolver declared? | 1 | 1 | yes | 3133 | 0.1 | 1 | yes | 923 | 0.78 |
| I1 | imports | What does packages/anthorum_core/lib/src/graph_export.dart import? | 1 | 1 | yes | 536 | 0.1 | 1 | yes | 1692 | 0.78 |
| I2 | imports | What does lib/widgets/atlas_bar.dart import? | 8 | 8 | yes | 1096 | 0.1 | 7 | yes | 1817 | 0.78 |
| I3 | imports | What does packages/anthorum_core/lib/src/graph_explore.dart import? | 12 | 12 | yes | 1694 | 0.1 | 11 | yes | 2345 | 0.78 |
| I4 | imports | What does packages/anthorum_core/bin/mcp.dart import? | 7 | 7 | yes | 1829 | 0.1 | 6 | yes | 2267 | 1.14 |
| I5 | imports | What does lib/widgets/fact_decision_tile.dart import? | 4 | 4 | yes | 705 | 0.1 | 4 | yes | 1614 | 0.78 |
| B1 | impact | Which files break if packages/anthorum_core/lib/src/graph_claims.dart changes (who imports it)? | 7 | 7 | yes | 1910 | 0.1 | 0 | no | 2849 | 1.52 |
| B2 | impact | What breaks if healSha changes (its callers)? | 20 | 20 | yes | 2540 | 0.1 | 0 | no | 603 | 1.65 |
| B3 | impact | What breaks if loadExploreData changes (its callers)? | 4 | 4 | yes | 1437 | 0.1 | 0 | no | 648 | 1.64 |
| B4 | impact | Which files break if packages/anthorum_core/lib/src/graph_note_claims.dart changes (who imports it)? | 5 | 5 | yes | 1692 | 0.1 | 0 | no | 2959 | 1.54 |
| B5 | impact | What breaks if typstString changes (its callers)? | 47 | 47 | yes | 5476 | 0.1 | 0 | no | 780 | 1.68 |
| T1 | types | Where is NoteClaimsCache used as a type? | 2 | 1 | yes | 491 | 0.11 | 1 | yes | 473 | 0.82 |
| T2 | types | Where is ExploreData used as a type? | 1 | 1 | yes | 432 | 0.1 | 0 | no | 340 | 0.83 |
| T3 | types | Where is AgentFact used as a type? | 10 | 4 | partly | 1058 | 0.1 | 1 | partly | 421 | 0.8 |
| T4 | types | Where is HealCard used as a type? | 8 | 4 | yes | 650 | 0.1 | 0 | no | 260 | 0.79 |
| F1 | free | Where are proposed facts (agent memory proposals) shown in the app? | 2 | 0 | no | 92 | 0.12 | 0 | no | 12382 | 0.82 |
| F2 | free | How does the app export or share a file? | 4 | 0 | no | 96 | 0.12 | 0 | no | 16781 | 0.82 |
| F3 | free | Where is the graph screen's menu (views, export) built? | 2 | 0 | no | 90 | 0.12 | 0 | no | 6424 | 0.83 |

## Gold

The gold answer items per question (analyzer calls, imports, reading) are in `2026-12-21-explore-vs-graphify-gold.json` beside this file. The tools' raw answers stayed on the Mac (about 180 KB) and were not committed.

## After the fixes (held-out)

GF.7b built improvements 1-4 and fixed the C5 miss, then measured again on 12 questions written and committed (de0b3e26, `2026-12-21-explore-held-out.json`) before any fix and not looked at again until this run.

**What changed (map rules 5).**
- Top-level `const`, `final` and `var` are declarations (kind `constant` / `variable`). Calls in their initializers count from them.
- A function with a record return type (`Future<(RepoMap, String?)> updateRepoMap(`) was not a declaration. That was the C5 miss. It was a scanner bug and is fixed.
- New relation `uses_type`: a repository type written in a declaration outside a call (parameter, field, return, generic argument, `extends` / `with` / `implements`, `is` / `as`). It is resolved like `calls`. Explore shows it under `uses type` / `type used by`, which is part of what explore lists as "what breaks if X changes".
- Free text: when no name matches, up to 5 word matches over note titles, file paths and declaration names, under a line saying they are word matches, not graph facts. Doc comments are not added to the map, and the vault's full-text search index is not read. Titles and names were enough for 3 of 3 held-out questions, and comments would grow every map.
- Stale line: from the CLI and MCP the first line says `fresh`, `STALE: checkout HEAD ... is not the mapped commit`, `STALE: uncommitted edits to N mapped files (...)`, or `freshness not checked: no checkout of owner/name on this disk`.

**Parity against the analyzer** (`tool/call_edges_parity.dart`, lib + packages/anthorum_core/lib at de0b3e26):

| Edges | Before (rules 4) | After (rules 5) |
|---|---|---|
| `calls`, extracted | P 100%, R 45.6% | P 100%, R 46.9% |
| `calls`, extracted + inferred | P 99.9%, R 96.0% | P 99.9%, R 97.9% |
| `uses_type`, extracted | - | 1 316 edges, P 99.1%, R 38.0% |
| `uses_type`, extracted + inferred | - | 3 314 edges vs 3 429 gold, P 99.6%, R 96.3% |

The analyzer gold for type uses is `NamedType` references outside constructor names and annotations, from the top-level declaration that writes them (`dart_gold/bin/calls.dart`, `types`). Rules 5 also counts calls made in top-level variable initializers, so the analyzer's `var:` edges now count. Before, they were left out.

**Size and time** (TypstSeq at de0b3e26, compiled CLI, Mac): map JSON 1 728 335 → 1 993 415 bytes (+15.3%); claims 33 471 → 40 522 (declares 7 621 → 8 775, calls 11 900 → 12 354, uses_type 5 443); `repo-map` build 1.3-1.8 s → 1.9-2.4 s; explore median 0.10 s → 0.19 s per call. The extra explore time is reading 44 000 claims instead of 33 000, without a server cache.

**Held-out results** (blind, Codex `gpt-6.1-terra`, same prompt and rules as GF.7, answers shuffled A/B with seed 1221; tree de0b3e26; explore run from inside the checkout):

| Category (questions) | explore yes / partly / no | explore found | graphify yes / partly / no | graphify found |
|---|---|---|---|---|
| Who calls X (2) | 2 / 0 / 0 | 7 / 7 | 0 / 0 / 2 | 0 / 7 |
| Where is X declared (3, all constants) | 3 / 0 / 0 | 3 / 3 | 3 / 0 / 0 | 3 / 3 |
| Type uses (4) | 4 / 0 / 0 | 12 / 12 | 0 / 0 / 4 | 0 / 12 |
| Free text (3) | 0 / 0 / 3 | 0 / 3 | 1 / 0 / 2 | 1 / 3 |
| **All (12)** | **9 / 0 / 3** | **22 / 25** | **4 / 0 / 8** | **4 / 25** |

Characters: explore 9 701 for all 12, graphify 23 039 (including one retry). Median time: explore 0.19 s, graphify 0.81 s. graphify answered "Ambiguous" for `RefNoteCall` (H-T1). As in GF.7 it was asked again with the path it offered, and the retry named only the declaration (0 of 4). I counted that retry myself, not Terra: the score stays `no`.

Free text, honestly: explore's word matches put the gold file in its list for all 3 (H-F1 3rd of 5, H-F2 1st, H-F3 4th). The pre-set rule scores a list of candidates as 0, and Terra did that. I kept the rule rather than change it after seeing the answers. graphify's `query` found H-F2. One caveat on independence: I wrote the held-out `what` strings myself before building the fallback, so I knew them while writing it. The stop-word list was cut back to plain English words before the run (7e84ac95), and the questions' own wording (`kept`, `decided`) is not in it.

**The original 30 again, explore only (NOT held-out: the fixes were designed from these misses).** Same tree c08acb4d, same gold, Terra scoring one answer per question: 23 yes / 4 partly / 3 no, 178 of 189 gold items (GF.7: 24 / 2 / 4, 168 of 189).
- D4 `detectorTier` (const) is now found.
- C5 now finds `updateRepoMap`. It is `partly` only because it also lists `tool/call_edges_parity.dart#main`, a real caller the gold left out (the gold covered lib and test, not tool).
- Type items 10 → 18 of 21. T1 and T3 turn `partly` because they list type uses in the declaring file itself (`graph_note_claims.dart` lines 65 and 232 for `NoteClaimsCache`), which the hand-read gold left out.
- Free text is still 0 of 3 under the candidate-list rule.
- Total characters 37 376 → 52 366: type-use sections make answers longer.

