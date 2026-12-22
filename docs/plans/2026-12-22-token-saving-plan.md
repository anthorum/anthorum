# Fewer tokens, more done (G11) (2026-12-22)

Owner, 22 Dec 2026: use the tokens in this order: the personal Claude through its command line, then Codex, a local model where it can do the job, and always save the cloud sessions. Think about tokens and output together, with Anthorum's own memory and tools. How to hand work over: [`docs/dev/workers.md`](../dev/workers.md). Tasks: tracker section FAST, goal G11.

## Where tokens go

A session sends its whole conversation again with every step ([Anthropic, costs](https://code.claude.com/docs/en/costs)). So the price of a thread is about its length times its number of steps, not the text it writes. Two studies agree: input is what costs ([Stanford and others](https://arxiv.org/abs/2604.22750)), and in one test of 30 tasks review and repair took 59% ([Tokenomics](https://arxiv.org/abs/2601.14470)). More tokens did not mean better results.

That gives four levers:

1. **Do the reading and trying somewhere else.** Only a short answer comes back.
2. **Fewer steps in a long thread.** Every "all green" message wakes the whole conversation.
3. **Less text at the start and in each step.** The project's memory index and long command output.
4. **Never pay twice for the same answer.** That is what our own memory is for.

## Measured on 22 December

The thread that wrote this plan had read 58 million tokens by 21:40, after 4 h 40 min: 96% of all its tokens were the same conversation sent again. It had written 0.4 million. At 236,000 tokens of conversation, one more step costs 236,000 tokens, however small the step is.

First real trial: one question about the code and one change with a check, given to the personal Claude (Sonnet).

| | Tokens (all kinds) | Whose |
|---|---|---|
| The two workers: 25 s and 48 s | 456,000 | personal account |
| The Mac session between them, 7 steps with a long conversation | 874,000 | cloud account |
| This thread: send and read, 2 steps | about 470,000 | cloud account |
| The same two tasks done in this thread, about 16 steps (estimate) | about 3,800,000 | cloud account |

So handing over cost the cloud account about a third of doing it here. With a fresh Mac session that runs several lines in one step it should be about a sixth (estimate, to measure in FAST.15). In a new thread with a short conversation the saving is much smaller, so the first lever is a short thread.

Both answers were usable: the change passed on GitHub. The local model failed its small test (it listed the job names with wrong line numbers instead of what the steps check). It now gets a simpler instruction, and its answers count as drafts.

## What others do

| Project | Licence | Take | Leave |
|---|---|---|---|
| [claude-delegate](https://github.com/TuYv/claude-delegate) | MIT | the worker doesn't see the chat, so the brief has task, context, limits and answer shape; the result is checked, never trusted | up to three rounds of feedback: we allow one |
| [codex-first](https://github.com/steipete/agent-scripts) | check first | changes under 20 lines stay; the exact command that proves the work is in the brief; checking and landing are never handed out | - |
| [rtk](https://github.com/rtk-ai/rtk) | Apache-2.0, parts BUSL | show an agent only the failures of a command | the tool: its list has no Flutter or Dart, and its "90%" is about command output, not about cost |
| [helix-agents](https://dev.to/tsunamayo7/claude-code-token-crisis-why-i-built-a-local-agent-instead-of-switching-to-codex-1p1b) | not checked | a local model for reading and grouping | its "98% saved" has no method behind it |
| [Anthropic's advice](https://code.claude.com/docs/en/costs) | - | a new session per task, smaller model for small work, short instructions, filter output before the model sees it | agent teams: about 7 times the tokens |

None of them connects the hand-over to a plan and a memory of decisions. Ours does: the brief is made from the board and the accepted decisions.

## Steps

| Task | What | Lever | When |
|---|---|---|---|
| FAST.19 | one command that hands a task over, with order, check and limit | 1 | done 22 Dec |
| FAST.20 | CI gets ffmpeg without the Ubuntu mirror (the first task done by a worker) | 2 | done 22 Dec |
| FAST.21 | nobody waits for green: GitHub merges a pull request itself when the checks pass, a thread wakes only for a failure | 2 | 23 Dec |
| FAST.25 | short threads: one task is one thread; above 150,000 tokens of conversation a thread writes down its state and a new one goes on | 2 | 23 Dec |
| FAST.22 | the project's memory index from 36 KB to under 8 KB; old states move to their subject notes | 3 | 23 Dec |
| FAST.23 | long commands print the result and the failures, the rest goes to a file (`tool/quiet.sh`, on by default in `AGENTS.md`) | 3 | 23 Dec |
| FAST.24 | answers are kept: what a worker found out about the code becomes a note with its cited files, `tool/brief.py` shows it, and it is marked old when a file changed | 4 | with the small projects, 4 to 10 Jan |
| FAST.16 | the local model reads each pull request first | 1 | after the lab PC is healthy |
| FAST.15 | measure: used tokens per task and worker (`runs.jsonl`), share of work done outside the cloud, tries per task | all | 10 Jan |

## Choices

- **Remote Control, no queue.** A program on the Mac that picks up tasks from GitHub by itself would save the go-between session. It would also run whatever lands in that queue, with the owner's logins, from a public repository. Not worth it.
- **One command, no new tool.** 250 lines of our own, no dependency.
- **The local model gets no tools.** It reads what it is given. It has 24 GB of memory to share with everything else on the Mac.
- **A worker's work is checked by a program, then by the thread that asked.** The full checks run on every pull request as before.
