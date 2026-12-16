# Anthorum MCP server

Anthorum exposes a local Model Context Protocol (MCP) server over
standard input and output. It lets an MCP client search note source text and
read a note by its Anthorum ID, edit an existing note (append, or replace a section), list its backlinks and tasks, append text to an existing daily note, add tasks to notes, upsert an owned record, and read or refresh the vault health report. It does not open a network listener. Refreshing a health report writes report and scan cursor files under `_system/health/`.

## Requirements and launch command

The server requires a valid Anthorum vault (including
`.tylog/settings.json`). From a checkout of this repository, launch it with:

```sh
dart run /absolute/path/to/TypstSeq/packages/tylog_core/bin/tylog.dart \
  mcp /absolute/path/to/vault
```

Replace both paths with local absolute paths. The MCP client starts this
process and exchanges newline-delimited JSON-RPC messages over stdin/stdout;
do not add logging or other output to stdout when running the server. The
process exits when its input closes. A missing or invalid vault marker causes
startup to fail.

## Install without the repo

On Apple Silicon, download `anthorum-cli-macos-arm64.tar.gz` and its `.sha256`
file from [GitHub Releases](https://github.com/berlogabob/TypstSeq/releases).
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
    "tylog": {
      "command": "/Users/YOU/.local/share/anthorum-cli/anthorum",
      "args": ["mcp", "/absolute/path/to/vault"]
    }
  }
}
```

## Work log

On `initialize` the server sends `instructions` (MCP 2025-03-26): every
connected agent is asked to call `save_conversation` with mode `summary` when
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
anthorum session-log <vault> --repo <dir> --transcript <file.jsonl> --project-title TyLog
```

which saves an entry listing the commits made on `HEAD` since the session
started (at most eight), their `Decision:` trailers and the pull request links
the agent wrote. Lines that mention family words are left out. The hook finds
the vault in `$TYLOG_VAULT_DIR`, `~/Nextcloud/TyLogVault`, a Nextcloud folder
in `~/Library/CloudStorage` or `~/Documents/TyLogVault`, and the CLI in
`$TYLOG_BIN`, `tylog` on `PATH` or `~/.local/bin/tylog` (falling back to
`dart run` on this checkout). `$TYLOG_PROJECT` sets the project note ID.
The entry keeps the transcript path and the PR links as properties. When the
agent did log the session, the hook adds the transcript path and any missing PR
links to the notes its `save_conversation` calls wrote instead.
Without a vault (for example a cloud session) it does nothing.

## Available tools

| Tool | Required argument | Result |
| --- | --- | --- |
| `search` | `query`: non-empty string | Case-insensitive search of note source text. Returns up to 50 matches sorted by vault-relative path; each match contains `id`, `title`, and `path`. |
| `get_note` | `id`: non-empty string | Returns the complete source of the note with that Anthorum ID. |
| `backlinks` | `id`: non-empty string | Returns linking notes as JSON objects with `id`, `title`, and `path`. The target ID must be unique. |
| `list_tasks` | None | Returns tasks as JSON objects, including their note paths, statuses, and dates. |
| `add_task` | `id`: unique note ID; `text`: non-empty single-line string | Adds a task above the generated entities block in an existing note, and records a decision. Returns the note path and new task ID. |
| `edit_note` | `id`: unique note ID; `mode`: `append` or `replace_section`; `text`: Markdown; `heading` (for `replace_section`) | Appends text at the end of the note, or replaces the body of the section with that heading (text matched case-insensitively, up to the next heading of the same or higher level; added at the end when missing). Always above the generated entities block; the note header can't change. Records a decision. Returns `path` and `id`. |
| `daily_append` | `date`: YYYY-MM-DD; `text`: non-empty single-line string | Appends literal text above the generated entities block in the existing canonical daily note, and records a decision. Returns the note path. |
| `incoming_list` | None | Returns vault notes with new attention, sorted by path, with `id`, `title`, `path`, `kind`, and `date` (which may be null). |
| `propose_mention` | `id`: unique daily note ID; `surface`: non-empty single-line text; `type`: person, place, organization, project, or event; `line`: 1-based line number | Queues a mention present on that line in the Incoming suggestions sidecar and records a decision. Returns the note and proposal paths. |
| `repo_map` | None; optional `repo` (`owner/name` or a GitHub URL), `area`, `budget` (200-40000 characters, default 6000) | Without `repo`, lists repositories mapped in the app (`_system/derived/repo-map@1/`). With `repo`, a plain overview: what changed since the previous pin (when there was one), areas and what each imports, the most imported files with their declarations, outside packages. With `area`, that area's files and declarations. |
| `recall` | None; optional `query`, `repo` (`owner/name`), `budget` (500-40000 characters, default 6000) | Agent memory, read only (ADR 0009): decisions the user accepted that match every query word, with reason and each citation labelled `same` (cited source byte-identical to when it was decided), `changed` (re-check against the code), `missing` (file, declaration or note gone) or `unchecked` (no map); then how many wait for a decision, the repository's decision records (`docs/adr`, `docs/decisions`) from its map, matching notes, and the repo map overview for `repo`. `remember` is off during the pilot. |
| `short_commands` | None | Returns the extensions' short commands (ADR 0005) as JSON objects with `name`, `help`, `writes`, optional `example`, and `extension`. Built-ins plus installed packs. To use one, write its `writes` text into a line, for example with `daily_append`. |
| `health_report` | Optional `refresh`: boolean | Returns the latest dated report from `_system/health/` as JSON. Set `refresh` to `true` to scan the vault and generate a fresh report. |

