# Agent memory pilot: stage 3 results, round 1, first repeat (2026-12-21)

Design: `STAGE3-design.md`. Tasks: `tasks/s3-01..04` (`build_stage3.py`), all 4 valid (the base fails the hidden checks, the solution passes: `results/validity-stage3.jsonl`). Runner: `run_stage3.py`. Rows: `results/runs-stage3.jsonl`.

**Stopped after the first repeat (12 of 24 runs) on purpose.** The runs show that the memory condition was not really tested: see "Why R did not get a fair test". Running the second repeat as is would spend about 30% of a Codex 5-hour window to confirm 0 of 12.

## Agent
Codex `gpt-6.1-terra` (`codex exec`, workspace-write sandbox), the same agent as stages 1-2, one run per task and condition. One earlier Haiku run (s3-01, N: not solved, 614 s, 3.9 M input tokens) is in the rows file with `model: haiku`. It is not counted: a different agent.

## Results (repeat 1)

| Task | N | R | R+E |
|---|---|---|---|
| s3-01 duplicate ids | no | no | no |
| s3-02 NFC paths | no | no (recall called once, nothing found) | no (recall called once, nothing found) |
| s3-03 remember guards | no | no | no |
| s3-04 graph@1 not synced | no | no | no |
| **Resolved** | **0 / 4** | **0 / 4** | **0 / 4** |

| Condition | recall calls | explore calls | median agent time | median input tokens |
|---|---|---|---|---|
| N | - | - | 68 s | 349 k |
| R | 1 in 4 runs | - | 69 s | 449 k |
| R+E | 1 in 4 runs | 0 | 79 s | 464 k |

Cost: 12 runs, about 5.1 M input tokens. That is about 13 points of the Codex 5-hour window: it went from 47% to 60%, a reading that includes a one-off sandbox check.

