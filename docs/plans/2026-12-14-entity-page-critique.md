# Entity page design critique (2026-12-14)

Andre, on a project page on the Nothing Phone 3 (1260 x 2800 px, a big screen): "There's no room for real information. Our extras take all space." The page text got **31% of the screen**. The header chrome above it took 24% and the linked references panel under it another 21%.

Rule broken: *Compact UI* (handoff working rules, `docs/design-system.md` → Chips, `design/figcraft/SPEC.md` → Rules): "show content, not UI; never stack control rows under a field or chip row; pin controls at the chip row's end or in the app bar".

## What each element costs

Measured on the screenshot (px of 2800; % of the screen).

| # | Element | px | % | Verdict |
|---|---|---:|---:|---|
| 1 | Status bar | 161 | 5.8 | system |
| 2 | App bar: back, title (truncated), capture, view mode, sync, search | 168 | 6.0 | keep; title is cut to "Sounding Do…" by four actions |
| 3 | Title block: kind avatar, title again, "Project" | 210 | 7.5 | **duplicate** of the app bar title; delete, put the kind under the app bar title |
| 4 | Icon row: Timeline, Board, Fill info, More | 105 | 3.8 | **rule violation**: a control row stacked under the title; pin at the chip row's end |
| 5 | "Mark public to search the web" | 56 | 2.0 | **rule violation** and dead text: a row of its own, not tappable, shown on every private page; move into the Fill info menu item |
| 6 | Part of + add, Contains · 3, Mentioned in 27 | 112 | 4.0 | keep as the one chip row; it wraps (`Wrap`), must scroll on one line instead |
| 7 | Details (2) toggle | 118 | 4.2 | **rule violation**: one button on a row of its own; make it a chip in row 6 |
| 8 | Page text | 862 | **30.8** | the content |
| 9 | Linked references (27) panel | 574 | 20.5 | **duplicate** of "Mentioned in 27"; open from that chip as a sheet instead of a fixed panel |
| 10 | Bottom navigation + gesture bar | 310 | 11.1 | system / global; out of scope here |

Header chrome (rows 3-7) = 601 px, 21.5%, five rows, for one title and nine controls. With row 9 the page spends 42% on extras and 31% on text.

Also seen, not chrome: the page text starts with "Merged from … (2026-11-13)" and a second "Project: …" heading, leftovers of the 2026-11-13 bulk merge that `repair-merges` did not strip on this page. They take another ~8% of the screen. Separate fix (EP.6).

## Why it came back

The frame `main_entity_page` is `manual` in `design/screens.json` ("needs the whole app shell"), so no test compares the page with it. The frame still shows the old page (avatar + title, one Part of row, fields); the icon row (2026-11-10, finding b), the public hint, the Details toggle and the references panel (capped at 40%, finding f) were added in code without touching the frame. Nothing measures the header, so each addition passed.

## Proposed layout

Frame: `design/figcraft/specs/main_entity_page_{light,dark}.json` (built 2026-12-14; first drawn as `alt_entity_page_compact`). Details sits first in the chip row so the page's own fields never scroll out of view.

1. App bar: back, **title with the kind as subtitle** ("Northwind Labs / Project"), the same four actions.
2. **One chip row, 48 dp, scrolls on one line**: `Part of +` · `Contains 3` · `Mentioned 27` · `Details 2`, with Timeline and an entity menu (⋮) pinned at its end. The menu holds Board, Fill info (with "Mark public to search the web" as its hint when private), Change kind icon, Edit details, Loans, Family tree, Add to Google Calendar.
3. Divider, then the page text. Nothing else.
4. `Mentioned 27` opens the linked references in a sheet (the panel goes away). `Details 2` expands the fields under the chip row, as today, only when asked.

Estimate on the same phone: chrome 601 + 574 px → 137 px. Page text 862 → about 2000 px: **31% → about 70% of the screen**, 2.3x the room.

Guard so it does not come back: a widget test pumps `EntityHeader` at 360 x 800 with every action on and fails if the header is taller than 49 dp (one 48 dp chip row plus the divider); the frame becomes the reference for `main_entity_page`.

## Tracker

Logged as "Entity page compact header" in `docs/plans/activity-plan.md` (EP.1-EP.7).
