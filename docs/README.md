# What is in this folder

Guides and references for users and contributors, and the tracker of planned work (`plans/activity-plan.md`).

Working records (plans, research, audits, wave briefs, handoffs, reports) are not kept here: this repository is public. The older ones moved to a private archive on 25 December 2026. When a code comment, a decision in `adr/` or the tracker names a file under `docs/` that isn't here, it names one of those records.

## For developers

| Guide | Read it for |
|---|---|
| [dev/packages.md](dev/packages.md) | What each package is for and how to call it |
| [dev/database.md](dev/database.md) | The SQLite tables, revisions, a new schema version |
| [dev/search-index.md](dev/search-index.md) | How notes are indexed and searched, the two version numbers |
| [parts.md](parts.md) | The parts of Anthorum and where they meet: packages, features, folders of a box. Drawn from the code |
| [dev/parts-check.md](dev/parts-check.md) | The daily reading of how the parts work together, and what to do with its issue |
| [dev/p2p.md](dev/p2p.md) | Sync between paired devices |
| [dev/tools.md](dev/tools.md) | Diagnostics, clean-up scripts, Mac jobs, Maestro, environment variables |
| [dev/testing.md](dev/testing.md), [dev/every-button.md](dev/every-button.md) | Tests |
| [dev/error-reports.md](dev/error-reports.md) | What a test version reports, what never, and how to read it |
| [dev/lessons.md](dev/lessons.md), [dev/roadmap-sync.md](dev/roadmap-sync.md) | How work logs itself, and how the plan syncs |
| [dev/skills.md](dev/skills.md) | The skills for the agents that work here, and where they come from |
| [modules/README.md](modules/README.md) | Packs, workers, boards and [Mermaid](modules/mermaid.md) |

`tool/public_files.py` checks in CI that no new record, email address or device address is added.
