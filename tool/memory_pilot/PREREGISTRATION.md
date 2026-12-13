# Agent memory pilot: pre-registration

- Committed: 2026-12-13, before any agent run. Changes after the first run are listed under "Deviations" with a date and reason.
- Design: ADR 0009, Revision 5 (Andre's review, 2026-12-13). This is a pilot, not proof of an effect, and it does not test the thesis research question.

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
Per task and arm: resolved; rescued and harmed against B (solved only with the arm / solved only by B); input and output tokens and steps from the agent log; agent seconds. Repeats are combined per task (resolved when at least half of its runs resolved). Human minutes are zero here: decisions were drawn from history, not written by Andre, so the cost of recording decisions is not measured.

## Stop rules (score.py prints the verdict)
- S1: D resolves fewer tasks than B → checked memory lowers success; stop memory feature work.
- S2: D harms more tasks than it rescues → stop.
- S3: D harms as many or more tasks than C (with C harming at least one) → source checks do not reduce harm; do not extend checks.
- G: otherwise continue: stage 2, then AMS.5 (Incoming card).

## Known limits
- One repository, tasks with given tests (the agent knows the target behaviour), decisions mined from commit messages rather than written by a person, file-level hashes on files that change often (most labels are `changed`), one run per arm in stage 1.

## Deviations
- 2026-12-13: validation found all 24 tasks valid; no task dropped.
- 2026-12-13: Codex on a ChatGPT account has no plain `terra`/`luna`; stage 1 uses `gpt-6.1-terra`, stage 2 `gpt-6-luna` (Andre confirmed). Same command for every arm.
- 2026-12-13: the Codex usage limit ran out at task t20 in stage 1; 14 runs ended in seconds with 0 tokens and were set aside (raw file kept) and rerun after the limit reset. They are agent failures to start, not task results.
- 2026-12-13: Andre asked to continue on Claude instead of waiting. A full stage 1 block (arms B, C, D, all 24 tasks) runs with Claude Code (`claude -p --model opus`). `score.py` scores each model on its own; arms are never compared across models. Claude's input tokens count cached prompt tokens, like Codex's, but token numbers are compared only within a model.
- 2026-12-13: on Andre's Mac, Claude Code child agents ran with `--permission-mode acceptEdits --allowedTools "Bash Edit Write Read Glob Grep"` rather than `--dangerously-skip-permissions`.
- 2026-12-13 22:11: Andre stopped the work. Claude block at 65 of 72 runs; only the 21 tasks with all three arms are scored. Results: `RESULTS-stage1.md`.
