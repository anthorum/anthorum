# Anthorum MCP server

Anthorum exposes a local Model Context Protocol (MCP) server over
standard input and output. It lets an MCP client search note source text and
read a note by its Anthorum ID, edit an existing note (append, or replace a section), list its backlinks and tasks, append text to an existing daily note, add tasks to notes and change them, upsert an owned record, and list what the repair engine finds. It also saves agent conversations, lists Incoming notes, reads repository maps, and reads and proposes decisions. It opens no network listener unless you start it with `--http` ([Online door](#online-door)). Refreshing a health report writes report and scan cursor files under `_system/heal/`.

## Requirements and launch command

The server requires a valid Anthorum vault (including
`.anthorum/settings.json`). From a checkout of this repository, launch it with:

```sh
dart run /absolute/path/to/anthorum/packages/anthorum_core/bin/anthorum.dart \
  mcp /absolute/path/to/vault
```

Replace both paths with local absolute paths. The MCP client starts this
process and exchanges newline-delimited JSON-RPC messages over stdin/stdout;
do not add logging or other output to stdout when running the server. The
process exits when its input closes. A missing or invalid vault marker causes
startup to fail.

## Install without the repo

The desktop app (0.44 and later) installs the CLI by itself: it keeps it in
Anthorum › System › bin and makes `anthorum` a terminal command
(docs/app-folders.md → Command line). Use the downloads below only on a
computer without the app.

On Apple Silicon, download `anthorum-cli-macos-arm64.tar.gz` and its `.sha256`
file from [GitHub Releases](https://github.com/anthorum/anthorum/releases).
In the download directory, verify and install them:

```sh
shasum -a 256 -c anthorum-cli-macos-arm64.tar.gz.sha256
mkdir -p "$HOME/.local/share/anthorum-cli"
tar xzf anthorum-cli-macos-arm64.tar.gz -C "$HOME/.local/share/anthorum-cli"
xattr -d com.apple.quarantine "$HOME/.local/share/anthorum-cli/anthorum" "$HOME/.local/share/anthorum-cli/anthorum-engine"
```

On Linux x64 (glibc 2.35 or newer) use `anthorum-cli-linux-x64.tar.gz` the same
way (`sha256sum -c`, no `xattr` step). On Windows x64, unzip
`anthorum-cli-windows-x64.zip` into a folder such as
`%LOCALAPPDATA%\anthorum-cli` and run `anthorum.exe`.

Keep the extracted `typst/` directory next to `anthorum`; the CLI uses it for
vault initialization and maintenance. The compiled CLI does not require Dart.
If the binary has no quarantine attribute, `xattr` reports that it is absent.

For Claude Code, add the following to a project `.mcp.json`; for Claude Desktop,
add it to `claude_desktop_config.json`. Replace both paths with absolute paths
for your machine:

```json
{
  "mcpServers": {
    "anthorum": {
      "command": "/Users/YOU/.local/share/anthorum-cli/anthorum",
      "args": ["mcp", "/absolute/path/to/vault"]
    }
  }
}
```

## Protocol versions

The server speaks MCP 2026-07-28, which has no handshake: every request
carries `io.modelcontextprotocol/protocolVersion` and
`io.modelcontextprotocol/clientCapabilities` in `params._meta`, and every
result has `resultType` and the server's name in `_meta`. `server/discover`
returns the supported versions, the capabilities and the server
`instructions`. A request naming another version gets error `-32022` with the
supported list; a missing `clientCapabilities` gets `-32602`.

Clients that still open with `initialize` (2024-11-05, 2025-03-26,
2025-06-18, 2025-11-25) are served as before, and `initialize` returns the
same `instructions`. Over HTTP (`--http`) the server keeps no session, and
each message stands alone.

## Online door

A chat on the web cannot start a program on your computer. `--http` opens the
same server to it over HTTP:

```sh
anthorum mcp /path/to/vault --new-key
anthorum mcp /path/to/vault --http --public-url https://name.example.org
```

The server listens on `127.0.0.1` only, on port 8765 or the one of `--port`.
No option changes the address. `--public-url` is the https address that a
tunnel of your own brings to that port; the server does not make the tunnel.
In the chat, add a connector with the address `https://name.example.org/mcp`.

**The tunnel of Tailscale.** With [Tailscale](https://tailscale.com) on this
computer, `--funnel` in place of `--public-url` makes the tunnel too:

```sh
anthorum mcp /path/to/vault --http --funnel
```

It takes the name that Tailscale gives this computer, opens the door on any
free port (or the one of `--port`) and then starts Tailscale Funnel on port 443.
The tunnel is open only while this program runs: both end when its standard
input closes, when you stop it, and when Tailscale ends the tunnel. Started
with no open input, it ends at once. Standard output is for a program, one JSON
object a line:

| Line | Meaning |
| --- | --- |
| `{"state":"starting"}` | It looks for Tailscale and opens the door. |
| `{"state":"allow","url":"https://login.tailscale.com/…"}` | Funnel is not allowed yet. Open the link and allow it; the program waits and goes on by itself. |
| `{"state":"open","url":"https://<name>/mcp"}` | The door is open at this address. |
| `{"state":"error","code":"…","message":"…"}` | Nothing is open; the program ends with code 1. |

The codes: `no-tailscale` (not installed), `tailscale-off` (not connected),
`no-key` (make one with `--new-key`), `busy` (Tailscale already uses port 443
of this computer for something else), `failed` (anything else).

**The key.** `--new-key` shows the door key once. Only its SHA-256 is kept, in
`mcp-door` in the folder of this computer ([App folders](app-folders.md)),
never in the vault. Without a key `--http` does not start. Who has the key
reads every note that is not closed: keep it like a password.

**The sign-in.** A chat registers itself and opens a page that names the
address you give access to. Check that address, then type the door key. The
chat gets a token for 24 hours and a second one, for 30 days, that renews it
and is replaced at each use (OAuth 2.1 with PKCE). A program that can send a
header may use the key itself: `Authorization: Bearer <key>`. After ten wrong
tries in a minute the door refuses every wrong try for a minute; the right key
or token still gets in, so nobody can lock the owner out.

**The rules**, whatever the vault's own rule for agents says:

- Every change to a note is a proposal that waits in Incoming.
- `save_conversation`, `rename_page`, starting or stopping the time clock, and
  a new health report are refused.
- A note with the tag `private` does not exist here, and no note in a folder
  listed in `_system/settings/agents.json`:
  `{"online_closed": ["notes/family/"]}`. Where an open note names a closed
  one, the answer says `[closed]`. While that file cannot be read, every call
  is refused.
- The door knows a closed note by its names: id, title, aliases and path. What
  an open note tells about it in other words is the text of the open note, and
  is shown.

**The log.** Each call is a line in `_system/online/calls.jsonl`: the time, the
tool, the client, the ids of the notes asked for, and `ok` or `error`. It holds
no text, key or token.

**To close the door** stop the program. `--new-key` makes the old key and every
token worthless at once, also while the server runs.

## Pages

`search`, `list_tasks`, `backlinks` and `incoming_list` return 25 items a page
(`limit`: 1-100); `get_note` and `health_report` return 8,000 characters a
page, cut at a line end. When there is more, the result has a second text
block such as `Showing 1-25 of 602. Next page: cursor "…"`; call the tool again
with the same arguments and that `cursor`. The first block is always the page
itself (a JSON array for lists), so a one-page result looks as it did before.

`packages/anthorum_core/tool/mcp_tokens.dart` measures the cost (bytes, about tokens, ms) of the setup
an agent reads and of typical results; on a synthetic 300-note vault:

| What (measured when the server listed 15 tools; it lists more now) | Before (tokens) | After (tokens) |
| --- | ---: | ---: |
| instructions | 306 | 178 |
| tools/list (15 tools) | 1,322 | 1,405 |
| `list_tasks` | 42,735 | 681 (page 1 of 24) |
| `backlinks` of a hub note | 6,592 | 565 (page 1 of 12) |
| `get_note`, long note | 8,653 | 2,015 (page 1 of 5) |
| `search` | 1,089 (50 matches) | 548 (25) |

## Tasks

To edit a task on a board, tap its card. Status lists the board columns in
order, including custom columns, then Cancelled. Saving a column choice moves
the card just like dragging it. Choose Urgent, High, Normal or Low for priority.
Type a due date as `YYYY-MM-DD` or use the calendar beside Due.

On a phone, tap Save or dismiss the sheet to discard edits. From 840 dp wide,
the 520 dp dialog has Cancel and Save at the bottom right. Save also applies
parent, file and custom field changes. Adding pictures and opening the note
take effect immediately.

`list_tasks` filters as the app's boards do. Conditions add up, and one that
can't be read is refused with the names it could be, never answered with every
task:

```sh
anthorum call <vault> list_tasks '{"parent":"g11","filter":[{"field":"due","op":"withinDays","value":14}],"sort":"priority,due","columns":["text","status","due"]}'
anthorum tasks <vault> --parent g11 --where due:withinDays:14 --sort priority,due
```

- `status` also takes a board column. `todo` includes the tasks parked in a
  column such as Backlog; the condition `status equals todo` does not, as on a
  board.
- `parent` lists the tasks directly under one. A task's parent is its property
  `parent`, or a tag that is another task's ID.
- `board` keeps to the tasks of one board, `view` applies a filter and order
  saved there. Own fields work like any other column.
- `columns` returns only those columns (and `id`); without it a page holds
  whole tasks.
- `left` comes with every open task that has it, whatever the columns: the task
  is built already and only this remains, such as a try on a phone. Nobody
  builds it again. `update_task` sets it (`--left`), and an empty value takes
  it away. A task that ends keeps it, but it is no longer shown, also not when
  the task repeats or is opened again. In the file it is the task's own field
  `left`, and `left_done` holds the words that are over.

`update_task` changes what it is given and leaves the rest of the note as it
was. `add_task` takes the same arguments for a new task. The rules are those of
the app: `done` moves a repeating task on and ends its own clock, and a column
such as `backlog` parks a todo task. One rule differs, to keep the user's time
log right: `doing` starts no clock and leaves the running one alone. With
`"clock": true` (`--clock`) it does as in the app: the task's clock starts and
the running task stops (the answer names it under `stopped`, or under `still_running` when it could not be stopped). People must have a person note. The
note is read back before it is saved, and every change is logged in
`_system/decisions/mcp.jsonl`. In the terminal:

```sh
anthorum task <vault> <task id> --status done --due 2027-01-05
```

## Agent skill (no MCP server)

`skills/anthorum/SKILL.md` is an Agent Skill that uses the CLI instead of a
connected server. Until an agent uses it, it costs only its name and
description (about 60 tokens) instead of the server's instructions and tool
list (about 1,600). Each call is

```sh
anthorum call <vault> <tool> '<json arguments>'
```

which runs one MCP tool and prints its result (exit code 1 on an error);
`anthorum call <vault>` lists the tools and their arguments. The CLI downloads
include `skills/anthorum/`. For Claude Code, copy that folder to
`~/.claude/skills/anthorum/` (or a project's `.claude/skills/`). The compiled CLI
answers in well under a second; `dart run` from a checkout takes several
seconds to start each call.

## Work log

The server's `instructions` (in `server/discover`, and in `initialize` for
older clients) ask every connected agent to call `save_conversation` with mode `summary` when
it finishes a piece of work, without being asked. The entry is at most six
short lines (what was done, why, the decision, the pull request or commit),
carries `date` and `project`, and never names people or private details.
`save_conversation` creates the day's daily page from the app's starter page
when it does not exist, so an entry can be saved before Anthorum opens the day.
Optional `prs` (https links) and `transcript` (the agent's session transcript
path) are kept as the entry's `prs` and `transcript` properties (AMS.4).

Claude Code sessions in this repository also run `.claude/session-log.sh` when
they end (`.claude/settings.json`, `SessionEnd`). If the transcript has no
`save_conversation` call, it runs

```sh
anthorum session-log <vault> --repo <dir> --transcript <file.jsonl> --project-title Anthorum
```

which saves an entry listing the commits made in this folder since the session
started (at most eight), their `Decision:` trailers and the pull request links
the agent wrote. Lines that mention family words are left out. The hook finds
the vault in `$ANTHORUM_VAULT_DIR`, then `~/Documents/Anthorum/Vault`,
`~/Documents/TyLogVault` or a `TyLogVault` folder under a Nextcloud folder in
`~/Library/CloudStorage`, and the CLI in
`$ANTHORUM_BIN`, `anthorum` on `PATH` or `~/.local/bin/anthorum` (falling back to
`dart run` on this checkout). `$ANTHORUM_PROJECT` sets the project note ID.
The entry keeps the transcript path and the PR links as properties. When the
agent did log the session, the hook adds the transcript path and any missing PR
links to the notes its `save_conversation` calls wrote instead.
Without a vault (for example a cloud session) it does nothing.

## Available tools

<!-- tools: generated by `dart run tool/command_docs.dart` -->
| Tool | Arguments | Description |
| --- | --- | --- |
| `upsert_record` | `kind` (string, required), `id` (string, required), `title` (string, required), `properties` (object, required), `body` (string), `owner` (string, required) | Create or update an owned record. On an update, leave out body to keep the text of the page; a body replaces all of it. A property set to null is removed. |
| `propose_mention` | `id` (string, required), `surface` (string, required), `type` (string, required), `line` (integer, required) | Queue a mention from a daily note for Incoming review. |
| `add_task` | `id` (string, required), `text` (string, required), `status` (string), `clock` (boolean), `priority` (string), `scheduled` (string), `due` (string), `left` (string), `parent` (string), `people` (array of string), `fields` (object) | Add a task to an existing note by its unique ID. |
| `update_task` | `id` (string, required), `note` (string), `status` (string), `clock` (boolean), `priority` (string), `scheduled` (string), `due` (string), `left` (string), `parent` (string), `people` (array of string), `fields` (object) | Change a task by its ID (from list_tasks): only what is given changes. |
| `edit_note` | `id` (string, required), `mode` (string, required), `text` (string, required), `heading` (string) | Edit an existing note by its ID: append text at the end, or replace the body of one section (found by its heading; added at the end when missing). text is Markdown; a line `name:: value` (email:: …, born:: 1990-02-01) is a detail of the page. The note header is never changed. |
| `rename_page` | `id` (string, required), `title` (string, required) | Give a page a new title; its file and the links to it follow. Only when the user asks. Anthorum must be open on this vault: it makes the change. |
| `daily_append` | `date` (string, required), `text` (string, required), `link` (string) | Append literal text, and a link to a note, to an existing daily note. |
| `save_conversation` | `title` (string, required), `agent` (string, required), `model` (string), `mode` (string, required), `messages` (array of object), `summary` (string), `date` (string), `project` (string), `tags` (array of string), `prs` (array of string), `transcript` (string) | Save an agent conversation as a note linked from its day's daily page (today unless date; the page is created if missing). project: project note ID. Use mode summary to log work. |
| `incoming_list` | `cursor` (string), `limit` (integer) | List vault notes with new attention, 25 a page. |
| `learn_report` | `weeks` (integer) | Read weekly learning and repair counts. |
| `corrections` | None | Read only: what the user corrected that something still rests on. Decisions held back because their paragraph changed or is gone, and files that still name a deleted note or hold a paragraph of it (none is the goal). |
| `health_report` | `refresh` (boolean), `cursor` (string) | List what the repair engine finds in the vault. It repairs nothing. |
| `backlinks` | `id` (string, required), `cursor` (string), `limit` (integer) | List notes linking to a note, 25 a page. |
| `list_tasks` | `query` (string), `status` (string), `parent` (string), `filter` (array of object), `sort` (string), `board` (string), `view` (string), `columns` (array of string), `cursor` (string), `limit` (integer) | List tasks, 25 a page, with the filters of the app's boards. Give columns for a short answer. left on an open task: it is built already, only this remains; do not build it again. |
| `search` | `query` (string, required), `cursor` (string), `limit` (integer) | Search the vault as the app does, best page first, 25 a page. Words match with or without accents; a whole question works too. A page marked `some_words` lacks a part of the query: read it before you rely on it. Put the query in "quotes" for that exact text (code, a phrase), ignoring case. |
| `repo_map` | `repo` (string), `area` (string), `budget` (integer) | Map of a GitHub repository mapped in Anthorum: areas and what each uses, most imported files and their declarations, outside packages. area: that area's files. Without repo: the mapped repositories. |
| `short_commands` | None | Short commands Anthorum extensions offer in the slash menu, with the text each writes. To use one, write that text into a line (for example with daily_append). |
| `get_note` | `id` (string, required), `cursor` (string) | Read a note by its Anthorum ID, 8000 characters a page. |
| `recall` | `query` (string), `repo` (string), `budget` (integer), `as_of` (string) | Agent memory, read only: accepted decisions matching the query, with reason and citations checked against the repo map (same, changed: re-check against the code, missing, unchecked), then the repository's decision records, matching notes and its overview. Call it before working on a repository. |
| `remember` | `statement` (string, required), `reason` (string), `said` (string), `cites` (array of string, required), `source` (string, required), `valid_from` (string), `valid_until` (string) | Propose a decision for the user to review in Incoming; it is not memory until the user accepts it. Needs a source and at least one citation that exists now (owner/name:path[#declaration] in a mapped repository, or note:\<id> "exact words of the paragraph it rests on"). When the user changes that paragraph, the decision is held back. |
| `explore` | `what` (string, required), `to` (string), `near` (boolean), `depth` (integer), `relation` (string), `budget` (integer), `format` (string), `unsure` (boolean) | Read only: a node of the vault or code graph (note, repository, file, declaration) with its claims grouped by relation, proof markers and accepted decisions, in a token budget. Several matches list ids to choose from. |
<!-- /tools -->

### Agents only suggest changes

By default the write tools change notes at once. A note that the app or a sync changed since the tool read it is not written over: the tool answers with an error, and the agent reads the note again. Settings > AI > "Agents only suggest changes", or `anthorum proposals <vault> mode propose`, makes `edit_note`, `daily_append`, `add_task`, `update_task` and `upsert_record` write a proposal instead (`_system/proposals/<id>.json`). No note changes until the user accepts it in Incoming or with `anthorum proposals <vault> accept <id>`. There is no MCP tool that accepts.

- A coding session (the MCP client name is `claude-code` or starts with `codex`) changes pages only as suggestions, also without that file: its `edit_note` and `daily_append` make proposals. `save_conversation`, tasks (`add_task`, `update_task`) and the roadmap stay direct. A vault whose file says `"writes": "direct"`, or lists the tool in `direct`, lets it write.
- The rule is in `_system/settings/agents.json`, so it goes to every device of the vault: `{"writes": "propose", "direct": ["save_conversation"]}`. A file that can't be read counts as `propose`. A server reads the rule at each call.
- `direct` lists what may still write by itself: `save_conversation` (the work log; it only makes new notes) and `owner:<name>` for the records of one worker. Change it with `--allow save_conversation,owner:NAME` or `--allow none`. The agent itself says which owner it writes for, so this rule sorts honest workers; it is not a lock against a program that lies.
- A proposal keeps the text it was made against. When that place in the note has changed since, it can only be rejected: the user's text wins.
- The same change asked for again while it waits stays one proposal: the tool answers with the id it gave before.
- At most 50 proposals wait at a time; after that the tools say so and write nothing.
- Each proposal carries `origin` (`agent`), `client` (the name the MCP client gave) and `tool`. Each decision is a row in the normal decision log with the source `agent-edit`.
- It is a rule for these tools, not a lock: an agent that may also run commands or edit files can still change the vault's files. Give such an agent no access to the vault folder.

### What the user corrected

A decision that cites a note rests on one paragraph of it (ADR 0013). When the user changes or removes that paragraph, `recall` and `explore` hold the decision back and name the note to read again. The user says in Incoming whether it still holds. Claims a model read from a note go when their words do.

- `remember` needs the words it rests on: `note:<id> "exact words"`. Only a fingerprint of the paragraph is kept.
- `said` is for the exact words of the user in a conversation: the card in Incoming shows them, so the user knows what the decision is about. It is not hashed and `recall` does not give it. Words from a note go in the citation instead, so that they leave with the note.
- The first answer after a correction starts with an extra text block, `Corrected since you read it: note:<id> (changed)`, for notes and decisions this session was given. It is said once.
- `corrections` lists decisions held back and files that still name a deleted note or hold a paragraph of it. The same in the terminal: `anthorum corrections check <vault>`; `clean` first removes suggestions made from deleted notes.
- A deletion in the app writes a receipt without words to `_system/corrections/<device>.jsonl`. Each device also notes there when it first met a correction. How to measure: research note.

### Details

`search`: `query`: non-empty string; optional `cursor`, `limit`. The same word index and order as the app's Search ([search-index.md](dev/search-index.md)), 25 a page; each match contains `id`, `title`, and `path`. After the pages with every word come up to 20 pages with a part of them, marked `"some_words": true`; when all are marked, the vault may have no answer. The server starts from the app's saved index and adds what changed in memory; it writes nothing. A query in double quotes, or one that finds no page with every word, is searched as exact text in the files, ignoring case, sorted by path.

`get_note`: `id`: non-empty string; optional `cursor`. Returns the source of the note with that Anthorum ID, 8,000 characters a page.

`backlinks`: `id`: non-empty string; optional `cursor`, `limit`. Returns linking notes as JSON objects with `id`, `title`, and `path`, 25 a page. The target ID must be unique.

`list_tasks`: None; optional `query`, `status`, `parent`, `filter`, `sort`, `board`, `view`, `columns`, `cursor`, `limit`. Returns tasks as JSON objects (note path, status, dates; empty fields left out), 25 a page; `status` keeps only tasks with that status.

`add_task`: `id`: unique note ID; `text`: non-empty single-line string. Adds a task above the generated entities block in an existing note, and records a decision. Returns the note path and new task ID.

`edit_note`: `id`: unique note ID; `mode`: `append` or `replace_section`; `text`: Markdown; `heading` (for `replace_section`). Appends text at the end of the note, or replaces the body of the section with that heading (text matched case-insensitively, up to the next heading of the same or higher level; added at the end when missing). Always above the generated entities block; the note header can't change. Records a decision. Returns `path` and `id`.

`rename_page`: `id`: unique note ID; `title`: non-empty single-line string. Asks the open app to rename the page, as `anthorum rename-page` does, so links and unsaved typing are kept; with the app closed nothing changes. Records a decision. Returns the new `path` and `id`, or that the app is still working on it. Where agents only suggest changes it is refused, unless `direct` names it. There is no tool that joins two pages: that removes one, so a person does it.

`daily_append`: `date`: YYYY-MM-DD; `text`: non-empty single-line string; optional `link`: unique note ID. Appends literal text, then a link to that note, above the generated entities block in the existing canonical daily note, and records a decision. Returns the note path.

`incoming_list`: None; optional `cursor`, `limit`. Returns vault notes with new attention, sorted by path, 25 a page, with `id`, `title`, `path`, `kind`, and `date` (left out when there is none).

`propose_mention`: `id`: unique daily note ID; `surface`: non-empty single-line text; `type`: person, place, organization, project, or event; `line`: 1-based line number. Queues a mention present on that line in the Incoming suggestions sidecar and records a decision. Returns the note and proposal paths.

`repo_map`: None; optional `repo` (`owner/name` or a GitHub URL), `area`, `budget` (200-40000 characters, default 6000). Without `repo`, lists repositories mapped in the app (`_system/derived/repo-map@1/`). With `repo`, a plain overview: what changed since the previous pin (when there was one), areas and what each imports, the most imported files with their declarations, outside packages. With `area`, that area's files and declarations. The answer starts with one freshness line: `Map of owner/name at <commit>, as of <date>` (the map's date; for maps saved before GF.2a, the file's date).

`recall`: None; optional `query`, `repo` (`owner/name`), `budget` (500-40000 characters, default 6000). Agent memory, read only (ADR 0009): decisions the user accepted that share at least one content word with the query (stop words left out, a plural `s` dropped), most matching words first, then most whole-word matches, ties newest first; with `repo`, those that cite that repository or only notes; with reason and each citation labelled `same` (cited source byte-identical to when it was decided), `changed` (re-check against the code), `missing` (file, declaration or note gone) or `unchecked` (no map, or a cited note in an exported copy); then how many wait for a decision, the repository's decision records (`docs/adr`, `docs/decisions`) from its map, matching notes, and the repo map overview for `repo`. Facts whose valid time has ended are one line, `N earlier decisions (ask with as_of)`. Optional `as_of` (`YYYY-MM-DD`): decisions accepted and valid on that day (ADR 0009 Revision 2026-12-21).

`remember`: `statement`, `cites` (at least one: `owner/name:path[#declaration]` or `note:<id> "exact words"`), `source`; optional `reason`, `said`, `valid_from`, `valid_until`. A proposal only: writes a fact record with no decision row, shown in Incoming; it is not memory until the user accepts it. Refused without a source, with a citation that does not resolve now, for a duplicate of any fact, or when 20 proposals are waiting. `agent` is the client's name.

`explore`: `what` (id, title, declaration or file name); optional `depth` (1-2), `relation`, `budget` (200-10000 tokens, default 1500); `format` (`text`, `mermaid`, `graphml`) and `unsure` (also ambiguous and held claims). Instead of the claims: `to` (a second node: how the two connect, step by step) or `near: true` (what shares the most with the node but is not linked to it, pages with open tasks and last change). Read only: one node of the vault or code graph (note, repository, file, declaration) with its claims grouped by relation and direction (`calls` / `called by`, `links to` / `linked from`, ...), a marker on every claim that is not read directly (`inferred: why`, `one of: a, b`, `not found`), and the accepted decisions citing it with `recall`'s labels. Starts with the freshness line(s); ids inside one repository are printed without `owner/name:` after a line saying so; imports from outside the repository are one `outside:` line; ends with `N claims around this node, M shown`. Several matches: up to 8 ids to choose from. Output contract: [graph format](graph-format.md#explore-gf4a). The server keeps what it reads between calls until a claim file, repo map, decision or the saved index changes (MCP.7). With `format` `mermaid` or `graphml` and one matching node it returns the claims within `depth` steps as that diagram ([exports](graph-format.md#exports-gf6)); several matches get the text candidates list.

`short_commands`: None. Returns the extensions' short commands (ADR 0005) as JSON objects with `name`, `help`, `writes`, optional `example`, and `extension`. Built-ins plus installed packs. To use one, write its `writes` text into a line, for example with `daily_append`.

`health_report`: Optional `refresh`: boolean, `cursor`. Returns what the repair engine finds as JSON, 8,000 characters a page: `automatic` and `cards` count the findings, each entry of `issues` has `path`, `code`, `automatic` and, when known, `line`, `message`, `original` and `fix`. `refused` says why links and formatting were not checked. It repairs nothing. Set `refresh` to `true` to also read every page for what only a person can mend; that writes cards to `_system/heal/`, which the app shows in Incoming. A `cursor` goes on in the report of the last call without one.

### Agent memory decisions

A decision is an owned record of kind `fact` (ADR 0009): `statement`, `reason`, `cites`, `cite_shas` (content hash of each cited file), `source`, `agent`, `recorded_at`. Only the user writes and decides them; each decision is a row in `_system/decisions/facts.jsonl` with the sha256 of the exact text and citations, so an edit takes the record out of memory until it is decided again. `upsert_record` refuses `kind: fact`.

```bash
anthorum facts <vault> add "Retries stay at 3" --reason "The server rate-limits" \
  --cite anthorum/anthorum:lib/sync/retry.dart#retries --cite note:<id>
anthorum facts <vault> --status all           # proposed, edited, accepted, retracted, superseded
anthorum facts <vault> accept|retract|supersede <fact-id>
anthorum facts <vault> add "Sync runs hourly" --cite note:<id> --from 2026-01-01 --until 2026-07-01
anthorum facts <vault> supersede <old-id> --by <new-id>   # new gets replaces:, old ends today
anthorum facts <vault> propose "Merge keeps both" --cite owner/name:lib/merge.dart --source "<where>"
anthorum recall <vault> retries --repo anthorum/anthorum
anthorum recall <vault> retries --as-of 2026-07-01      # what was decided and valid that day
```

A repository that moved on GitHub is one repository under both names (`movedRepositories` in `agent_facts.dart`: berlogabob/TypstSeq is anthorum/anthorum), so `--repo` with either name finds the decisions made before and after the move. Sessions without the vault use an exported copy in a private folder: `anthorum facts <vault> export <folder> --repo owner/name` writes the accepted decisions about that repository there, byte for byte, with their decision rows. Records tagged `private` stay in the vault and are counted in the answer; a decision that is no longer accepted leaves the copy on the next export. In a checkout, `python3 tool/brief.py` lists the decisions of the copy, `python3 tool/brief.py "words"` those that match, each with a word when its cited file changed since, and `python3 tool/brief.py --remember "what" --why "why" --cite PATH --source "owner, 1 Dec 2026" --said "their words"` adds a proposal to it. `anthorum facts <vault> import <folder>` brings those proposals to Incoming, at most 20 waiting. The folder is `$ANTHORUM_MEMORY`, else the project folder of a cloud session, else the vault on the Mac. Accepting a decision is not a yes to publishing it, so the copy never goes into a public repository.

On the owner's Mac the roadmap job exports the copy by itself and pushes it to a private repository ([roadmap-sync](dev/roadmap-sync.md#decisions-for-cloud-sessions)). The owner makes that repository once (`gh repo create OWNER/NAME --private --add-readme`, then clones it as `decisions/` in the job's folder). A cloud session checks it out and sets `ANTHORUM_MEMORY` to the checkout's path.

`valid_from`/`valid_until` (exclusive) say when a statement holds; they are hashed only when set. Agents propose with MCP `remember` (the same guards as `facts propose`); a proposal waits in Incoming and is never recalled until the user accepts it.

The server's instructions ask agents to call `recall` before working on a repository, and `explore` to see what a note, file or function connects to; they say `remember` only proposes and the user accepts.

### Graph claims check

`anthorum graph check <vault> [--json]` reads the claim files in `_system/derived/graph@1/` and `_system/graph/model/` ([graph format](graph-format.md)) and lists problems as `<severity> <code> <file>:<line> <message>`: bad JSON, a missing required field, unknown `sure`, `why` or `maybe` missing, a maker not of the form `human`, `parser:<name>@<rules>`, `model:<name>`, `agent:<name>`, a model claim in the rebuildable `derived` folder, an unresolved `?name` object marked `extracted`, a relation that is neither core nor an entity slot of the ontology, unsorted or duplicate lines, a claim in the wrong file, a model claim without a quote, a quote not found word for word in the cited note, a cited note that does not exist, `replaces` naming no known claim, and (warning) `changed` when a code source's hash differs from the saved repo map. Exit 0 with no errors (warnings allowed), 1 otherwise. No MCP tool.

`anthorum graph claims <vault> [--about <id>] [--relation <r>] [--limit <n>] [--json]` prints every claim the vault holds ([graph format](graph-format.md#claims-a-note-holds-gf3a)): the claims of the notes themselves (links, accepted mentions, entity slots, citations, repositories), computed from the saved index and never written, plus the claim files, one per key (`human` over `parser:` over `model:`). `--about` keeps claims whose subject or object is that id, `--relation` one relation, `--limit` the first n. Readable lines `s -r-> o  (src[:line], by, sure)` and a count, or with `--json` one canonical claim line each. Reads only; needs a saved index. No MCP tool yet (`explore`, GF.4).

`anthorum graph export <vault> [--format mermaid|graphml] [--about <id>] [--depth 1|2] [--unsure] [--out <file>]` writes the same claims as a Mermaid flowchart or GraphML: extracted solid, inferred dashed, ambiguous and held only with `--unsure` ([exports](graph-format.md#exports-gf6)). `--about` resolves like `explore`.

`anthorum explore <vault> <what> [--depth 1|2] [--relation r] [--budget n]` (or `--to <other>`, `--near`) is the MCP `explore` tool as plain text. Example on a vault holding the map of this repository (shortened):

```text
$ anthorum explore <vault> buildRepoMap --budget 600
Map of anthorum/anthorum at 60eb4bb, as of 2026-12-21
Ids below are inside anthorum/anthorum:
packages/anthorum_core/lib/src/repo_map.dart#buildRepoMap  declaration
function buildRepoMap - packages/anthorum_core/lib/src/repo_map.dart:756
calls
- packages/anthorum_core/lib/src/repo_map.dart#RepoMap  line 264
- packages/anthorum_core/lib/src/repo_map.dart#dartCallSites  line 2132
... 6 more (ask with relation=calls)
called by
- packages/anthorum_core/test/graph/repo_map_test.dart#main  line 11  (inferred: by name through an import)
... 7 more (ask with relation=calls)
declared in
- packages/anthorum_core/lib/src/repo_map.dart
27 claims around this node, 14 shown
```

### `upsert_record`

Arguments: `kind`, `id`, `title`, `properties`, and `owner` are required. `body` is optional: a new record without it has no text, and an update without it keeps the text of the page. The record path is `notes/records/<kind>/<id>.typ`.

A worker (a bot that owns records and reads decisions from the outbox) follows [modules/WORKERS.md](modules/WORKERS.md).

The tool creates the record when the path does not exist. To update a record, its `owner` property must equal the supplied `owner`; user notes are never updated. Existing properties not sent in `properties` are kept, sent keys replace their old values, and a sent body replaces the whole text. Tags, other names, project, date and fields the tool does not know stay as the user wrote them.

`kind` and `id` must each be 1–80 lowercase letters, digits, dots, underscores, or hyphens, beginning with a lowercase letter or digit. `title` and `owner` must be non-empty and contain no control characters. Property names must start with a lowercase letter and contain at most 64 lowercase letters, digits, or underscores. Property values must be strings or lists of strings without control characters. `body` must be a string without NUL. The id must not already belong to another scanned note. Each successful write adds a row (`created-record` or `updated-record`) to `_system/decisions/mcp.jsonl`, in the form of the other tools.

The written file starts with `#import "/_system/anthorum.typ" as anthorum`, then the note header, then the body, so it compiles on its own. The body is plain text: Typst markup characters are escaped, but a line starting with `=`, `-` or `+` stays a heading or list item, so `== Source` on its own line becomes a heading. Records written before the import fix (W69.5) get the import on their next update.

A bot that syncs its history writes one record per item. The Amadora news bot's first sync writes about 800 `news-item` records into `notes/records/news-item/`.

Example call:

```json
{
  "jsonrpc": "2.0",
  "id": 1,
  "method": "tools/call",
  "params": {
    "name": "upsert_record",
    "arguments": {
      "kind": "news-item",
      "id": "example-news-2026-12-07",
      "title": "Example news item",
      "owner": "news-bot",
      "properties": {
        "source": "Example News",
        "status": "draft",
        "reason": "Relevant to the project",
        "note": "A short editorial note",
        "drafted_at": "2026-12-07T10:00:00Z",
        "decided_at": "2026-12-07T10:05:00Z"
      },
      "body": "Draft summary of the news item."
    }
  }
}
```

Search checks `.typ` files recursively in `daily/`, `notes/`, `projects/`,
`articles/`, `screenshots/`, and `ext/`. `get_note` reports an error when no
note has the requested ID or when more than one note has that ID. Tool errors
are returned as MCP results with `isError: true`.

Backlinks, tasks, and incoming notes use the vault scanner’s source-based fallback, without Typst inspection; metadata generated only by Typst evaluation may be absent. `incoming_list` uses the app's attention rules, including legacy screenshot, idea, and audio defaults. It does not include the app's separate suggestion, audio proposal, OCR, booking, or repair cards. The daily note must already exist with matching note metadata. `daily_append` and `add_task` reject control characters and non-note targets, and each writes one decision to `_system/decisions/mcp.jsonl`. Note and ledger writes are separate; a ledger I/O failure after the note write is reported as an error and requires checking the note before retrying. Without `refresh`, `health_report` lists the cards of the last look.

`propose_mention` never edits the note. It preserves existing suggestions and refuses stale or invalid sidecars; the Incoming queue currently supports suggestions for daily notes. The app resolves suggestions using its normal rules, including automatic linking of confident matches when leaving a daily note. A ledger failure after the sidecar write is reported as an error; check the sidecar before retrying. The enrichment worker may subsequently replace the sidecar.

## Claude Code

Register the server for your user from any directory. Replace the checkout and
vault paths with absolute local paths:

```sh
claude mcp add --transport stdio --scope user anthorum -- \
  dart run /absolute/path/to/anthorum/packages/anthorum_core/bin/anthorum.dart \
  mcp /absolute/path/to/vault
```

Alternatively, add the following to a project-root `.mcp.json` to share the
configuration with that project. Project-scoped MCP servers require approval
the first time Claude Code uses them.

```json
{
  "mcpServers": {
    "anthorum": {
      "type": "stdio",
      "command": "dart",
      "args": [
        "run",
        "/absolute/path/to/anthorum/packages/anthorum_core/bin/anthorum.dart",
        "mcp",
        "/absolute/path/to/vault"
      ]
    }
  }
}
```

Use `claude mcp list` to check the connection, or `/mcp` inside Claude Code to
inspect the server and its tools.

## Hermes Agent

Add the server under `mcp_servers` in `~/.hermes/config.yaml`. Replace the
paths with absolute local paths:

```yaml
mcp_servers:
  anthorum:
    command: dart
    args:
      - run
      - /absolute/path/to/anthorum/packages/anthorum_core/bin/anthorum.dart
      - mcp
      - /absolute/path/to/vault
```

Hermes starts local stdio servers as subprocesses. Start a new Hermes session
or reload its MCP connections after editing the config, then check its startup
status for the Anthorum server and its tools.

## References

- [Claude Code MCP setup](https://code.claude.com/docs/en/mcp)
- [Hermes Agent MCP setup](https://github.com/NousResearch/hermes-agent/blob/main/website/docs/user-guide/features/mcp.md)
