# Agent memory pilot: stage 2 results (2026-12-15)

Pre-registration: `PREREGISTRATION.md`, "Stage 2" and its deviations (stop rules unchanged). Rows: `results/calibration.jsonl` (arm B, 72) and `results/runs-stage2.jsonl` (arms C and D, 144). Run logs stay on the owner's Mac; they hold whole agent transcripts.

## Scope
- All 24 tasks, tests hidden, signatures given, Codex `gpt-6.1-terra`, 3 repeats per task and arm.
- Arm B is the 72 calibration runs (deviation of 2026-12-14). C and D: 144 of 144 runs, finished 2026-12-15 09:23 Lisbon.
- Not run: arm A, `gpt-6-luna`, Claude.

## Scores (`score.py --stage 2`)

| Arm | Runs resolved | Tasks resolved | Rescued vs B | Harmed vs B | Input tokens (median) | Output tokens (median) | Steps (median) |
|---|---|---|---|---|---|---|---|
| B | 27/72 | 9/24 | - | - | 819,084 | 3,345 | 30 |
| C | 26/72 | 9/24 | 0 | 0 | 907,006 | 3,470 | 32 |
| D | 27/72 | 9/24 | 0 | 0 | 824,792 | 3,389 | 32 |

Verdict: rule G (continue). No stop rule fired.

## What it shows
- Every arm solves the same 9 tasks (t03, t04, t08, t15, t16, t18, t21, t22, t23) and fails the same 15. The pilot shows neither benefit nor harm from decisions, checked or not. "Continue" means only that no stop rule fired.
- 143 of the 144 C and D runs match B on their task. The exception is t21/C repeat 3, which failed one hidden check; the task still counts as resolved (2 of 3). One run cannot show whether the decisions caused it.
- No clear cost difference. Input tokens against B, each task's 3 runs averaged, median over tasks: C 1.03 (range 0.76-1.43), D 0.97 (0.74-1.41). Repeat 1 alone gave C 1.12; repeats 2 and 3 gave 1.00 and 1.04.
- The task set cannot discriminate: B solves each task always or never. The likely reason is that the failing task texts do not say what the hidden tests check, and the decisions do not carry it either.

## Data issues
- Four C and D runs (t16/C r1, t17/D r2, t19/C r3, t20/C r3) were cut partway by the Codex usage limit. They were set aside unscored and rerun from a fresh tree.
- B's runs are older than C's and D's.

## Next
The rule's next step is the second model, then arm A. On this task set they would likely split the same way, so tasks whose needed knowledge exists only in the decisions are the better test. The owner decides.
