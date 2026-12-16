# Persona fleet, P30 round 3 (journeys and dark theme) — 2026-12-15

Device: Huawei P30, 360 dp wide. Build: `.profiletest` 0.40.0+217, profile, from
f9cc9024 (includes CX.1-CX.8). Made-up seed vault only.

Eight journeys, each run once: 5 pass, 1 works but needs more taps than allowed, 2 fail.
Dark theme: 38 screenshots (19 screens at system font 1.0 and 1.5), eight Codex
reviewers (six designer lenses; personas mama and student_light). 17 raw findings,
merged to 7: severity 4: 0, 3: 0, 2: 6, 1: 1.
Severity scale: Nielsen 0-4. Reviewer findings are hypotheses for a person to confirm;
"confirmed" below means measured on the phone or read in the code.

## Journeys

Taps are counted from app start. Time includes about 2 s for each screen read, so it is
an upper bound, not the app's speed.

| Persona | Journey | Result | Taps | Pass criterion | Time | Failing step and why |
|---|---|---|---|---|---|---|
| mama (font 1.5, light) | write_today | pass | 2 | saved, no tech word on the way | 15 s | |
| mama | write_today, find it again | pass | 3, of which 2 from Library | 2 or fewer from Library | 18 s | |
| mama | read_article | **fail** | 1 | article in 2 taps from Library, text size visible | 17 s | Library has no Articles tab with only Family tree on (J-003) |
| mama | family_relative | **works, misses the criterion** | 6 with writing the line | tree in 2 taps from Library or Today | 30 s | The line is saved and the tree opens, but the shortest way to the tree is 3 taps from Library: person, More, Family tree (F-004) |
| student_light (font 1.0, dark) | class_note | pass, photo not tried | 1 | capture in 1 tap from cold start | 12 s | |
| student_light | deadline | **fail** | 3 | task under its date, no syntax | 25 s | Library > Tasks stays empty: "Essay on Bauhaus due tomorrow" is saved as plain text (J-001) |
| student_light | last_week | pass | 2 | 3 or fewer | 12 s | |
| student_full (font 1.0, light) | export | pass | 5 | PDF without Typst, share sheet opens | 23 s | |

"Pass" for export rests on the screenshot and the front activity: uiautomator cannot
read Android's share sheet.

## Journey findings

| ID | Persona | Screen | Sev | Finding | Recommendation |
|---|---|---|---|---|---|
| J-001 | student_light | Today, Library > Tasks | 3 | A line with "due tomorrow" never becomes a task and nothing offers to make it one (confirmed). Task is in Add to note, below the fold | Offer "Make it a task, due tomorrow" when a line has a due date |
| J-002 | student_light | Library > Tasks | 3 | New opens "New page" on the Tasks tab, not a new task (confirmed in `home_panes.dart`) | New on Tasks makes a task with a date field |
| J-003 | mama | Library, Search | 3 | With Research off her saved article has no tab in Library. It still opens through Search > Articles, so the content is there but hidden (confirmed) | Show Articles when the vault holds articles, or move the reading part of Articles to the core |
| J-004 | mama | Search | 2 | Search opened from Notes searches Notes only: "winter" says "No matches" while Articles holds a hit (confirmed) | When the tab is empty, show "1 in Articles" |
| J-005 | code check | More > Vaults | 2 | Disconnect leaves the vault's index database, which holds at least its page ids, in app storage. The dialog does not say so (confirmed) | Delete the database on Disconnect; it can be rebuilt |
| J-006 | mama | Search | 1 | A text hit shows only the date and "text, 1 hit", not the line | Show the matching line |
| J-007 | mama | Library > Boards | 1 | Opening a family tree adds a board named after the person, shown as "0 tasks · 0 issues · 0 children" (confirmed) | Hide family boards from Boards, or label them Family tree |

## Dark theme findings

Only D-001 comes from dark colours. The other six are layout problems that the light
run did not list. Text contrast where measured is fine (7.3:1 or more).

| ID | Persona / lens | Screen | Sev | Finding | Recommendation |
|---|---|---|---|---|---|
| D-001 | accessibility | Library > Tasks, Notes | 2 | Outlines of unselected chips are hard to see: 1.97:1 against the background, 3:1 wanted (confirmed). Family tree cards have the same problem: their fill is 1.08:1 | Stronger outline colour in dark; outline the cards |
| D-002 | mama, heuristics, ux-laws, visual-design, flows-states | Family tree | 2 | The title is cut to "I…" at 1.0 and is gone at 1.5, so nothing says whose tree it is (confirmed) | Move actions into a menu, keep the name |
| D-003 | mama, ux-laws, visual-design | Family tree | 2 | At 1.5 a card's description is cut and runs into the resize handle (confirmed) | Let the card grow with the text |
| D-004 | heuristics, ux-laws, visual-design | Journal | 2 | At 1.5 a task's text is larger than the text around it. Looks like F-008 on tasks; cause not checked | Fix with F-008 |
| D-005 | design-system | Library > Tasks | 2 | The project filter is a second control row under the chips | Fold into one toolbar |
| D-006 | heuristics | Library > Calendar | 2 | A day lists "Open journal 2026-12-15" and "2026-12-15" with the same icon; the difference is not clear | Show one row |
| D-007 | heuristics, visual-design | Today | 1 | Wrapped lines of a bullet start at the margin, not under the text | Hanging indent |

Dropped: one reviewer finding that repeats J-001. Known findings F-001 to F-026 were left
out; no reviewer reported one as worse in dark.

## Notes on the run

- Maestro cannot play these flows on the P30: its driver hung for 120 s on the second tap in
  3 of 3 full tries. `.maestro/personas/adb_run.py` plays the same files over adb and counts taps.
- `run.sh` wrote a relative output folder inside the persona folder; fixed.
- Three flow files had a wrong label and are corrected: mama 02 and 04, student_full 01.
- The seed vault had no settings file, so the app refused the folder; it also wrote its task as
  `- [ ]`, which is not a TyLog task. Both are fixed. student_light's journeys ran before
  the task fix.
- Not covered: professor (desktop), 393 dp width of the two students, adding a photo,
  student_full's reading and chapter journeys, dark Settings sub-pages.
