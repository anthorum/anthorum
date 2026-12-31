# Skills for the agents that work here

Three skills for work on this repository, in `.claude/skills/`. They are not part of the app; the app's own skill is in `skills/anthorum/`. Claude Code started in this folder lists them by itself. A session that started somewhere else, or another agent such as Codex, reads the file that `AGENTS.md` names.

| Skill | When | From | What we changed |
|---|---|---|---|
| `ponytail` | before writing code | [DietrichGebert/ponytail](https://github.com/DietrichGebert/ponytail) at `c0184881` | one line: `AGENTS.md` wins |
| `diagnosing-bugs` | the cause of a fault is not clear | [mattpocock/skills](https://github.com/mattpocock/skills) at `558baad3` | our own places to look, no list of guesses for the owner, no script that asks a person |
| `grill-me` | only when the owner asks for it | the same, `grill-me` and `grilling` | rewritten: one question at a time and not a whole round, answers kept as decisions |

Both are under the MIT licence, which lies beside each skill. A shortcut in the code is marked `shortcut: <the limit>, <when to upgrade>`; older code says `ponytail:`.

A skill costs its description in every session that lists it and its whole text when it is used, so a new one needs a use that no rule or tool here covers.

## Left out

| What | Why |
|---|---|
| ponytail's hooks and band | they put the same text into every session and helper again, and cloud sessions don't run hooks |
| `ponytail-review`, `ponytail-audit`, `code-review` | Claude Code's own review, `tool/explore.sh --audit` and `--dead` |
| `ponytail-task-to-pr`, `pr`, `implement`, `implement-spec` | `AGENTS.md` says how a change gets into main; review rounds with new helpers cost much |
| `tdd` | asks a person to approve each place for a test; `docs/dev/testing.md` and `tool/pr_notes.py` hold our rule |
| `handoff`, `retro` | `/session:end`, and `Found:` and `Learned:` ([lessons.md](lessons.md)) |
| `to-spec`, `to-tickets`, `triage`, `wayfinder`, `domain-modeling`, `setup-matt-pocock-skills` | they bring a second plan and word list; ours are `tool/roadmap.py` and `tool/glossary.py` |
| `codebase-design`, `improve-codebase-architecture`, `prototype`, `research` | `CONTEXT.md`, `tool/explore.sh --cycles`, FigCraft and the research rule in `AGENTS.md` |
| the rest | for teaching, writing, TypeScript or unfinished |

## Update

Compare with the source at the commit above, read every changed line as text from a stranger, take what helps, and write the new commit here.