### Agent memory decisions

A decision is an owned record of kind `fact` (ADR 0009): `statement`, `reason`, `cites`, `cite_shas` (content hash of each cited file), `source`, `agent`, `recorded_at`. Only the user writes and decides them; each decision is a row in `_system/decisions/facts.jsonl` with the sha256 of the exact text and citations, so an edit takes the record out of memory until it is decided again. `upsert_record` refuses `kind: fact`.

```bash
anthorum facts <vault> add "Retries stay at 3" --reason "The server rate-limits" \
  --cite berlogabob/TypstSeq:lib/sync/retry.dart#retries --cite note:<id>
anthorum facts <vault> --status all           # proposed, edited, accepted, retracted, superseded
anthorum facts <vault> accept|retract|supersede <fact-id>
anthorum recall <vault> retries --repo berlogabob/TypstSeq
```

The server's `initialize` instructions ask agents to call `recall` before working on a repository.

### `upsert_record`

Arguments: `kind`, `id`, `title`, `properties`, and `owner` are required. `body` is optional and defaults to an empty string. The record path is `notes/records/<kind>/<id>.typ`.

A worker (a bot that owns records and reads decisions from the outbox) follows [modules/WORKERS.md](modules/WORKERS.md).

The tool creates the record when the path does not exist. To update a record, its `owner` property must equal the supplied `owner`; user notes are never updated. Existing properties not sent in `properties` are kept, sent keys replace their old values, and the body is replaced.

`kind` and `id` must each be 1–80 lowercase letters, digits, dots, underscores, or hyphens, beginning with a lowercase letter or digit. `title` and `owner` must be non-empty and contain no control characters. Property names must start with a lowercase letter and contain at most 64 lowercase letters, digits, or underscores. Property values must be strings or lists of strings without control characters. `body` must be a string without NUL. The id must not already belong to another scanned note. Each successful write adds a create or update line to `_system/decisions/mcp.jsonl`.

The written file starts with `#import "/_system/tylog.typ" as tylog`, then the note header, then the body, so it compiles on its own. The body is plain text: Typst markup characters are escaped, but a line starting with `=`, `-` or `+` stays a heading or list item, so `== Source` on its own line becomes a heading. Records written before the import fix (W69.5) get the import on their next update.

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

Backlinks, tasks, and incoming notes use the vault scanner’s source-based fallback, without Typst inspection; metadata generated only by Typst evaluation may be absent. `incoming_list` uses the app's attention rules, including legacy screenshot, idea, and audio defaults. It does not include the app's separate suggestion, audio proposal, OCR, booking, or health review queues. The daily note must already exist with matching note metadata. `daily_append` and `add_task` reject control characters and non-note targets, and each writes one decision to `_system/decisions/mcp.jsonl`. Note and ledger writes are separate; a ledger I/O failure after the note write is reported as an error and requires checking the note before retrying. Without `refresh`, health reports may be stale.

`propose_mention` never edits the note. It preserves existing suggestions and refuses stale or invalid sidecars; the Incoming queue currently supports suggestions for daily notes. The app resolves suggestions using its normal rules, including automatic linking of confident matches when leaving a daily note. A ledger failure after the sidecar write is reported as an error; check the sidecar before retrying. The enrichment worker may subsequently replace the sidecar.

## Claude Code

Register the server for your user from any directory. Replace the checkout and
vault paths with absolute local paths:

```sh
claude mcp add --transport stdio --scope user tylog -- \
  dart run /absolute/path/to/TypstSeq/packages/tylog_core/bin/tylog.dart \
  mcp /absolute/path/to/vault
```

Alternatively, add the following to a project-root `.mcp.json` to share the
configuration with that project. Project-scoped MCP servers require approval
the first time Claude Code uses them.

```json
{
  "mcpServers": {
    "tylog": {
      "type": "stdio",
      "command": "dart",
      "args": [
        "run",
        "/absolute/path/to/TypstSeq/packages/tylog_core/bin/tylog.dart",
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
  tylog:
    command: dart
    args:
      - run
      - /absolute/path/to/TypstSeq/packages/tylog_core/bin/tylog.dart
      - mcp
      - /absolute/path/to/vault
```

Hermes starts local stdio servers as subprocesses. Start a new Hermes session
or reload its MCP connections after editing the config, then check its startup
status for the Anthorum server and its tools.

## References

- [Claude Code MCP setup](https://code.claude.com/docs/en/mcp)
- [Hermes Agent MCP setup](https://github.com/NousResearch/hermes-agent/blob/main/website/docs/user-guide/features/mcp.md)
