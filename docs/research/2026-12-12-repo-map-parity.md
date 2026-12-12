# Repo map accuracy check (RM.5), 2026-12-12

How well the Repo map extractor (`packages/tylog_core/lib/src/repo_map.dart`) finds declarations and in-repo imports, measured against two references, then fixed where it missed most. Extraction rules revision 2 (`repoMapRules`).

## References

- **graphify 0.9.129** `graphify extract <dir> --code-only --no-cluster` (tree-sitter, no LLM). It reads no Dart, so it says nothing about Dart files.
- **Dart analyzer** `parseString` (`tool/repo_map_parity/dart_gold`): exact top-level declarations and `import`/`export`/`part` URIs for Dart.

Neither is ground truth (memo decision 9): graphify resolved `import flask` in pallets/flask to `tests/test_apps/cliapp/inner1/inner2/flask.py`, and it does not count Rust `mod x;` or `use other_crate::...` as imports. Agreement is a signal, not a score.

## Repositories (pinned)

| Repo | Commit | Why |
|---|---|---|
| berlogabob/flutter-FlowGroove-app | 2cfd2a0 | Andre's app, the real test repo (Dart, JS, Python) |
| berlogabob/TypstSeq | this branch | TyLog itself (Dart, Rust, Python, C) |
| pallets/flask | 49943b5 | Python |
| godot-rust/gdext | a800399 | Rust workspace |
| ggml-org/llama.cpp | 767a4df | mixed C, C++, TypeScript, Python |

## Results after the fixes

Recall = share of the reference's items we also find. Precision = share of ours the reference also has.

**Dart vs analyzer**

| Repo | Imports recall / precision | Declarations recall / precision |
|---|---|---|
| FlowGroove | 100% / 100% (3,623) | 97.5% / 100% (2,365) |
| TyLog | 100% / 100% (3,896) | 97.1% / 100% (4,292) |

Top-level variables (322 in FlowGroove, 796 in TyLog) are not extracted, on purpose. Remaining misses are functions with record or nested generic return types.

**Other languages vs graphify** (before → after)

| Repo, language | Imports recall | Declarations recall / precision |
|---|---|---|
| llama.cpp TypeScript | 46% → 100% | 60% → 89% / 100% |
| llama.cpp C++ | 95% | 58% → 85% / 84% |
| llama.cpp C | 100% | 55% → 70% / 63% |
| gdext Rust | 39% → 78% | 78% → 86% / 94% |
| flask Python | 70% (graphify's own misresolution) | 99% / 100% |
| FlowGroove JavaScript | 100% | 55% / 86% |

C precision stays low because we also list header prototypes (`int f(int);`), which graphify does not count. C/C++ class members are left out by design (top-level only). Most remaining JS misses are top-level `const x = require(...)`, which graphify counts as declarations.

Speed: FlowGroove 2,454 files in 1.7 s; llama.cpp in 3.8 s (graphify: 61 s).

## What was fixed (rules 2)

1. Rust: grouped `use a::{b, c::{d}}`, `use other_crate::...` across a workspace (crate names from `Cargo.toml`), `use child::*` after `mod child;`, `super::`/`self::`; `const`, `static`, `type`, `macro_rules!` declarations.
2. TS/JS: tsconfig `paths` (with comments and trailing commas) and package.json `imports` aliases (`#lib/*`, `$lib`); exported constants; CommonJS `exports.name =`.
3. C/C++: signatures split over up to 40 lines, `__attribute__((...))`, qualified names (`Class::method`, constructors), prototypes in headers.
4. Dart: one-line arrow functions, `extension type`, unnamed `extension on`, no more `Function` as a name.
5. Build output (minified JS, `main.dart.js`, `*.g.dart`) is listed as `generated`, not code. FlowGroove's `docs/` (a Flutter web build) no longer reads as a JavaScript area.
6. Public names before `_private` ones in summaries and the map page; areas with code before folders of screenshots and audits.
7. Maps carry `rules`; "Update" rebuilds a map made with older rules even when the commit did not change.

## Re-running

```bash
graphify extract <repo> --code-only --no-cluster --out /tmp/gf
dart compile exe packages/tylog_core/bin/tylog.dart -o /tmp/tylog
/tmp/tylog repo-map <repo> --repo owner/name --out /tmp/map.json
python3 -I tool/repo_map_parity/graphify_parity.py /tmp/map.json /tmp/gf/graphify-out/graph.json 10
(cd tool/repo_map_parity/dart_gold && dart pub get && dart run bin/gold.dart <repo> > /tmp/gold.json)
python3 -I tool/repo_map_parity/dart_parity.py /tmp/map.json /tmp/gold.json <repo> 10
```
