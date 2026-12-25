# 0006 - Agents log their work through the MCP server, with a session-end fallback

- Status: accepted
- Date: 2026-12-13

## Context

The owner's thesis needs a work log: what was done, why, the decision and the pull request, per day and per project, in the TyLog vault and linked from the daily page. Until now this depended on each agent being told, or remembering, to call `save_conversation`. It also failed when the day's daily page did not exist yet: the note was saved but not linked.

## Decision

1. **The MCP server asks for the log.** Its `initialize` result carries `instructions` (MCP 2025-03-26) that tell every connected agent to save a short summary entry with `save_conversation` when it finishes work, with `date` and `project`, and without personal or family names.
2. **`save_conversation` creates a missing daily page**, byte-identical to the app's starter page (`emptyDailyTemplate`, moved to `tylog_core` so both use the same code), then adds the linked line.
3. **A Claude Code `SessionEnd` hook is the fallback** (`.claude/session-log.sh` → `tylog session-log`). When the transcript has no `save_conversation` call, it logs the session's commits on `HEAD`, their `Decision:` trailers and the PR links the agent wrote. It is best effort and never blocks the end of a session.

## Consequences

- Any MCP client that shows server instructions logs without a prompt; others still rely on their own instructions (AGENTS.md says it too).
- The fallback entry has no "why" beyond commit subjects and decision trailers; agents that log themselves write better entries.
- The hook only works where the vault is reachable (the owner's Mac or Studio PC). Cloud sessions have no vault, so they must log through a connected TyLog MCP or not at all.
- The family-word filter is a guard, not a guarantee: commit subjects should not name people.

## Update 2026-12-16

MCP 2026-07-28 removed `initialize`. The instructions now travel in the `server/discover` result (where the new spec puts them) and stay in the `initialize` result for older clients; they are shorter (713 bytes instead of 1,225). Agents without a connected server can log through the `tylog` agent skill and `tylog call <vault> save_conversation '<json>'` (docs/mcp.md).
