# The roadmap syncs by itself

The owner's vault board "Anthorum roadmap board" is the one list of planned work. A job on the Mac (`org.anthorum.roadmap-sync`, every 15 minutes, `tool/roadmap_sync.py`) keeps it equal with `docs/roadmap/anthorum-roadmap-board.typ` and `docs/plans/activity-plan.md`. The website follows the repository.

So: no session copies the board by hand any more. Change the plan in the repository as before (tracker line, then `python3 tool/roadmap.py sync`); after the merge the vault has it within about 15 minutes. The owner changes the board in the app; it reaches main in 5 to 25 minutes.

## What a pass does

1. Waits when the note was edited in the last 5 minutes.
2. Compares each field of each task in three texts: the vault, main, and main as it was when both last agreed.
3. Writes what changed on main into the vault note, after a backup, and marks that a program wrote it (`docs/vault-format.md`, What a program wrote), so the app's sync does not ask about it.
4. Puts what changed in the vault into one pull request (branch `roadmap/vault-sync`) and turns auto-merge on: GitHub merges it when the checks pass, else a later pass does.

5. Gives the app's board of the note (`boards/<id>.board.json`) the columns Todo, Now, Next, Later and Done, once and after a backup. Todo is for a task just added in the app: it stays there until it has a tracker id. Columns of the owner's own stay.

6. Writes the development note of each finished day into the vault ([lessons.md](lessons.md), The note of the day).

7. Compares the Mac's workers (transcribe, enrich) with those of the installed app's version, and says in the log when they differ (`tool/mac_workers.py`). It updates them only when the owner switched that on with an empty file `update-workers` in the job's folder: once for each version, never while a worker runs. Remove the file to switch it off.
8. Clears error reports of test versions that are older than 90 days from `~/Nextcloud/Anthorum reports` ([error-reports.md](error-reports.md)).
9. Exports the accepted decisions about this repository into `decisions/` in the job's folder, on every pass, also one with nothing to sync or one that stopped (Decisions for cloud sessions, below).
10. Starts the daily reading of how the parts work together, once a day from 4 in the morning ([parts-check.md](parts-check.md)). It runs beside this job.

What the tracker says of a built task (`(DATE: built in PR 1; left: a try on a phone)`) becomes the task's own field `left` on both boards, so an agent that lists open tasks sees it at once ([mcp.md](../mcp.md), Tasks). The tracker's words win. An agent's own `left` on a task without such words stays in the vault.

A known task that stands in none of the three lists goes to Later. An eleventh task in Next stops nothing: the log, `tool/roadmap.py next` and the owner's table say to move one to Later.

## Decisions for cloud sessions

Each pass runs `anthorum facts <vault> export <job folder>/decisions --repo berlogabob/TypstSeq` (the program on the `PATH`, else `~/.local/bin/anthorum`). When `decisions/` is a git checkout with an `origin`, and GitHub answers that the repository is private (`gh api repos/OWNER/NAME`, `private` is true), the job commits and pushes what changed; the date of the copy changes daily, so expect at least one commit a day. A public repository, another host or no answer: nothing is pushed. The log holds counts only. A failure is one log line and the roadmap goes on. `--dry-run` skips all of it.

The owner makes the private repository once (with a README, so it has a branch) and clones it in place of the folder:

```sh
job="$HOME/Library/Application Support/org.anthorum.app/jobs/roadmap-sync"
gh repo create OWNER/NAME --private --add-readme
rm -rf "$job/decisions"                      # only the job's copy, the next pass writes it again
gh repo clone OWNER/NAME "$job/decisions"
```

A cloud session gets its own checkout of that repository, with `ANTHORUM_MEMORY` set to its path in the session's environment settings; `git pull` there brings the newer copy. Never make the repository public.

## What never leaves the vault

- tasks tagged `private`, and tasks without a tracker id (the log lists them, so somebody gives them one);
- fields other than those in `FIELDS` and `PROPERTIES` of the script, such as people or your own fields;
- a dependency or parent that is such a task, new goals, and new text around the tasks.

The words of a task that is public already are public: renaming it on the board renames it on the website.

## When it stops

It changes nothing, and the Mac shows a notification once, when it stops twice in a row:

| Message | What to do |
|---|---|
| `X: due changed in the vault and in the repository` | run it once with `--keep X=vault` or `--keep X=repo` |
| `X is now private but is already public` | take its line out of the tracker and the public copy first, or remove the tag |
| `N tasks are missing from the vault board` | the note is damaged: restore it from `backups/` or the app's history |
| `the checks of pull request N failed` | read the checks; main's format changed or the tracker has a mistake |

A task deleted in the vault comes back while it is open. Cancel it instead.

## On the Mac

macOS asks once whether Python may read the Documents folder, and again after some updates of Python. Until somebody clicks Allow the job waits, and shows a notification after a minute.

Log: `~/Library/Logs/Anthorum/roadmap-sync.log`. State, the last 30 backups of the note and the job's own small checkout: `~/Library/Application Support/org.anthorum.app/jobs/roadmap-sync/`. The job uses the owner's `gh` login and runs only the script that is on main.

```sh
note="$HOME/Documents/Anthorum/Vault/projects/20261220-anthorum-roadmap-board.typ"
python3 tool/roadmap_sync.py "$note" --dry-run      # first: what would it do?
tool/launchd/install.sh roadmap-sync                # writes the job
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/org.anthorum.roadmap-sync.plist
launchctl bootout gui/$(id -u)/org.anthorum.roadmap-sync     # stops it
```

The first pass has no "last agreed" copy, so the vault decides. When main is ahead, save the copy of the last sync by hand as `base.typ` in the job's folder first.