## Why R did not get a fair test
1. **Agents rarely ask memory.** The prompt names `pilot-recall` and `pilot-explore` in one line ("use them if they help"). Codex called recall in 2 of 8 R/R+E runs and explore in none. Instead it ran `graphify query`, because the base trees' AGENTS.md still tells agents to use graphify, and grep. All runs stopped after 45-95 s, most without running the hidden-check-like tests.
2. **Recall finds nothing for a natural question.** In s3-02 the agent asked `pilot-recall 'macOS local remote file names sync'` and got "No accepted decisions match". The deciding fact ("Sync compares local and remote paths by their NFC form ...") was in the store. `anthorum recall` keeps a decision only when every query word matches. `recall sync` alone lists it. This is a recall bug, not a stage 3 result: one missing word hides the answer.
3. **The tasks need more than the fact.** All 4 hidden checks also call new functions with given signatures (stage 2's form), so a run that knew the fact could still fail on the rest. No run got that far.

## Harness problems found and fixed before these rows
- The agents could not run any Dart or Flutter command: the tools write config, telemetry and the Flutter cache outside the sandboxed folder. Fixed: HOME inside the run folder, the SDK's own `dart` first on PATH, the Flutter cache writable. Those 12 invalid rows are in `runs-stage3-no-tests.jsonl`.
- The base trees had no resolved packages. Fixed: `pub get --offline` before the agent starts. Those 2 invalid rows are in `runs-stage3-no-deps.jsonl`.

## What it suggests
- A memory that the agent must think to ask is not used. Stage 3 as designed measures that first, and the answer is no.
- Before spending the second repeat:
  - Recall ranks by word overlap instead of requiring every word.
  - R puts the 3 best-matching decisions for the task text into the prompt, as stage 2's arm C did.
  - The base trees' AGENTS.md graphify lines are either left as history or the task text says graphify is not installed.
- These changes alter the conditions, so the design's pre-set reading would be re-stated before the rerun.

Not comparable with stages 1-2: the task set and prompt differ (hidden checks by case name, decisions dated after the base commit), only the agent is the same.

## Round 2 calibration (2026-12-21, evening)

Changes are listed in `STAGE3-design.md` → Round 2 changes. Calibration ran once per task, Codex Terra, conditions F (the deciding fact plus 2 others in the prompt) and N (no memory).

| Task | F, original checks | N, original checks | F, narrowed checks | N, narrowed checks |
|---|---|---|---|---|
| s3-01 duplicate ids | no | no | no (wrote `-2`/`-3`; failed elsewhere) | no |
| s3-02 NFC paths | no | no | no (stopped: "not complete", no test run) | no |
| s3-03 remember guards | no | no | no (proposal only; duplicate and flood guards missing) | no |
| s3-04 graph@1 not synced | no | no | **yes** | no |

Rows: `results/calib-stage3-round1.jsonl`, `results/calib-stage3.jsonl`.

Only s3-04 discriminates: with the fact it passes, without it it fails. In the other three, the agent had the fact in its prompt and still stopped after 45-70 s with part of the work done. In s3-02 and s3-03 it said in its own words what was still missing. This is a floor of the agent and the budget, not of memory: a check narrowed to the fact still needs a few connected edits, and Terra stops early.

The full round (32 runs) was not started: with 3 of 4 tasks at the floor even with the fact given, it would measure the agent and not memory. Cost of both calibrations: 16 runs, about 7.4 M input tokens, Codex 5-hour window 60% → 80%.

## Round 2 calibration with stronger setups, and the stage 3 result

**Harness against stage 2** (`run.py`, 9/24): the same Codex command, model (`gpt-6.1-terra`), reasoning effort (config default `medium`), sandbox, 25 min limit and the same closing sentence ("Tests will check the result after you stop ..."). Stage 2 prompts also carried a repo map, and its tasks were smaller. Median agent time was 102 s in stage 2 and about 60 s in stage 3, so both stop on their own well inside the limit. No harness difference explains the early stop. Stage 3 also gives what stage 2 lacked: packages resolved and tests runnable.

Calibration 3 (narrowed checks, one F run per task; a setup qualifies with F at least 3/4 and N at most 1/4). Failed run folders were kept until the failing assertion was read:

| Setup | s3-01 | s3-02 | s3-03 | s3-04 | F | Median time | Input tokens |
|---|---|---|---|---|---|---|---|
| Codex Terra, effort high | fail: no Incoming mark | fail: cursor kept under the NFD name | fail: unresolved declaration citation accepted | fail: folder path `graph@1` (no slash) still syncs | 0/4 | 88 s | 2.0 M |
| Claude Sonnet, headless | fail: no Incoming mark | **pass** | fail: source made optional (the fact says it is needed) | fail: folder path `graph@1` still syncs | 1/4 | 716 s | 7.4 M |
| Claude Haiku, headless | fail: copy got `x-3`, not `x-2` | fail: renamed the local file (the fact says never) | not run | not run | 0/2, stopped | | 3.9 M |

N was not run for any setup: none could reach F 3/4. Rows: `results/calib-stage3-{terra-high,sonnet,haiku}.jsonl`. For Claude the runs keep the real HOME (its login) with the Dart and Flutter config folders writable in its sandbox; Codex runs use a HOME inside the run folder.

Two of the failures are on a check detail next to the fact, not on the fact itself:
- s3-04: both agents left out `_system/derived/graph@1/` (with a slash) and not the folder path itself.
- s3-01: no agent found that "shown in Incoming" means the attention state `new`. The fact does not say how Incoming is marked.

With those two assertions dropped, Sonnet would be 2/4 and Terra-high 1/4, still short of 3/4. Per the brief the checks were not narrowed again.

**Stage 3 result:** stage 3 could not measure memory. Even with the deciding decision in the prompt, no tested agent turns it into a passing change on 3 of 4 tasks. Each agent half-applies the fact, or applies it next to the asserted detail, or goes against it (Sonnet made the source optional, Haiku renamed the file). Memory delivery is no longer the bottleneck: the fixed recall finds the deciding fact (top 3 for all 4 task texts). What remains is the agent applying it, and the harness's ability to tell "applied" from "passed this exact assertion".

**What a stage 4 would need:**
1. Checks that test only the decision's observable consequence, and are reviewed against the fact's wording before any run. Each assertion must name the words of the fact it checks; an assertion that needs knowledge from neither the fact nor the task text (the Incoming mark, the folder path) is removed or the fact gets those words.
2. Smaller tasks: one decision, one function or rule, solvable in about 5 minutes by Sonnet with the fact given. Calibrate F and N on 8-10 candidates and keep the ones with F ≥ 2/2 and N ≤ 0/2.
3. A stronger default agent (Sonnet or better, since Terra stops after 1-2 minutes even at high effort), fixed for the whole stage, with 3 runs per cell because single runs swing.
4. A per-run record of whether the agent's diff applies the fact (a scripted grep or a short review), separate from pass/fail, so "did not apply" and "applied but missed a detail" are told apart.
5. A public benchmark next to our tasks (LoCoMo or a coding-memory set) for evidence outside our own questions.

Cost of calibration 3: 10 runs, 13.3 M input tokens; Codex window 80% → 86%, Claude runs on the subscription.
