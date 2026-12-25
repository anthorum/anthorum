# 0005 - Short commands write readable words; extensions declare their commands

- Status: accepted
- Date: 2026-12-11

## Context

TyLog has several ways to type an action into a line:

- Task commands in the editor's slash menu (`/todo`, `/doing`, `/done`, `/due`, `/repeat`, ...).
- Typed loan lines (`/loan out <item> to <person> [due <date>]`, `/loan return <item>`, ADR 0003). The pattern needs `/loan` at the start of the line and one item. Lines as the owner writes them (`- 17:38 student Petya 20262033 /loan esp32, ultrasonic sensor`) are not picked up, and `/loan` is not in the slash menu.
- Issue lines `@TyLog @fixit ...`: they become a board card, and "Send to GitHub" uses the project's `github:` property.
- Portuguese phrase tags `#pt`, `#pt-audio`, `#pt-ask`, `#pt-ask-audio` (`tool/phrase_notes.py`). They have no menu entry and no help.

The owner wants extension commands (OLT, PT, GitHub `/bug`, `/featurerequest`, `/done`) to be listed and documented, like MCP tools.

Other tools use the same conventions (checked 2026-12-11). In Notion and Logseq, `/` opens a menu and the slash is not kept in the text, `@` points to a person, page or date, and `#` is a tag. GitHub ("fixes #12") and Obsidian Tasks (📅 date) read plain readable text. VS Code (`contributes.commands`), Slack app manifests (command, description, usage hint) and MCP (`tools/list`) let an extension declare its commands as data, and the host shows them before any extension code runs.

## Decision

1. **`/` is a typing shortcut and `@`/`#` words are what's saved.** Picking a command from the slash menu writes the readable form the app already understands. For example, `/bug` writes `@<Project> @fixit ...` and `/featurerequest` writes `@<Project> @featurerequest ...` (a distinctive word, so ordinary lines with "feature" don't become issues). Notes stay plain Typst and readable on every device. Existing `@TyLog @fixit` lines need no change.
2. **Typed `/loan` lines keep working** as a fallback (ADR 0003). The menu entry fills in the item and the person.
3. **Extensions declare their commands as data**: name, one-line help, example, what the command writes, and which built-in action handles it (for example the OLT bridge or GitHub issues). Nothing in an extension executes; TyLog's built-in code does the work, behind the review card where it writes outside the vault. The same list feeds the slash menu, a Commands help page and the MCP server.

## Consequences

- One list of commands, with help, shared by the menu, the help page and AI agents.
- PT's tags become visible in the menu without changing how they are written.
- `/done` on an issue line writes `@done`, which marks the issue done. Closing it on GitHub is an explicit step (Close on GitHub in the line menu), done only while GitHub shows the issue open; board moves to GitHub stay manual as before.
- Work items: `docs/plans/activity-plan.md`, section "Short commands (SC)".
