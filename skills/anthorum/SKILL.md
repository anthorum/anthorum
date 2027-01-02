---
name: anthorum
description: Use the user's Anthorum journal from the shell. Log finished work (work log), recall accepted decisions before working on a repository, search and read notes, list tasks.
---

# Anthorum from the shell

Anthorum is the user's journal and thesis work log. The `anthorum` CLI runs the same
tools as the Anthorum MCP server, one call at a time, so nothing is loaded until
you use it.

Find the CLI and the vault once per session:

- CLI: `$ANTHORUM_BIN`, `anthorum` on `PATH`, or `~/.local/share/anthorum-cli/anthorum`.
- Vault: `$ANTHORUM_VAULT_DIR`, `~/Documents/Anthorum/Vault`, a Nextcloud folder or
  `~/Documents/TyLogVault` (the folder that holds `.anthorum/settings.json`; older
  vaults `.tylog/settings.json`).

Every call is `anthorum call <vault> <tool> '<json arguments>'`. It prints the
result and exits 1 on an error. `anthorum call <vault>` lists every tool with its
arguments.

## Work log

When you finish a piece of work (a change, fix, decision, or opened or merged
pull request), log it once, unasked, before the session ends:

```sh
anthorum call "$VAULT" save_conversation '{"title":"Fix Safari export button","agent":"Claude Code","model":"<your model>","mode":"summary","summary":"What was done, why, the decision, the PR link (at most 6 short lines)","prs":["https://github.com/owner/repo/pull/12"],"date":"YYYY-MM-DD","project":"<project note id>"}'
```

Find the project note ID with `search`. Never write personal or family names
or other private details in a log entry.

## Memory

Before working on a repository, recall what the user decided:

```sh
anthorum call "$VAULT" recall '{"query":"<the task>","repo":"owner/name"}'
```

A decision marked `changed` or `missing` must be checked against the code
before you rely on it. One held back rests on text the user corrected: read the
note as it is now, and don't use the old decision. `anthorum recall <vault> <words> --repo owner/name` is the
same as plain text. Add `"as_of":"YYYY-MM-DD"` (`--as-of`) for what was
decided and valid on a past day.

To suggest a decision, propose it; the user accepts it in Incoming, and
until then it is not memory:

```sh
anthorum call "$VAULT" remember '{"statement":"...","reason":"...","cites":["owner/name:path#decl"],"source":"<where it was decided>"}'
```

To cite a note, give some exact words of the paragraph it rests on:
`note:<id> "exact words"`.

It is refused without a source, with a citation that does not resolve, for
a duplicate, or when 20 proposals are waiting.

To see what a note, file or function connects to (calls, callers, imports,
links, decisions citing it), explore it:

```sh
anthorum explore "$VAULT" checkClaims --budget 1500
```

Several matches list ids; call again with one. `--relation calls` shows one
relation, `--depth 2` adds the most connected neighbours. For a diagram of
the same neighbourhood, `anthorum graph export "$VAULT" --about checkClaims
--format mermaid` (or `graphml`; MCP: `explore` with `format`).

How two things connect: `anthorum explore "$VAULT" "Page A" --to "Page B"`.
What is close to a page but not linked to it, with open tasks and last change:
`anthorum explore "$VAULT" "Page A" --near` (MCP: `to`, `near`).

## Reading

| Need | Call |
| --- | --- |
| Find notes | `search '{"query":"words"}'` |
| Read a note | `get_note '{"id":"<id>"}'` |
| Notes linking to one | `backlinks '{"id":"<id>"}'` |
| Open tasks | `list_tasks '{"status":"todo","columns":["text","due"]}'` |
| Tasks under a goal, on a board | `anthorum tasks "$VAULT" --parent <id> --board <id> --where due:withinDays:14` |
| New in Incoming | `incoming_list` |
| What the user corrected that a decision or file still rests on | `corrections` |
| What is broken in the vault (repairs nothing) | `health_report` |
| What Anthorum learned and repaired, by week | `learn_report '{"weeks":4}'` |
| A mapped GitHub repository: areas, main files | `repo_map '{"repo":"owner/name"}'` |
| Short commands the extensions offer, with the text each writes | `short_commands` |
| A note in the terminal | `anthorum show <id or title> --vault "$VAULT" --plain` |

Lists come 25 items a page and notes 8000 characters a page. When there is
more, the last line says so and gives a cursor: pass it back as
`"cursor":"<value>"` to read on. Read further only when you need it.

A task with `left` is built already and only that remains: don't build it again.
When you built a task and a check remains, set it: `--left "built; left: a try on a phone"`.

To change a task: `anthorum task "$VAULT" <task id> --status done --due YYYY-MM-DD`
(`anthorum --help` has every option; MCP: `update_task`). The user's
running clock is not touched; add `--clock` to status `doing` only when the user
asks to track time on the task.

To rename a page: `rename_page '{"id":"<id>","title":"New title"}'`, never by editing
its title or moving the file. Anthorum must be open; it changes the links too.
There is no tool that joins two pages: ask the user to do it.

A page your script keeps up to date (a sensor, a contact) is a record:
`upsert_record '{"kind":"...","id":"...","title":"...","properties":{},"owner":"<your name>"}'`.
A name in a day page that may deserve a page: `propose_mention
'{"id":"<day page id>","surface":"<name>","type":"person","line":12}'` asks the user in Incoming.

Writing notes (`edit_note`, `add_task`, `update_task`, `upsert_record`, `rename_page`, `daily_append`) changes the user's
journal: do it only when the user asked for it. In some vaults they only suggest
the change: the answer then says it waits in Incoming. Tell the user so, don't
send it again, and don't edit the file yourself instead.
