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
