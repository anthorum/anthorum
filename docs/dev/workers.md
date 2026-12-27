# Workers: who does which work

Owner, 22 Dec 2026: save the tokens of the cloud threads. A cloud thread plans, hands out, joins and answers. The work itself goes, in this order, to:

1. the owner's personal Claude on the Mac,
2. Codex on the Mac, when Claude is at its limit,
3. the local model (Gemma 4 12B in Ollama), for text that fits in one request.

One command does all of it, on the Mac: `python3 tool/worker.py`.

## From a cloud thread

Cloud threads can't reach the Mac's programs. Start a Remote Control session on the repository folder (or give the running one a next step) and send only this:

> In a clean work tree of origin/main, run these lines in one step. Don't do the tasks yourself, don't open a pull request, and send back only what they print:
> `python3 tool/worker.py ID --branch <the Mac session's own branch> --title "..." --check "<command that proves it>"; python3 tool/worker.py "a question"`

Several lines in one step matter: every step of the session in between sends its whole conversation again. For the same reason stop that session when it is done and start a new one next time. It may push only to its own branch, so name that one.

Parts that touch different files can run side by side: give each line its own `--branch` with `--no-push` and end it with `&`, then `wait`. Each result is a local commit; the Mac session merges them into its own branch and pushes once. Look at the free memory first.

Then fetch that branch, read the diff, merge it into yours and open the pull request. The code comes back through git, not through the chat.

| You want | Line |
|---|---|
| an answer about the code | `tool/worker.py "Which code writes ai.local.json?"` |
| a change | `tool/worker.py ID --branch claude/... --title "..." --check "..." --files a b` |
| a summary, a grouping, a draft text | `tool/worker.py "..." --to local --files log.txt` |
| the same answer again | the same line: it comes from the vault for 0 tokens; `--fresh` asks again |
| a second opinion | `--to codex`, `--model opus` with `--to claude` |

The worker gets a brief, never the chat: the task, the plan's entry and matching decisions (`tool/brief.py`), your files, the rules and the answer's shape. So write the task as if to a stranger: what must be true at the end, which files, what to leave alone.

**Answers are kept.** An answer that names files of the repository becomes a note of kind `code-answer` in the vault, with a hash of each file. The same question (same words, any order) then comes from the vault for 0 tokens, until one of those files changes. `tool/brief.py` shows answers to similar questions and marks old ones. A cloud thread keeps its own findings in the project's private folder: `python3 tool/answers.py --save "question" < answer.txt`, and reads them with `python3 tool/answers.py "question"`. The two places are not joined. An answer from the vault itself (tasks, notes) is not kept: it changes without a file changing. An answer can still miss something new in a file it didn't cite: use `--fresh` when much depends on it.

**Workers read the vault themselves.** A worker with a question gets Anthorum's reading tools (`recall`, `explore`, `search`, `get_note`, `list_tasks`, `backlinks`, `repo_map`), so don't copy notes into the brief. A worker that changes files gets only `recall`: its work ends in a public repository. Nothing needs to be set up: the script passes the vault's server to Claude and Codex for that one run.

## Which work goes where

| Kind | Who |
|---|---|
| plan, choose, join, talk to the owner, release, merge | the cloud thread |
| a change of under about 20 lines whose place you already know | the cloud thread: handing it over costs more |
| read many files, find a cause, write code with a check, tests, renames, docs | Claude or Codex |
| group, shorten, sort, translate or draft from text you hand over (up to 24,000 characters) | local |
| code edits, or a question where a wrong answer goes unnoticed | never local (it got a small question about a workflow file wrong on 22 Dec) |
| anything with private notes | the owner's own accounts and the local model only, never in a commit or a pull request |

Put small questions together. A worker's own start costs it 15,000 to 22,000 tokens, also for one word.

**The thread itself is the biggest cost.** At 200,000 tokens of conversation each step costs 200,000 tokens, also a one-line one. So: one task, one thread. Put commands that don't depend on each other in one step. Above about 150,000 tokens write the state down (memory, plan, pull request) and ask for a new thread for the next task. Measured on 22 December 2026.

On the Mac a conversation is shortened by itself near 200,000 tokens (`autoCompactWindow` in `.claude/settings.json`; the program's own default is 400,000): a reminder alone did not help, 47 of 86 sessions went over 150,000 between 22 and 26 December.

What reminds you: on the Mac `tool/thread_size.py` says it once per 50,000 tokens above the limit (a hook, and `tool/quiet.sh`). A cloud session has no log a script can read, so there `tool/pr_notes.py` reminds you before a push to look with `get_session` (no id): `context_usage`.

## Checking

The script runs `--check` itself, gives the worker one more try with the error, and pushes only when it passes. You still read the diff (`git diff origin/main...`), because a check proves only what it tests. CI runs as always.

`NOT PUSHED` in the answer: the script found something in the change that may be private (a key, a name or folder of this computer, words of a private decision, a picture, a very large file) and names the place. Read the change on the local branch it names, then push that branch by hand or repair it. A worker cannot push by itself.

## At a limit

Claude at its limit: the script goes on with Codex and leaves Claude alone for an hour. Both at the limit (exit code 3): do small things in the cloud thread, use the local model for text, and tell the owner when the rest continues. Never wait in a loop.

## On the Mac

One worker at a time while something else runs: memory is the tight part (24 GB). Builds and app tests belong in CI. The script clears inherited login variables and never reads login files. Logs, briefs and used tokens: `~/.cache/anthorum-worker/` (`runs.jsonl` has one line per run). What sessions really used: `python3 tool/agent_use.py`, counts only.
