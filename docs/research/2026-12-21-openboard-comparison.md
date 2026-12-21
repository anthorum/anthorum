# OpenBoard vs our board (2026-12-21)

[igorsyrbu/openboard](https://github.com/igorsyrbu/openboard) (MIT, Rust core with native Mac, Windows and Linux apps, read at its 21 Dec 2026 README) is a small Kanban app for one person. It got attention for its size (2.2-5.9 MB app, about 30-70 MB memory when idle) and for letting AI agents use the board through a CLI and an MCP server, with a "claim" so two agents never take the same card. No accounts, no cloud.

| | OpenBoard | Our board |
|---|---|---|
| Where data lives | one SQLite file per machine, JSON export | plain Typst notes in the vault (`#task(...)` calls), board layout in `boards/<id>.board.json`, synced by Nextcloud and P2P |
| Devices | one machine (Windows store not shared with WSL) | phone, Mac, Linux, Windows, one vault |
| GitHub | none (local commit IDs only) | issues two-way (GB.1), repo map per project note |
| Views | Kanban, List | Kanban, List/table, Gantt, sequence, whiteboard |
| Agents | CLI + MCP: list, add, edit, move, archive, **claim** | MCP `list_tasks`, `add_task`; no move, no claim |
| Change history per card | yes, every field, old -> new, time | no (MCP writes go to `_system/decisions/mcp.jsonl` only) |
| ⌘K | search every project, settings and every command | no command palette |
| Commits on a card | commit ID on a task, hash and time from a local git tree | no |

Not worth taking: SQLite as the store (breaks plain files and sync), one-machine design.

## Rethink: how each idea fits plain files and GitHub sync

OpenBoard can lock a row in one database. We can't: the same task note can change on two devices that are offline, and the files meet later. Each idea has to survive that.

### OB.1 Agents claim a card

- **Where:** the task's own fields. A claim is an assignee with a lease: `assignees: ("agent:claude",)` plus `properties: (claimed-at: "2026-12-21T19:30Z", lease: "2h")`. No new format; people and agents use the same field.
- **Who decides when two claim at once:** on one device, the MCP `claim_task` tool reads and writes in one step and fails if a live claim exists. Across devices, sync can bring two claims together; the rule is "earliest `claimed-at` wins", and the loser's agent sees it on its next read and lets go. For a GitHub-linked board, GitHub is the referee: the claim also sets the issue assignee (or the `doing` label), and a card already assigned on GitHub can't be claimed.
- **Dead agents:** the lease ends on its own (suggested 2 h, renewed by every write the agent makes), so a crashed run never holds a card for ever.
- **On the card:** a small agent badge, as on OpenBoard.
- **Needs:** MCP `claim_task`, `release_task`, `move_task` (today MCP can only add tasks), and the CLI equivalents.

### OB.2 Change history on each card

- **Not in the task itself:** writing history into the note would make every move a big edit and a sync conflict.
- **Append-only log per device:** `_system/history/<device-id>.jsonl`, one line per change (task id, field, old, new, who: person/agent/device, time). One file per device means two devices never write the same file, so sync can't conflict. The card's History tab merges all files by time.
- **Same ledger idea as** `_system/decisions/mcp.jsonl`; MCP writes and app writes both land there. GitHub moves come in as lines with `who: github`.
- **Size:** compact old lines yearly (keep the first and last change per field).

### OB.3 ⌘K for every action

- **Whole app, not only the board:** one command palette (⌘K / Ctrl K on desktop) that searches notes and tasks and runs any action (new task, move card, open board, switch vault, sync now).
- **Fits the minimal-app rule:** actions can leave toolbars and live in the palette, so content dominates the screen. Every built-in extension registers its own commands, so a pack that is switched off adds nothing.
- **Phones:** the same list behind the search field; no shortcut.
- **Needs:** a FigCraft frame (light and dark) and a screen test, as for any new screen.

### OB.4 Commits on a card

- **GitHub-linked boards first:** GitHub already links commits to issues ("Fixes #12", cross-references). The board reads the issue timeline and shows the commits on the card (short hash, time, link). Nothing to type, and it works on the phone, where there is no local git tree.
- **Other tasks:** an optional `commit:` property (short hash), resolved through the project note's `github:` repo. A local working tree is only an optional desktop shortcut.
- **Repo map link:** the commit's changed files can open in the project's repo map.

## Questions for the owner (suggested answers)

1. Claims: one field for people and agents (assignees + lease)? Suggested: yes.
2. Lease length? Suggested: 2 hours, renewed by each agent write.
3. History: record people's edits too, or only agents'? Suggested: both.
4. ⌘K: whole app, or the board only first? Suggested: whole app on desktop, board actions first.
5. Commits: from GitHub issues only, or also a commit ID typed on any task? Suggested: GitHub first, typed ID later.
6. Which goes first when this leaves Later? Suggested: OB.1 claims, because the agent fleet (persona runs, Qwen 4 jobs, Claude threads) already works on the same tasks.

Owner 2026-12-21: add to the plan as later items; "may need rethink". 19:22: no work now, plan with reference only; when it comes up, first compare analogs and alternatives with what the app can do by then (OB.5). The rethink above is a first draft for that. Items: `docs/plans/activity-plan.md` section "OpenBoard ideas (OB)".
