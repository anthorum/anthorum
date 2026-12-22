# Tools that make our own development faster: what others do (2026-12-22)

Owner, 22 Dec 2026: plan "all things that we have what must help us to develop better faster stronger", with extra research to close gaps, alternatives compared, GitHub searched for competitors and their best practices taken in, as a rule.

Plan that follows: [`docs/plans/2026-12-22-faster-development-plan.md`](../plans/2026-12-22-faster-development-plan.md). Code maps and agent memory were compared the day before ([20 tools](2026-12-21-graph-memory-tools-comparison.md)), and one agent board ([OpenBoard](2026-12-21-openboard-comparison.md)); this file does not repeat them.

## How far to trust it

Stars and licences come from the GitHub search API on 22 Dec 2026. How a tool works comes from its README or documentation page, not from its code. Two sources are vendors writing about their own field (Gas City on task trackers, ClawMem on hooks). Our own numbers were measured on 22 Dec and are marked "measured".

## Where our time goes (measured)

| What | Value |
|---|---|
| One successful CI run on a pull request, since 19 Dec (29 runs) | median 39 min, longest 48 min |
| A pull request from opening to merge (last 57 merged) | median 48 min |
| Commits checked twice, once as a push and once as a pull request (since 15 Dec) | 87 of 146 |
| Pull requests that changed only documents, designs or the site (last 40) | 7, each with the full CI run |
| Two runs step by step: app tests | 19 and 29 min |
| Same runs: core and CLI tests | 8 and 13 min |
| Same runs: everything else together | about 3 min |
| `tool/explore.sh` in a fresh cloud session | fails: the machine has no Dart |
| The same after installing Dart by hand | works: 8 s download, 8 s packages, 20 s for the first answer, 0.5 s for the next |
| Flutter 3.50.0 in a cloud session | installs in about 2.5 min with packages (2.6 GB); two board test files run in 1 min; 18 passed, 1 failed only because `typst` is not installed there |
| Accepted decisions in the app's memory | 0 (18 wait for the owner) |
| Agents that asked memory on their own (pilot stage 3) | 2 of 8 runs; `explore` in none |
| `docs/plans/activity-plan.md` | 906 KB, too long for an agent to read whole |

All CI steps run one after another in one job. The repository is public, so GitHub's standard runners are free, with 20 jobs at once on the Free plan.

## Agent task boards and plans

