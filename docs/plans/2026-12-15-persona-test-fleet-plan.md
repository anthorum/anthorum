# Persona test fleet (PT) — plan (2026-12-15)

Andre (13:26): "do we need to create testing roles-agent-bot (like for flowgroove?) to test user flow and go with different testing app behaviours?" Roles: mama, professor, lab technician, researcher, Andre, songwriter, logbooker, 1-3 students, plus a designer who audits the app against design systems, heuristics and principles. 13:28: reuse what FlowGroove has, maybe a fleet of these agents kept in sync as an audit framework, research first.

## 1. What FlowGroove already has (reused here)

| Piece | Where in FlowGroove | What it is | Reuse |
|---|---|---|---|
| Test roles doc | `docs/testing/live-jam-test-roles.md` | Table of roles (uses the app? in the band? account), one goal for every role, numbered steps with spec names, "Expect" lines, **"Mistakes to try (for the clumsy-user bot)"**, automated coverage list, findings from walking the roles | Persona file format below copies this shape |
| Role tests | `functions/test/*-live-jam-roles.test.js`, `test/widgets/live_roster_test.dart` | One deterministic test per role and rule | Same: one test file per persona |
| `/app-audit` skill | `~/.claude/skills/app-audit` (Mac, not in a repo) | adb crawl + flows + five Codex reviewers, one per dimension (`heuristics`, `ux-laws`, `visual-design`, `design-system`, `flows-states`), `merge.py`, `report.md` with ISO 9241-11 and HEART metrics | The designer auditor **is** this skill; TyLog already has its helpers in `tool/app_audit/` and seven Maestro flows in `.maestro/` |
| Reviewer dispatch | `audit/2026-11-13-1417/workers/dispatch.sh` | `codex exec -m gpt-6.1-terra --sandbox read-only` per dimension, screenshots attached, JSON findings with criterion, severity 0-4, evidence, screenshot, recommendation | Same dispatch, plus one "persona lens" worker per persona |

FlowGroove never got the "clumsy-user bot" itself: the roles were walked by hand and by fixed tests.

## 2. What the research says (short)

