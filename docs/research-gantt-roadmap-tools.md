# Gantt and roadmap tools: what Anthorum should copy (2026-12-20)

Why: the owner wants a Gantt view of the board data and a long-term roadmap the project can follow, after two weeks without a clear plan. This note compares how OpenProject, ClickUp and Linear (plus GitHub, Plane and Mermaid) do timelines, and picks what fits a local-first, plain-file app.

## Short answer

Copy the small core that all of them share: bars from a start and an end date, milestones as diamonds, dependency arrows, a today line, zoom by week/month/quarter, drag to move or stretch, and a tray of tasks with no dates. Copy Linear's split between a **roadmap** (projects as bars, a few milestones) and the **work** (tasks inside one project). Copy ClickUp's "move the followers too" and baselines later. Skip resource levelling, budgets, critical path and portfolio reports: they need a team and a server, and Anthorum is one person plus agents.

## Comparison

| | OpenProject | ClickUp | Linear | GitHub Projects | Mermaid `gantt` |
|---|---|---|---|---|---|
| Model | Work packages (phase, task, milestone) in a hierarchy | Tasks in Space / Folder / List; Gantt is one of many views | Initiatives > projects > issues; timeline shows projects | Issues with date fields; Roadmap layout | Text in a fence |
| Bars | Start to finish; parent bar spans its children (red clamp when a child is outside) | Start to due; parents roll up from subtasks | Project start to target date | Two date fields per item | `after` / dates in text |
| Milestones | Diamond, by type | Diamond, any task can be one | Diamond on the project bar | Iteration marks | `milestone` keyword |
| Dependencies | Precedes / follows; followers are pushed when a predecessor moves | Drawn by drag; "reschedule dependencies" moves the chain | Blocking relations, not drawn as a plan | None drawn | `after id` |
| Working days | Weekends shaded, drag snaps to working days | Optional | No | No | `excludes weekends` |
| Baseline | Yes (newer versions) | Yes: snapshot dates, see drift | No; uses project updates and health | No | No |
| Zoom | Days to years, auto fit | Day, week, month, quarter, year | Month, quarter, year | Month, quarter, year | Fixed |
| Licence / data | Open source (GPL), server, Postgres | Closed, cloud only | Closed, cloud only | Cloud | Plain text |
| Pros | Complete, open source, real scheduling | Fast to use, one data set many views, good drag | Clear levels, calm UI, projects small enough to finish | Lives next to the code | Plain text, already in 3 vault notes |
| Cons | Heavy, enterprise feel, PDF Gantt is a paid add-on | Feature sprawl, cloud lock-in, paid tiers for critical path | No task-level Gantt, cloud only | Weak planning, no dependencies | A chart, not editable |

## What fits Anthorum

1. **One data set, many views.** The Kanban board and the Gantt read the same `#tylog.task(...)` calls. `TaskRef` already has `scheduled` (start), `due` (end), `dependencies`, `status` and `clocked`, so no new format is needed.
2. **Two levels.** Roadmap = projects as bars with milestones (Linear). Project Gantt = that project's tasks (ClickUp/OpenProject). The same widget draws both.
3. **Text stays the master.** A drag writes `scheduled:` / `due:` back into the note (like the Kanban writes `status:`), with Undo.
4. **Unscheduled tray.** Tasks without dates sit in a strip; drag one onto the timeline to give it dates.
5. **Followers move, with Undo** (OpenProject, ClickUp). Done tasks never move.
6. **Baseline later.** A snapshot of dates kept as a vault file, shown as thin grey bars. Useful for the thesis (plan vs reality).
7. **Print.** A `gantt` shape in `tylog-diagram`, so a roadmap compiles into a PDF like boards and trees do.
8. **Mermaid stays import-only** (W64 Q16): a `gantt` fence can be converted to tasks later, never the other way.

Skipped on purpose: resource load, budgets, time-sheet reports, critical path, portfolio dashboards.

## Sources

- OpenProject Gantt user guide: https://www.openproject.org/docs/user-guide/gantt-chart/
- OpenProject planning features: https://openproject.org/collaboration-software-features/project-planning-scheduling
- ClickUp Gantt view help: https://help.clickup.com/hc/en-us/articles/6310249474967-Gantt-view
- ClickUp Gantt features: https://clickup.com/features/gantt-chart-view
- Linear roadmaps (now Initiatives): https://linear.app/docs/roadmaps
- Plane vs OpenProject: https://ossalt.com/guides/plane-vs-openproject-2026
