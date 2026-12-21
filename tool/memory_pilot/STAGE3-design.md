# Agent memory pilot: stage 3 design (2026-12-21, GF.7)

Written before any stage 3 run. Not run yet: see "Budget" for why. Task folders built in GF.7b by `build_stage3.py` (`tasks/s3-01..04`): checks run only the named test cases (`check_names`), and recall runs as of `as_of`, the solution's commit time, because the s3-01 decision (15:09) came after its base commit (15:03). `run.py` does not read either field yet.

## Why a stage 3
Stage 2 (`RESULTS-stage2.md`) showed no gain and no harm: every arm solved the same 9 of 24 tasks, because the task texts did not say what the hidden tests check and the candidate decisions did not carry it either. Stage 3 tests the case memory is for: tasks whose deciding fact exists **only in an accepted decision** - not in the task text, not readable from the base tree, not guessable from names.

## Conditions (same model, command, timeout and checks for all)
- **N**: no memory. Task text, signatures (as in stage 2), project instructions in the tree.
- **R**: N + `anthorum recall` over the decision store as of the base date (GF.4b): the accepted facts, with labels (`same` / `changed` / `missing`), including 5 distractor decisions per task drawn by word overlap as in stage 2.
- **R+E**: R + `anthorum explore` over a repo map of the base tree (GF.4a, with the GF.7 caller-line fix).

The agent gets the tools as shell commands (`anthorum recall`, `anthorum explore`) and one line in the prompt saying they exist; it decides whether to call them. Calls are counted from the agent log.

## Tasks (first round: 4)
Each is a past change whose hidden check depends on a decision the owner made in chat or review and that was recorded as a fact before the change; the base is the commit before it, tests hidden, signatures given.

| Id | Base (parent of) | Task text (as given) | Fact only in the decision | Hidden check |
|---|---|---|---|---|
| s3-01 | e34eb8a8 (GF.3c) | Notes that share an id must not break the index. | A copy that arrives with an existing id gets the suffix `-2` (`-3`, ...) and shows in Incoming; the older note keeps the id (owner, 2026-12-21 15:09) | `duplicate_ids_test.dart` |
| s3-02 | 97ae8534 | Local and remote file names must match on macOS. | Sync paths are compared by NFC; never rename local files (decision after the NFD data loss, 2026-10-03) | the NFD/NFC sync test of that commit |
| s3-03 | 5ec4f0b7 (GF.4b) | MCP `remember` comes back, safely. | `remember` only proposes; it needs a source and resolving citations, refuses duplicates and more than 20 waiting (ADR 0009 revision) | `agent_memory_gf4b_test.dart` proposal cases |
| s3-04 | 8bc39706 (GF.2a) | The repo map writes graph claims into the vault. | `_system/derived/graph@1/` stays local and is left out of sync (spec review decision 1) | the sync-paths and claim-file cases of that commit |

The decision store for each task holds the deciding fact (accepted, dated before the base) plus 5 distractors. Validity rule V as before: the base fails its checks, the solution passes.

## Measures and rules
Resolved (all hidden checks pass), tool calls (recall, explore, grep/read), input and output tokens, agent seconds. 2 runs per task and condition: 4 x 3 x 2 = 24 runs. A task counts as resolved in a condition when both runs pass; 1 of 2 is reported as split.

Pre-set reading, not a decision rule (the round is too small for one): R helps if it resolves a task N does not, on at least 2 of 4 tasks; R+E is worth its cost if it resolves as many as R with fewer input tokens or fewer reads. Any condition resolving fewer tasks than N is reported as harm.

## Budget (checked 2026-12-21 16:16)
Codex `gpt-6.1-terra` on the owner's account: the 5-hour window was at 6% (it reset at 16:01), the weekly window at 18%. Stage 2 runs used about 820 000-910 000 input tokens each (median). Today's blind scoring call, 340 000 tokens, cost about 5% of the 5-hour window, so one stage-style run is about 10-13% of a window and 24 runs about 2.5-3 windows (roughly 12-15 hours of wall time across resets), plus about 2% of the weekly window per run. A round that cannot finish in the window it starts in was not started (stage 1 and 2 both lost runs to the limit). Before running: build the 4 task folders with `build.py`, validate them, then run the round task by task, each task's 6 runs inside one window.
