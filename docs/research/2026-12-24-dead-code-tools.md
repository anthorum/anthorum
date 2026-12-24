# Dead-code tools compared (RC.89)

Date: 2026-12-24. Read from the projects' own pages.

| Tool | How it decides | What we took | What we left |
|---|---|---|---|
| [Go `deadcode`](https://go.dev/blog/deadcode) (BSD) | walks from the entry points over calls and types | the walk from entry points, so two unused functions that call each other are found; tests as a second set of roots | the whole-program type analysis: only possible with a compiler per language |
| [kareki](https://pub.dev/packages/kareki) (MIT) | Dart analyzer over a workspace | "only tests use it" as an answer of its own; generated code counts as a user | needs the analyzer and resolved packages, Dart only; unused assets, texts and parameters |
| [skylos](https://github.com/duriantaco/skylos) (Apache-2.0) | Python and TypeScript, a score from 0 to 100 | doubt is shown: decorators, names in strings | the score: we say the reason in words instead |
| [codegraph](https://github.com/optave/ops-codegraph-tool) (Apache-2.0) | roles of symbols in a code graph | dead code belongs in the code map, not in a tool beside it | its database |

No code was copied.

Gaps this closes: one check for Dart, Rust and Python that needs only the files (no compiler, also on a phone, also for somebody else's repository), and a report inside the map that people and agents already read.

Limits: it compares names, not types, so a dead function that shares its name with a used one is missed; members of Dart classes and Rust `impl` blocks are not listed one by one. In languages other than Dart, Rust and Python a finding is never called sure.

Checked on this repository on 2026-12-24: the first version gave 331 findings; the sure ones and the longer unsure ones were read by hand. The false ones were generated Rust, Rust tests, functions called from Swift, and native start-up code; each has a rule now, those for Rust and Python a test. A separate search for top-level Dart names written only once gave 71 that the check does not list; the first 20 were read, and all were names of the framework, not declarations of ours.
