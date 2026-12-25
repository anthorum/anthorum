# Agent memory pilot: stage 1 results (2026-12-13)

Pre-registration: `PREREGISTRATION.md` (stop rules unchanged). Raw data stays on the owner's Mac in `~/Documents/tylog-memory-pilot-2026-12-13/` (runs.jsonl and runs.csv with 137 rows, validity.jsonl, the original Codex file with the 14 limit-cut rows, every run log). The logs are not in the repo because they hold whole agent transcripts.

## Scope
- 24 valid tasks (base fails, solution passes, all 24).
- Arms B (repo map), C (+ 7 unchecked decisions), D (+ the same decisions with source checks). Arm A and stage 2 were not run.
- Codex `gpt-6.1-terra`: 72 of 72 runs. 14 runs first failed to start because the Codex usage limit ran out; they were rerun after the reset.
- Claude Code `opus` (`claude -p`, `--permission-mode acceptEdits`, tools Bash Edit Write Read Glob Grep): 65 of 72 runs. The owner stopped the work at 22:11 Lisbon. t01-t21 have all three arms, t22 has B and C, t23-t24 have none. Only the 21 complete tasks are scored.

## Scores (`score.py`, per model)

| Model | Arm | Resolved | Rescued vs B | Harmed vs B | Input tokens (median) | Output tokens (median) | Steps (median) |
|---|---|---|---|---|---|---|---|
| gpt-6.1-terra | B | 24/24 | - | - | 914,788 | 3,370 | 35 |
| gpt-6.1-terra | C | 24/24 | 0 | 0 | 832,937 | 3,003 | 38 |
| gpt-6.1-terra | D | 24/24 | 0 | 0 | 837,819 | 2,954 | 40 |
| opus | B | 21/21 | - | - | 544,065 | 2,980 | 10 |
| opus | C | 21/21 | 0 | 0 | 531,336 | 2,827 | 8 |
| opus | D | 21/21 | 0 | 0 | 607,172 | 3,250 | 10 |

Verdict for both models: rule G (continue). No stop rule fired.

## What it shows
- All 137 runs solved their task, in every arm. Decisions did not break any task, but the tasks are too easy to show a success gain: with the solution's tests given, arm B already solves everything (ceiling).
- Cost moves in different directions. On Codex, C and D used about 9% fewer input tokens than B and took 3-5 more steps. On opus, C used about 2% fewer and D about 12% more, and many D runs took 5-10 minutes of wall time. Neither direction is established from one run per cell.
- Source checks (D vs C) made no difference to success on either model.

## Data issues
- opus t09/C hit the 25-minute timeout but passed its checks. Its token counts (2 in, 60 out) are wrong, because Claude writes its totals only in the final event, and a run that times out never writes it. The medians barely move.
- Token counts are compared only within a model. Codex and Claude count cached prompt tokens differently enough that the numbers are not comparable across models.

## Next (if resumed)
1. Make tasks hard enough to discriminate: hide the solution's tests (give only the task text) or pick tasks where B fails, then re-validate.
2. Finish opus t22/D, t23, t24 only if this task set is kept.
3. Record agent time per run and fix token capture on timeout (read the last usage event, not only the final result).
4. Arm A and a second repeat only after (1).
