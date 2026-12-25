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

Limits (on 2026-12-24; see the addition below): it compares names, not types, so a dead function that shares its name with a used one is missed; members of Dart classes and Rust `impl` blocks are not listed one by one. In languages other than Dart, Rust and Python a finding is never called sure.

Checked on this repository on 2026-12-24: the first version gave 331 findings; the sure ones and the longer unsure ones were read by hand. The false ones were generated Rust, Rust tests, functions called from Swift, and native start-up code; each has a rule now, those for Rust and Python a test. A separate search for top-level Dart names written only once gave 71 that the check does not list; the first 20 were read, and all were names of the framework, not declarations of ours.

## Addition, 2026-12-25 (FAST.41, FAST.42, FAST.43)

The audit of that day found by hand what the check missed: scripts nobody calls, a false finding for the browser extension, and a test table counted as dead code.

| Tool | How it decides | What we took | What we left |
|---|---|---|---|
| [knip](https://knip.dev/features/script-parser) | entry files come from manifests, scripts and `run` lines of workflows, read without running them | a script needs a caller; manifests name entry points | a plugin per tool; its rules for command line arguments |
| [skylos](https://github.com/duriantaco/skylos) (Apache-2.0) | references across files; `getattr` with a pattern | Python names are looked up in what a file imports; a string such as `cmd_` stands for all names it starts | running the tests with a tracer to see what is used |

No code was copied.

- **Scripts**: a file in `tool` or `scripts`, with a `#!` line or a Python `__main__` part, is unused when no settings file, workflow, Makefile or running code names it. A script that only unused scripts call is unused too. A guide that names it makes it unsure (someone may run it by hand); a changelog, a plan or a dated document does not.
- **Python and Rust**: a use counts only in reach: in the same file, through the imports, or in the crate and those that depend on it. The repo map has call links for both; a method of an object whose type is not written down has none.
- **Data tables and test fixtures** are a group of their own: lists, maps and classes of constants over three lines, files in a fixtures folder, and Dart code outside `lib` that only tests use.

Checked on this repository: every sure finding in Python and Rust was read. Two were false (names inside a Rust `format!` text) and have a rule and a test now. The scripts were compared with the audit's list.

Limits: a script name put together in Python, or a folder run with `*.sh`, is not seen as a call.
