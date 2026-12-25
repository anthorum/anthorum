# 0012 - Agents can be limited to suggesting changes

- Status: accepted
- Date: 2026-12-25

## Context

Five MCP tools changed notes at once. A decision (ADR 0009) already waits for the user, but a paragraph written by an agent looked the same as one the user wrote.

## Decision

1. A vault can say that its agents only suggest: `_system/settings/agents.json`. The tools then write one file per change into `_system/proposals/`, and only the app or the command line, used by the person, writes it into the note.
2. It is off until the user turns it on. Workers and work logs that write on purpose would otherwise stop without a word.
3. The work log and named owners of records can be allowed to write directly.
4. A proposal holds the old and the new text of the changed place, not the whole note. It fits as long as that place is unchanged, also when the rest of the note was edited.
5. A setting that can't be read means "suggest".

## Consequences

- One file per proposal, so two devices never edit the same one.
- It limits the tools, not the computer: an agent with a shell can still edit files.
- Every new MCP tool that changes a note must go through `_NoteWrites` in `bin/mcp.dart`. The test in `agent_edits_test.dart` calls every write tool in this mode and compares all notes.
