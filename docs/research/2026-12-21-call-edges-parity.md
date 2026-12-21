# Call edges accuracy check (GF.2b, RM-OA.1), 2026-12-21

How well the repo map's Dart call edges (`calls` claims, extraction rules 4) match the Dart analyzer. Same method as the declarations and imports check of RM.5 ([2026-12-12-repo-map-parity.md](2026-12-12-repo-map-parity.md)).

## What is compared

- **Ours:** `buildRepoMap` + `repoMapClaims` on a snapshot of TypstSeq (branch of GF.2a, commit 197241ec), `calls` claims whose source file is under `lib/` or `packages/anthorum_core/lib/`. An edge is `file | from | target file | target`.
- **Analyzer:** `tool/repo_map_parity/dart_gold/bin/calls.dart`, resolved ASTs of the same folders. It records every call from a top-level declaration to a top-level declaration of the repository: top-level functions, constructors (target = the class) and static methods (target = the class). Instance methods, extension methods, local functions, getters and tear-offs are not call edges. `from` is the enclosing top-level declaration (a method's class); calls inside a top-level variable's initializer are counted apart. 5 234 distinct edges (5 245 with the 11 from top-level variables).

Neither side is ground truth for everything: the analyzer is exact on what it resolves, and we compare against it only for what the map is meant to hold.

## Results

| | Edges | Precision | Recall |
|---|---|---|---|
| `extracted` (same file or same library) | 2 391 | 100.0% | 45.7% |
| `extracted` + `inferred` (one imported file declares the name) | 5 028 | 99.9% | 96.0% |
| `ambiguous` (several imported files) | 1 | target among `maybe`: 1 of 1 | |

Before the improvement round (same gold): `extracted` 100% / 43.8%, `extracted+inferred` 99.5% / 91.9%, 2 ambiguous.

Recall by how the call is written (`extracted+inferred`): plain `name(` 97.1% (5 037 edges), `Type.member(` 98.4% (127), static method called without its class inside that class 22.7% (44), call through an import prefix `p.name(` 0% (26).

**Misses** (`extracted+inferred`, 210 edges):

| Kind | Edges | Why |
|---|---|---|
| the calling declaration is not in the map | 65 | declaration extractor limits (RM.5: record and nested generic return types) |
| other (mostly a name reached through a second re-export) | 46 | one level of re-export only, by design |
| the called declaration is not in the map | 38 | same |
| static method called without its class, inside the class | 34 | not a top-level name |
| call through an import prefix (`updater.check()`) | 26 | read as a member call |
| inside a top-level variable's initializer | 11 | top-level variables have no declaration (RM.5) |

Known limit: `show`/`hide` lists are not read, so a name hidden from one of two imports still reads as `ambiguous`.

**False edges** (4): a local function or getter with the same name as a top-level function of an imported file (3), and one `convertVaultNote` that the analyzer resolved to another declaration of that name.

## The improvement round

One round, on the biggest causes:

1. A `...` spread before a call (`...bibtexKeys(bib)`) was read as a member call.
2. A top-level declaration whose return type starts with `(` (a record) or sits on the line before (`Future<({...})>` then `name(` at column 0) was not a declaration, so its calls went to the declaration above it or were lost. Both forms are now declarations; Dart declarations recall vs the analyzer went from 97.0% to 98.3%, precision stays 99.9%.
3. A name starting with `_` is private to its library and is no longer resolved through an import (about 20 of the 23 false edges before the round).
4. After review: a file that a library both imports and exports is in scope (the map lists it under both and cannot tell them apart; recall 94.7% → 96.0%, precision unchanged), and a recursive call on the declaration's own line (`int f(n) => ... f(n - 1)`) counts.

No further tuning: `extracted` is already at 100% precision, so nothing was downgraded to `inferred`.

## Cost (TypstSeq, 1 507 Dart files, 12.4 MB of Dart)

| | Rules 3 (GF.2a) | Rules 4 |
|---|---|---|
| Map build (median of 3) | 764 ms | 1 067 ms |
| Saved map | 1 255 020 bytes | 1 707 305 bytes (+36%) |
| Claims | 21 262 | 33 014 (11 660 `calls`) |
| Claim write into an empty vault | 372 ms | 649 ms |
| Claim write, nothing changed | 395 ms | 885 ms |

The call scanner reads each `(` backwards instead of running one regular expression over every line; the first version took the build to 1.9 s.

## Re-running

```bash
git archive HEAD | tar -x -C /tmp/repo && (cd /tmp/repo && flutter pub get)
(cd tool/repo_map_parity/dart_gold && dart pub get && dart run bin/calls.dart /tmp/repo lib packages/anthorum_core/lib > /tmp/gold_calls.json)
(cd packages/anthorum_core && dart run tool/call_edges_parity.dart /tmp/repo /tmp/gold_calls.json lib packages/anthorum_core/lib)
```

The analyzer run needs about 2.3 GB of memory and a minute on this repository.
