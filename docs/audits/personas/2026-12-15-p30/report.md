# Persona fleet, P30 run (layer 3 lenses) — 2026-12-15

Device: Huawei P30, 360 dp wide, light theme, system font 1.0 and 1.5.
Build: `.profiletest` 0.40.0+217, profile, from a6c273a6 (includes CX.1-CX.4).
41 screenshots, nine Codex reviewers (six designer lenses; personas mama,
student_light, student_full). 69 raw reviewer findings plus 2 from a code check
merged to 26: severity 4: 0, 3: 4, 2: 20, 1: 2.

Reviewers saw a made-up vault only. Screenshots from the real-vault copy were
used for the overflow check, stayed on the Mac and went to no reviewer.
Reviewer findings are hypotheses for a person to confirm; "confirmed" below
means measured on the phone or read in the code.

## Overflow leads from layer 1

| Lead | On the phone | Result |
|---|---|---|
| P-006 Library > Audio, Record / Import file row | One line at both sizes, nothing cut (118 + 141 dp at 1.0, 128 + 160 dp at 1.5). At 1.5 no room is left | No overflow. The stacked control row stays a finding (F-011) |
| P-007 Library > Tasks row at 1.5 | No row overflows, but the date chip cuts "Tomorrow" to "Tom…"; short dates fit | Partly confirmed (F-006) |
| P-008 Library > Calendar day cells | 44.3-44.7 dp at both sizes, 48 dp wanted | Confirmed, small; font size makes no difference (F-025) |

## Findings

| ID | Persona / lens | Screen | Sev | Finding | Recommendation |
|---|---|---|---|---|---|
| F-001 | accessibility, heuristics, ux-laws, student_light | Today | 3 | Task checkboxes in the page are 18-25 x 25 dp at 1.0 and 26 x 36 dp at 1.5 (confirmed) | 48 dp hit area, same visible size |
| F-002 | mama, visual-design, accessibility, heuristics, ux-laws | Family tree | 3 | Opens zoomed out with very small names; cards are 87 x 39 dp and do not grow with the system font (confirmed); relationship lines are 11-12 dp targets | Open at a readable scale around the person, follow the system font, larger targets |
| F-003 | mama, student_light, student_full, all visual lenses | Library > Notes, Search, Screenshots, Articles | 3 | The pinned view and sort buttons cover the filter chips; at 1.5 the Articles chip shows 1.7 dp (confirmed). The row scrolls, but nothing says so | Give chips their own width, show that the row scrolls |
| F-004 | mama | Library | 3 | No Family tree entry in Library or Today, even with the extension on; the only route seen is a person's page > More > Family tree | Entry within two taps while Family tree is on |
| F-005 | code check, accessibility | Today | 2 | A screen reader reads each inline link as "<name>, protected Typst" (confirmed) | Read name, kind, "link" |
| F-006 | mama, accessibility, heuristics, visual-design | Library > Tasks | 2 | At 1.5 the date chip cuts "Tomorrow" to "Tom…"; New also covers the last visible row until scrolled (confirmed) | Let the chip wrap or drop the empty icons first |
| F-007 | mama, accessibility, heuristics, ux-laws, visual-design, flows-states | Person page | 2 | Header row cuts "Part of" and "+ add", at 1.5 "+ add" is gone; the name in the title is shortened; Details is 34 dp high | Fold extra actions into More at narrow widths |
| F-008 | mama, accessibility, heuristics, visual-design | Today | 2 | At 1.5 an inline link is much larger than the text around it. Likely cause: the chip scales its text inside a `WidgetSpan`, which Flutter already scales | Scale once |
| F-009 | accessibility, ux-laws | Journal | 2 | Inline links 27 dp high, task buttons 40 dp (confirmed) | Larger hit areas |
| F-010 | design-system | Settings > Maintenance | 2 | Semantic search shows with AI helpers off (confirmed) | Gate it under `ai` |
| F-011 | design-system, heuristics | Library > Audio | 2 | Record / Import file is a second control row under the search field | Move into the toolbar |
| F-012 | design-system | Search | 2 | Save, filters and view toggle stack under the search field | Fold into one toolbar |
| F-013 | code check | Settings | 2 | The Extensions row says "None" with built-in extensions on; it counts only GitHub sources and the OpenLabTwin sign-in (confirmed) | Count the extensions that are on |
| F-014 | heuristics, ux-laws, mama, student_light | Settings > Maintenance | 2 | "Rebuild index", "Relink vault", "Migrate namespace titles" in one list of ten, several without an explanation | Plain words, an Advanced group |
| F-015 | heuristics | Today > Agenda | 2 | Flag, clock and repeat icons show on every task with no value | Show an icon only when it has a value |
| F-016 | heuristics, visual-design, flows-states | Article | 2 | Title cut to "Wint…" at 1.0 and "Wi…" at 1.5 | Move header actions into a menu or show the title in the page |
| F-017 | mama | Article | 2 | No text size control on the opened page; it exists only inside reading mode | Make the way to reading mode and larger text visible |
| F-018 | student_full | Library > Articles | 2 | The visible import offers Markdown only; no PDF import seen (other routes not walked) | Offer PDF there |
| F-019 | student_light | Today | 2 | No visible way to add a photo before editing starts | Show it in the capture flow |
| F-020 | mama, student_light | More | 2 | "Vaults", "New entity" | Plain words (P-003) |
| F-021 | mama, student_light | Settings | 2 | "Sync and storage", "Problems, index, import" | Plain words (P-004, P-005) |
| F-022 | flows-states | Library > Screenshots | 2 | Empty state says to import but has no import button | Add the button |
| F-023 | heuristics, flows-states | Library > Boards | 2 | With no boards the tab is blank: no text, no next step (confirmed; reviewers read it as a failed load) | Add an empty state |
| F-024 | visual-design | Library > Calendar | 2 | Blue and purple dots differ by colour only | Different shapes or a legend |
| F-025 | accessibility, ux-laws | Library > Calendar | 1 | Day cells about 44.5 dp | See P-008 |
| F-026 | design-system | Library > Articles | 1 | The Articles shelf has no FigCraft frame (confirmed in `design/screen_inventory.json`) | Add light and dark frames |

Dropped: one finding that the Extensions page lists extensions.

## Not covered

Dark theme (student_light's own setting), professor (desktop), 393 dp width of
the two students, Maestro journeys (the rest of PT.5), timing. student_light was
judged on screens with Family tree on.
`tool/app_audit/merge.py` still writes the app version and date of the
2026-12-10 run into `findings.json` and stops without a `flows-results.json`.
