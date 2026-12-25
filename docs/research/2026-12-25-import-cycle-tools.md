# Import cycle and layer tools compared (FAST.44)

Date: 2026-12-25. Read from the projects' own pages; none was run here.

| Tool | What it does | What we took | What we left |
|---|---|---|---|
| [arch_guard](https://pub.dev/packages/arch_guard) 1.9 (MIT, Dart) | groups of files that import each other, layer rules, a baseline file so CI fails only on new ones | cycles as whole groups, not single paths; layers beside cycles | the baseline file: it must be updated by hand after every improvement; its page says nothing about folder cycles or `part` files |
| [dallow](https://pub.dev/packages/dallow) 0.4 (MIT, Dart) | dead code and file cycles, a baseline, only changed files | fail on what is new, show the rest | its dead-code part (we have `--dead`) |
| [lakos](https://pub.dev/packages/lakos) 2.0.7 (MIT, Dart) | dependency graph and metrics; CI option that allows no cycle at all | library sizes in the same report | all or nothing: we start with 11 cycles; its page says `part` is not supported, and our biggest libraries are made of parts |
| [import-linter](https://import-linter.readthedocs.io/en/stable/contract_types/) (Python) | ordered layers, a lower one may not import a higher one | one ordered list of layers | a list of allowed exceptions |

No code was copied.

Gaps this closes: until now nothing stopped a new cycle. `tool/cycles.py` counts `part` files with their library, knows folder cycles and layers, needs only Python, and takes under a second. It compares with the commit before the pull request instead of a stored list, so the ceiling follows every improvement by itself and two pull requests cannot conflict over it.

First numbers (main at e1eb3cf): 11 file cycles with 98 imports inside them, 4 folder cycles, 13 upward imports of about 1,400 in `lib/`, biggest library 20,629 lines (`lib/app_mobile.dart`). The audit of the same day looked at `lib/` only; the largest cycle is in `packages/anthorum_core`: 23 files around `scanner.dart` and `vault.dart`.

Limits: the layers are our reading of today's code, in `LAYERS` of `tool/cycles.py`; changing that list changes the count, so a reviewer should look at such a change. Files directly in `lib/` are covered by layers, not by folder cycles. A cycle of three folders without a pair that import each other shows only when it crosses a layer or is a file cycle. Tests and generated files are not read.
