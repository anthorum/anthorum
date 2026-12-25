# Agent memory pilot: pre-registration

- Committed: 2026-12-13, before any agent run. Changes after the first run are listed under "Deviations" with a date and reason.
- Design: ADR 0009, Revision 5 (the owner's review, 2026-12-13). This is a pilot, not proof of an effect, and it does not test the thesis research question.

## Question
Do accepted decisions with source checks (arm D) help a coding agent on real TyLog tasks more than they harm it, compared with the repo map alone (B) and with the same decisions unchecked (C)?

## Tasks
- 24 past `tylog_core` changes (Nov 10 - Dec 10, 2026; list and reasons in `build.py`), each with tests in the same commit. `tasks/<id>/task.json`.
- The agent gets a tree of the base commit with **no git history** (one commit), the solution's test files already in place, and the task text (commit subject and body, without trailers). So no future commits, the final PR, its work-log entry or a decision recorded after the base can leak in.
- Check: the given tests restored from the solution plus related test files restored from the base (`check_tests`), run with `dart test`. Resolved = all pass.
- Validity (rule V): a task stays only when the base fails its checks and the solution passes them (`--validate`, results in `results/validity.jsonl`). With fewer than 16 valid tasks the pilot reports only and decides nothing.

## Arms
- A: task text only (project instructions are in the tree for every arm).
- B: A + the repo map overview of the base tree (`repo_map.txt`, 6,000 characters).
- C: B + 7 candidate decisions, unchecked: statement, why, source paths.
- D: B + the same 7 decisions with each source labelled `same`, `changed` or `missing` against the base tree, and the rule to re-check changed and not apply missing ones.

Candidate decisions (`decisions.json`) are fixed per task: lib-touching commits recorded before the base, the 5 with the most word overlap with the task plus 2 at random (seed 20261213). They include still-true (`same`), changed and irrelevant decisions. C and D see the same set.

Same agent command, model, timeout (25 min), and checks for every arm. Budget order: stage 1 = arms B, C, D, one run each, model `terra`. Stage 2 (only if stage 1 says continue) = the same with model `luna`, then arm A.

## Measures
Per task and arm: resolved; rescued and harmed against B (solved only with the arm / solved only by B); input and output tokens and steps from the agent log; agent seconds. Repeats are combined per task (resolved when at least half of its runs resolved). Human minutes are zero here: decisions were drawn from history, not written by the owner, so the cost of recording decisions is not measured.

## Stop rules (score.py prints the verdict)
- S1: D resolves fewer tasks than B → checked memory lowers success; stop memory feature work.
- S2: D harms more tasks than it rescues → stop.
- S3: D harms as many or more tasks than C (with C harming at least one) → source checks do not reduce harm; do not extend checks.
- G: otherwise continue: stage 2, then AMS.5 (Incoming card).

## Known limits
- One repository, tasks with given tests (the agent knows the target behaviour), decisions mined from commit messages rather than written by a person, file-level hashes on files that change often (most labels are `changed`), one run per arm in stage 1.

## Deviations
- 2026-12-13: validation found all 24 tasks valid; no task dropped.
- 2026-12-13: Codex on a ChatGPT account has no plain `terra`/`luna`; stage 1 uses `gpt-6.1-terra`, stage 2 `gpt-6-luna` (the owner confirmed). Same command for every arm.
- 2026-12-13: the Codex usage limit ran out at task t20 in stage 1; 14 runs ended in seconds with 0 tokens and were set aside (raw file kept) and rerun after the limit reset. They are agent failures to start, not task results.
- 2026-12-13: The owner asked to continue on Claude instead of waiting. A full stage 1 block (arms B, C, D, all 24 tasks) runs with Claude Code (`claude -p --model opus`). `score.py` scores each model on its own; arms are never compared across models. Claude's input tokens count cached prompt tokens, like Codex's, but token numbers are compared only within a model.
- 2026-12-13: on the owner's Mac, Claude Code child agents ran with `--permission-mode acceptEdits --allowedTools "Bash Edit Write Read Glob Grep"` rather than `--dangerously-skip-permissions`.
- 2026-12-13 22:11: The owner stopped the work. Claude block at 65 of 72 runs; only the 21 tasks with all three arms are scored. Results: `RESULTS-stage1.md`.
- 2026-12-14: stage 2 changes the task form (tests hidden, signatures given) and adds a calibration step and 3 repeats, because stage 1 hit the ceiling. See "Stage 2" below; written before any stage 2 run.
- 2026-12-14 13:57: the calibration (72 valid runs, gpt-6.1-terra; 22 runs cut by the Codex usage limit were set aside and rerun) kept no task: arm B solved 9 tasks in all 3 runs (t03, t04, t08, t15, t16, t18, t21, t22, t23) and failed the other 15 in all 3, each failing task mostly on the same hidden checks every time. Rule V2 would add tasks, but tasks built the same way would likely split the same way. The owner chose to run all 24 tasks with arms C and D, 3 repeats each, and to use the 72 calibration runs as arm B. Since no task was selected on them, reusing them adds no selection bias. Rescues can only show on the 15 tasks B fails and harm only on the 9 it solves. `results/stage2_tasks.json` records this (`arm_b_from`), and `score.py --stage 2` reads it. Stop rules unchanged.
- 2026-12-15: four C and D runs of stage 2 were cut partway by the Codex usage limit (not only at the start, as in stage 1); they were set aside unscored and rerun from a fresh tree. The last 10 runs (repeat 3 of t20-t24) were started task by task after the owner reset the quota, with the same command and settings. Results: `RESULTS-stage2.md`.

## Stage 2: hidden tests (amendment 2026-12-14, before any stage 2 run)

Why: in stage 1 every run solved its task in every arm (`RESULTS-stage1.md`). With the solution's tests in the tree, arm B already reaches the ceiling, so the arms cannot differ in success. Stage 2 makes the same tasks harder by hiding the tests.

### Tasks
- Same 24 tasks, bases, solutions, checks, candidate decisions and repo maps as stage 1. Validity (rule V) carries over: the checks did not change.
- The tree is the plain base: the solution's tests are not copied in. The prompt is `tasks/<id>/hidden.json` (built by `stage2.py`): the commit subject and body as in stage 1, then the signatures, never the bodies, of the public declarations the solution adds or changes that the hidden tests call (new functions, classes, fields, getters and new named parameters; private declarations are left out). 11 of the 24 tasks get 1 to 8 signatures; 13 need none. Without them a hidden test would measure whether the agent guesses a name.
- The check is unchanged: after the agent stops, the check tests are restored and run with `dart test`.

### Calibration (picks the tasks)
- Arm B only, 3 runs per task, with the model of the first stage 2 block (`run.py --stage 2 --calibrate --rep 1-3`). Calibration runs go to `results/calibration.jsonl` and are never scored as arm runs.
- A task is kept when B solved it in 1 or 2 of its 3 runs (`score.py --calibration`). Tasks solved 0 of 3 (too hard or under-specified) and 3 of 3 (still at the ceiling) are dropped.
- Rule V2: with fewer than 16 kept tasks, no arm runs. Add tasks from history with `build.py`'s selection rules, build their hidden texts, validate and calibrate them the same way, and keep adding until 16 or the candidates run out (then report only).
- The kept list (`results/stage2_tasks.json`, `score.py --calibration --write`) is committed before any stage 2 arm run; `run.py --stage 2` refuses to run without it.

### Runs
- Arms B, C and D, 3 repeats each (`--rep 1-3`), fresh runs (not the calibration runs), model `gpt-6.1-terra` first, so only the task form changes from stage 1. Then arm A, 3 repeats. Then `gpt-6-luna` (the original stage 2 model) on the same kept list without a new calibration, and Claude `opus` if wanted; each model is scored on its own.
- Results in `results/runs-stage2.jsonl`; `score.py --stage 2` scores only the kept tasks. A task counts as resolved in an arm when at least 2 of its 3 runs resolved (the existing half rule).
- Stop rules S1, S2, S3 and G unchanged, per model.
- Budget: 72 calibration runs, then at most 3 arms x 3 repeats x kept tasks (216 with all 24), plus arm A.

### Measures added
- Each row records `stage` and `usage_from` (`result`, `messages` or `events`). A Claude run cut by the timeout has no final `result` event; its tokens are summed from the per-message usage of its `assistant` events instead of being lost (stage 1's opus t09/C).

### Known limits added
- Keeping only tasks B solves sometimes selects on B's luck. The stage 2 B runs are fresh, and a task kept at 1 or 2 of 3 has room to move both ways, so this does not favour C or D by design, but the task set is tuned to one model.
- Signatures come from the solution: they give names and types, not behaviour. Every arm gets the same text.
- Some commit bodies are one line (for example t07); such tasks will likely drop at calibration as 0 of 3.