| Source | Finding that changes the design |
|---|---|
| [NN/g, Synthetic users](https://nngroup.com/articles/synthetic-users/) | Synthetic users give shallow, over-positive feedback and cannot produce behaviour data; use them for hypotheses, never as user research |
| [vizron, CEUR Vol-4249](https://ceur-ws.org/Vol-4249/paper5.pdf) | Persona-guided browser agents find usability issues, but **adding a persona barely changed the paths they took**: the "senior" persona complained about small text and still clicked the best option. Needs memory, prior knowledge and validation with real users |
| [Synthetic Cognitive Walkthrough, arXiv 2512.03568](https://arxiv.org/abs/2512.03568) | LLMs finish tasks more often and more optimally than humans and miss failure points unless explicitly prompted to look for them |
| [MLLMs for usability evaluation, arXiv 2508.16165](https://arxiv.org/pdf/2508.16165) | Heuristic severity within 0.83 levels of experts on average; walkthrough pass/fail only 51% agreement; good at visible problems (labels, visibility), weak at timing and interaction |
| [ECS, arXiv 2611.06922](https://arxiv.org/abs/2611.06922) | Screen coverage is the wrong metric; measure **coverage of the features users care about** (critical user journeys); main failures are statelessness and discoverability |
| [UXAgent, arXiv 2504.09407](https://arxiv.org/abs/2504.09407) | Agents are useful to rehearse a study before running it with people |

Conclusion: an LLM "playing mama" will not get lost the way mama does. What works is (a) **deterministic journeys** written from each persona's goals, run as tests, with the persona's real constraints applied (text size, phone width, which extensions are on), (b) **LLM reviewers with a persona lens and an explicit list of failure points to look for**, whose output is a list of hypotheses, and (c) a real person (mama, a student) for the top findings.

## 3. Design

### 3.1 A persona is data

One file per persona, `test/personas/<id>.yaml` (format checked by a test):

```yaml
id: mama
who: Retired, reads on a phone, writes short notes, keeps the family tree. No tech words.
purpose: family          # first-run purpose picker (CX.6): journal | family | research | lab | everything
extensions: [family_tree]  # CX.2 ids that are on; everything else must be invisible
device: {platform: android, width_dp: 360, text_scale: 1.5, theme: light}
surface_budget: {library_tabs: 4, more_entries: 6, settings_groups: 4}
journeys:
  - id: write_today
    goal: Write two lines about the day and find them tomorrow
    steps: [open app, Today, type, close, reopen, search a word]
    pass: [line saved in today's page, found by search in <= 2 taps, no dialog with a tech word]
mistakes:   # clumsy-user list, as in FlowGroove
  - presses Back in the middle of typing
  - taps a person's name expecting a phone call
words_to_avoid: [vault, index, Typst, sync conflict, frontmatter, MCP]
lens: >-
  Would a 70-year-old who reads with glasses understand every label on this screen?
```

### 3.2 Three layers

| Layer | Runs | What | Output |
|---|---|---|---|
| L1 Journeys | CI, every PR (`flutter test test/personas/`) | Widget tests: seed a temp vault for the persona's purpose, pump the real screens at the persona's text scale and width, walk each journey, assert `pass:`; plus Flutter's `androidTapTargetGuideline`, `textContrastGuideline`, `labeledTapTargetGuideline`; surface budget and `words_to_avoid` on every visited screen | Pass/fail; failures block merge |
| L2 Device | On demand, P30 `.profiletest` via the Mac (`.maestro/personas/<id>/*.yaml`) | Same journeys on the phone, cold start included, screenshots per step | `audit/<run>/` (gitignored: screenshots), timings |
| L3 Lenses | On demand, Codex on the Mac (Andre's rule: bulk work on Codex) | Five designer dimensions from `/app-audit` + accessibility (WCAG 2.2 AA) + TyLog design system (tokens, `ds` components, FigCraft frame drift) + one lens worker per persona, prompted with the persona's `lens`, `mistakes` and an explicit failure-point checklist | `docs/audits/personas/<date>/findings.json` + `report.md` (no screenshots, no vault text: public repo) |

Findings from L3 are labelled hypotheses. A finding becomes a task only after a fix-or-check decision; the top three per persona go to a real person when possible (mama, a student).

### 3.3 Designer auditor

Not a persona with journeys: a reviewer over every persona's screens. Checks:
- Nielsen's 10 heuristics, UX laws (Fitts, Hick, Jakob, Miller), visual design (type scale, spacing, hierarchy), flow states (empty, loading, error, offline);
- design system: only `ds` components and generated tokens (`tool/design_ratchet.dart`, `test/design/ratchet_test.dart` already enforce part), every visited screen has a FigCraft frame (`design/screen_inventory.json`), screen matches its frame (`test/design/screen_compare_test.dart`);
- accessibility: WCAG 2.2 AA (contrast, 48 dp targets, labels, text scale 2.0 without clipping, screen-reader order);
- Andre's own rules: content dominates, no stacked control rows, core stays simple (surface budget).

### 3.4 Fleet kept in sync across apps

The framework (persona schema, lens prompts, reviewer dispatch, merge, report template, metrics) is app-agnostic; each app keeps its personas, seed data and journey drivers. Andre chose (2026-12-15 13:32): start it in this repo under `tool/persona_audit/` with no TyLog imports, and move it to a shared repo when FlowGroove adopts it (FlowGroove's live-jam roles become its first persona files).

## 4. Personas

Wave 1 (recommended first, covers the core-vs-extensions plan's extremes):

| Persona | Purpose | Extensions on | Key journeys | Fails if |
|---|---|---|---|---|
| Mama | family | Family tree | write today; read an article; find a relative and add a note; share the tree | any lab/dev/AI entry visible; a tech word; a target < 48 dp; clipping at 1.5x text |
| Student (light) | journal | none | class notes per day; tasks with due dates; find last week's note | more than 2 taps to capture; empty states without a next step |
| Student (full) | research | Research, AI helpers | course project page; reading a PDF with highlights; references; export a report PDF | export needs Typst knowledge; citations break |
| Professor | research | Research | supervise: open a student's shared package, comment, send back; lecture notes; calendar | round-trip loses comments; share flow needs more than one screen |
| Designer auditor | all screens | all | reviewer over the others (3.3) | sev-3+ finding; screen without frame; token drift |

Wave 2: researcher (literature, graph, search across 10k notes), lab technician (OpenLabTwin loans, scan, out-now), logbooker (timestamped lines all day, offline, sync on return), Andre (everything on, developer tools, many vaults, sync across Mac, Windows, Linux, P30), songwriter (audio notes, lyrics pages, versions; later FlowGroove link), student mid-level.

## 5. Tasks

- [x] PT.0 FlowGroove reuse check, research, this plan
- [x] PT.1 persona schema + loader + `test/personas/persona_files_test.dart`; wave-1 persona files (mama, student_light, student_full, professor)
- [x] PT.2 L1 harness `test/personas/persona_screens_test.dart`: seeded vault per purpose, persona width/text/theme, tap target + label + contrast + overflow + words + budget per screen, `known_findings` ratchet; first run `docs/audits/personas/2026-12-15/report.md` (P-001..P-008). Phone shell only (professor's desktop shell later)
- [ ] PT.3 L1 journeys for mama, light student, professor (full student after CX.6 purpose picker)
- [x] PT.4 framework `tool/persona_audit/` (README, seven lenses, `dispatch.sh`; `tool/app_audit/merge.py` picks up any `findings-*.json`). Not run yet: needs the Mac (Codex)
- [ ] PT.3b fixes for P-001..P-008 (P-001, P-002, P-004 come with CX.3)
- [ ] PT.5 Maestro persona flows + first L2/L3 run on the P30 `.profiletest`; findings into `docs/audits/personas/<date>/`
- [ ] PT.6 wave 2 personas
- [ ] PT.7 extract `tool/persona_audit/` into a shared repo when FlowGroove adopts it
