# Faster development: put our own tools to work (G11) (2026-12-22)

Owner, 22 Dec 2026: plan as the next steps everything we have that helps us develop "better faster stronger"; it is the main focus. Research and sources: [`docs/research/2026-12-22-faster-development-tools.md`](../research/2026-12-22-faster-development-tools.md). Tasks: activity plan section FAST, roadmap goal G11.

## The idea

We already built the parts: a plan (roadmap board), a map of the code (repo map and `explore`), a memory of decisions (`recall`, `remember`) and automatic tests. The research found no tool worth switching to. What slows us down is that the parts wait to be asked, some don't work where the agents work, and every change waits about 40 minutes for its checks.

So G11 builds little that is new. It makes one path out of the parts:

1. **Start:** the agent gets the next task from the plan, with its files and what "done" means.
2. **Look:** the map shows what the change touches, and which tests cover it.
3. **Remember:** decisions about those files come along without asking.
4. **Check:** the affected tests run in the session, the full set runs in under 15 minutes.
5. **Learn:** what went wrong becomes a proposed decision for the owner.

## Goal and exit test

| Measure | 22 Dec | Target 10 Jan |
|---|---|---|
| CI run for a code change, median | 39 min | under 15 min |
| CI run for documents only | 39 min | under 2 min |
| Full runs per commit on a pull request | 2 | 1 |
| Map, core tests and app tests work in a new cloud session | no | yes, without installing by hand |
| Accepted decisions that agents can read | 0 | the 18 waiting ones reviewed, readable on the Mac and in the cloud |
| Agent finds the next task without reading the 906 KB plan | no | yes, one command |

The targets are estimates from the measured step times; step 1 shows if they hold.

## Steps

**Step 1, done 22 Dec: shorter wait.** It changes only our tools, not the app, so it can go in before the next release and shortens that release too.
- FAST.1 one run per change; FAST.2 checks side by side; FAST.3 documents skip the app tests; FAST.4 unsteady tests; FAST.5 cloud sessions start with Flutter, Typst and the map.

**Step 2, done 22 Dec: plan and map point at each other.**
- FAST.6 `next` and `show`; FAST.7 "done when" and files on a task; FAST.8 cards open their code, and code shows its cards; FAST.9 the map follows main; FAST.10 tests for a change.

**Step 3, done 22 Dec: memory that arrives by itself.**
- RC.74 the owner reviews the 18 decisions; FAST.11 a private copy for the cloud; FAST.12 a short brief at the start; FAST.13 lessons; FAST.14 shorter instructions.

**Step 4, 4-10 Jan: the real test.**
- RC.77 small new projects use plan, map and memory from day one; FAST.15 the numbers above are measured again, and what didn't help is removed.

Later, not in G11: agents claim a card (OB.1), local model reviews each pull request (FAST.16, after the lab PC is healthy), memory pilot stage 4 (GF.8).

## Measured again, 24 December (FAST.15, brought forward by the owner)

| Measure | 22 Dec | 24 Dec |
|---|---|---|
| CI run for a code change, median | 39 min | 7.4 min (79 runs, longest 12) |
| Mac sessions over 150,000 tokens | - | 14 of 22 |
| Cloud threads over 150,000 tokens (last part of 8 read) | - | 7 of 8 |
| Work given to workers | 0 | 32 runs, 26 done; 64 M tokens outside the cloud |

What 22 Mac sessions used since 22 December (`tool/agent_use.py`): search 2,025 times, repo map 4, `recall` 3, brief 4, roadmap 3, tests for a change 1, `remember` 0, quiet runs 42, workers 38.

So what sessions must think of is not used, and what they run anyway is. Therefore:

- **It comes by itself.** `tool/nearby.py` shows the owner's decisions about the files being changed, and the map's answer when a session searches for a declaration, each once. On the Mac as a hook, everywhere through `tool/quiet.sh`.
- **FAST.24** A question that was answered before comes from the vault: the first answer cost 201,418 tokens, the second 0.
- **FAST.29** Claude and Codex workers read the vault, tried on the Mac with both.
- **FAST.25** A reminder at 150,000 tokens and every 50,000 after it.

Taken out of `AGENTS.md`, the code stays (`tool/explore.sh` prints how): listing the tests for a change, used once, and proposing a decision after a second try, used 0 times. The local model had 1 of 32 runs; it stays, as the owner asked for it.

Solved on 24 December: sessions started from the phone or the cloud on the Mac did not get the start brief. The Claude app reads the hooks from the main checkout, not from the session's work tree, and that checkout stood on a branch from 17 December. On main, the brief arrived in the next session. `tool/main_folder.py` keeps it there: each session start fast-forwards it when it is on main without changes, and `tool/brief.py` says so when it is on another branch.

In four cloud threads, 23% of the tokens of the last steps went into waking up for checks that needed nothing.

## Choices made (the owner can change any)

| Choice | Why |
|---|---|
| Keep our own board, map and memory | the strongest board rival is shutting down, Beads moved to a database; ours are plain files that sync to the phone |
| Take ideas, not code | no new dependency; licences are listed in the research file if that changes |
| CI first | every other step waits for CI too |
| Tests are split, not joined into one file | 918 test files would share one process |
| The full test set still runs on every code change | affected-only is for the session, never for the merge |
| No automatic subagents | they cost tokens (project rule) |

## Risks

- A split test run can hide a test that no machine picked up. `tool/ci_shard.py` finds the files itself and a test checks that every file is in exactly one part.
- Decisions are private, and accepting one is not a yes to publishing it. The copy for cloud sessions therefore stays in the project's private folder, never in this repository, and records tagged `private` don't leave the vault.
- The brief grows until nobody reads it. Limit: 2,000 characters.
- Repository hooks don't run in cloud threads of a project, so there the brief is a command that `AGENTS.md` names.

## Rule

Before planning or building something new: search GitHub for tools that already do it, compare them with what we have, take the best practice, check the licence before copying code, and write down what we took and what we left. It is in `AGENTS.md`, so it holds for every agent.
