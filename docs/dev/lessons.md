# Work logs itself

A session forgets, so nothing here depends on one remembering. Each part is asked for by a check or done by a script.

| What | Where it is kept | Who sees to it |
|---|---|---|
| What became of the task | its line in the plan | CI (`tool/roadmap.py check`, `tool/pr_notes.py`) |
| What changed for the user | `CHANGELOG.md`, the guides | CI (`tool/pr_notes.py`) |
| What the work found, for later | an idea in the plan, in Later | CI (`tool/lessons.py --check`) |
| What the work learned | the commit message | CI (`tool/lessons.py --check`) |
| A note of each day in the owner's vault | the vault, on the daily page | the Mac's job (`tool/work_log.py`) |
| The plan in the owner's vault | the vault board | the Mac's job ([roadmap-sync.md](roadmap-sync.md)) |

## Found and learned

A pull request that changes code has both lines in one of its commit messages, each at the start of a line:

```
Found: ID.64
Learned: A second nightly run by hand cancels the Mac job of the first.
```

- **Found** is a fault or an idea that this work does not do. `python3 tool/lessons.py found "one line"` puts it into Later under a new id and prints the line to use.
- **Learned** is one sentence that saves the next session time: a trap, a cause that was not obvious, a way that did not work. Not what the change does.
- `Found: nothing` and `Learned: nothing` are answers. An invented lesson is worse than none.
- A lesson that a check can hold is better as a check: put it into `Found`.
- The repository is public: no names, nothing from the owner's vault or decisions.
- A long line goes on in the next one, indented.

It has to be a commit message, because git keeps it and every checkout has it. A description on GitHub does not reach the next session.

## Who reads it

`python3 tool/brief.py` shows the five newest lessons at the start of a session, and the ones that fit when it is asked about a task. `python3 tool/lessons.py "words"` finds more. A cloud session has only the newest commits until `bash tool/cloud_setup.sh` fetched the other messages.

## The note of the day

The roadmap job on the Mac writes one note for each finished day with merged work: the pull requests, what they found and what they learned. It reads only the commit messages on main and asks no AI. A day when the Mac was off is written later, up to 14 days back. `python3 tool/work_log.py 2026-12-30` prints a day's note and writes nothing.

The last day written is in `work-log.json` in the job's folder ([roadmap-sync.md](roadmap-sync.md), On the Mac). A failure stands in the job's log as "no development note" and never stops the roadmap.

## What we took from others

Compared on 30 December 2026; ideas only, no code was copied.

| Tool | Taken | Left out |
|---|---|---|
| Changelog fragments (towncrier, changesets) | the note is written with the change and CI fails without it | a file for each note: the commit message has the same use and no clean-up |
| gitlearn | lessons come from merged work, not from memory | an AI that rewrites the instructions after every ten merges: costs tokens, needs a reader, and makes every session's start longer |
| GitHub Agentic Workflows (daily status, plan updater) | a daily look for what was missed | an AI run every day for what a script can count |
| Lessons as checks (a write-up on dev.to) | a lesson that a machine can hold becomes a check | |
