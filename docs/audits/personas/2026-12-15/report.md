# Persona fleet, first run (layer 1) — 2026-12-15

Run: `PERSONA_REPORT=docs/audits/personas/2026-12-15 flutter test test/personas/persona_screens_test.dart`
on `main` + PT.1/PT.2 (Flutter 3.50.0, Linux). Screens walked per persona:
Today, Journal, Library and each of its tabs, More, Settings. Raw findings:
`findings-<persona>.json`. Professor (macOS, 1280 dp) is not in layer 1 yet:
the harness walks the phone shell only.

Every finding below is in the persona's `known_findings` ratchet: CI stays
green and fails on any new one.

| ID | Persona(s) | Finding | Lens | Sev | Next |
|---|---|---|---|---|---|
| P-001 | mama, student_light | Library shows 7 tabs (budget 4 / 5) | UX-HICK, DS-BUDGET | 3 | CX.3 gates tabs per extension; re-run removes the ratchet line |
| P-002 | mama, student_light | More sheet shows 11 entries (budget 6 / 8) | UX-HICK, DS-BUDGET | 2 | CX.3 |
| P-003 | mama | "New entity" in More | PW-WORD, H2 | 2 | rename to "New person or place" in a family vault |
| P-004 | mama, student_light | Settings row "Problems, index, import" | PW-WORD, H2 | 2 | move under an Advanced group (CX.3) |
| P-005 | mama | Settings row "Sync and storage" | PW-WORD | 1 | keep; "sync" is acceptable once she has a second device. Kept as a finding to decide, not to fix |
| P-006 | all phones | Library › Audio: the Record / Import file row overflows at 393 dp (63 px) and 360 dp at 1.5x (191 px) | VD-RESP, DS-ROWS | 2 | confirm on the P30 (test font is wider than real text); the row is also a stacked control row under the search toolbar (DS-ROWS): move Record into the toolbar's end, Import into its menu |
| P-007 | mama | Library › Tasks: a row overflows by 18 px at 360 dp, 1.5x text | VD-RESP, A11Y-SCALE | 2 | confirm on the P30 at 150% font |
| P-008 | mama | Library › Calendar: 62 tap targets under 48 dp at 1.5x text (day cells) | A11Y-TARGET, UX-FITTS | 2 | cells keep 48 dp height at large text or the month switches to an agenda list |

What passed: labelled tap targets and WCAG text contrast on every screen for
all three phone personas, light and dark; no tap-target issue outside the
calendar; no overflow on Today, Journal, More or Settings at 1.5x.

Not covered yet: journeys (PT.3), device runs (PT.5), Codex lenses (PT.5),
desktop shell (professor).