| Tool | Stars | Licence | What it does | Take | Leave |
|---|---|---|---|---|---|
| [Beads](https://github.com/gastownhall/beads) | 30k | MIT | issue graph for agents: `ready` lists tasks with nothing in front of them, `--claim` takes one atomically. Thoughtworks Radar: Trial, Nov 2026 | a "what is next" command that knows dependencies; claims with a time limit | its database (Dolt): Thoughtworks notes it has grown heavy and versions can't share a store. Ours stays plain files |
| [Backlog.md](https://github.com/MrLesk/Backlog.md) | 8k | MIT | one Markdown file per task with acceptance criteria and a "definition of done" | closest to our board. One task = one session = one pull request; "done when" on each task; the plan is written into the task before the code | a second task store next to ours |
| [Task Master](https://github.com/eyaltoledano/claude-task-master) | 29k | own terms, check first | splits a requirements document into tasks | nothing new for us | - |
| [Vibe Kanban](https://github.com/BloopAI/vibe-kanban) | 29k | Apache-2.0 | board that starts an agent per card in its own branch | review comments go back to the agent from the card (later) | its README says it is shutting down: a reason to own our board |
| [ccpm](https://github.com/automazeio/ccpm) | 9k | MIT | GitHub issues plus one worktree per agent | we already work with one branch per thread | - |

## Ways of working

| Project | Stars | Licence | Take | Leave |
|---|---|---|---|---|
| [Superpowers](https://github.com/obra/superpowers) | 342k | MIT | tasks name exact files and the check that proves them; failing test first; review against the plan | automatic subagents: costly |
| [Compound Engineering](https://github.com/EveryInc/compound-engineering-plugin) | 27k | MIT | after hard work, write down the lesson, and make the next plan read it | the separate lessons folder: we have a memory with sources and dates. A [review](https://zby.github.io/commonplace/agent-memory-systems/reviews/compound-engineering-plugin/) names its weak point: nothing brings a lesson up unless a step searches for it |
| [Spec Kit](https://github.com/github/spec-kit) | 157k | MIT | a short file of fixed rules | long generated documents. Teams reported instruction bloat ([Thoughtworks](https://www.thoughtworks.com/en-au/radar/languages-and-frameworks/github-spec-kit)) |
| [OpenSpec](https://github.com/Fission-AI/OpenSpec) | 78k | MIT | finished changes move to an archive, current truth stays small | a second plan format |
| [open-code-review](https://github.com/alibaba/open-code-review) | 60k | Apache-2.0 | fixed code picks files and rules, the model only judges; works with any OpenAI-compatible address, so probably with our local model (not tried) | wait until the lab PC is healthy |

**Instruction files.** A study of `AGENTS.md` files ([arXiv 2602.11988](https://arxiv.org/abs/2602.11988)) found that they do not generally raise the success rate and add over 20% cost on average. Agents do follow instructions in them; overviews of the repository don't help. So: keep rules and commands, drop descriptions.

## Getting memory in front of the agent

- [claude-mem](https://github.com/thedotmack/claude-mem) (124k, Apache-2.0) loads a short index at the start of a session (its example: 50 lines, about 800 tokens) and fetches details only on request.
- [ClawMem](https://yoloshii.github.io/ClawMem/docs/concepts/hooks-vs-mcp.html) adds matching notes to each prompt, 400 to 1,200 tokens, and adds nothing when nothing matches. It puts the split at 90% automatic, 10% asked for (its own figure).
- Our pilot agrees: a memory the agent must think of asking is not used.
- Limit for us: a hook in `.claude/settings.json` works for Claude Code on the Mac, but [cloud threads of a project don't load the repository's hooks or `.mcp.json`](https://code.claude.com/docs/en/cloud-environments.md). There the way in is a command named in `AGENTS.md`.

## Shorter checks

- **Several machines at once:** `flutter test --total-shards N --shard-index i` is built in; coverage files are joined afterwards ([guide](https://itnext.io/optimising-flutter-test-execution-time-a-guide-afbecb14d1b9), no measured times).
- **One file for all tests** (Very Good CLI): saves start-up time per file, but the tests then share one process. Not now: a risk for our 918 test files.
- **Only the affected tests:** [flutter_testmap](https://pub.dev/packages/flutter_testmap) (MIT) follows calls from the changed code to the tests and runs everything when unsure. It is new (67 downloads). Our own map already holds calls from tests to code, so we can do the same without a new dependency.
- **Prepared cloud machines:** a setup script that ends within about five minutes is [saved and reused](https://code.claude.com/docs/en/cloud-environments.md) for about two days. Flutter, Typst and packages fit.

## How others let an agent filter and change tasks (FAST.26, FAST.27)

| Project | Take | Leave |
|---|---|---|
| [GitHub MCP server](https://github.com/github/github-mcp-server) (MIT), project items | one filter argument, the wanted fields by name, an unknown name is an error, an empty value clears a field | its filter text syntax: ours is the condition a board file already saves |
| [Beads](https://github.com/gastownhall/beads) (MIT) | one short command changes one task | its own claim state: our column `doing` says it |

Ideas only, no code copied. What neither has: the same filter, saved views and status rules as the screen the person uses.

## What nobody else in this list has

From their README pages, none of these projects links plan, code map and decisions in plain files that a person can open on a phone. That is what we already have in parts. The gap is not another tool. The parts don't reach the agent by themselves, and they don't point at each other.
