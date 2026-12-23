# 0011 - The Journal holds today, and Search is a place

- Status: accepted
- Date: 2026-12-23
- Replaces: points 1 and 2 of [0007](0007-search-is-part-of-library.md)

## Context

Two of the four main buttons, Today and Journal, showed the same day under the same title. Search was a magnifying glass in the top bar of some pages and missing on others.

## Decision

1. The bar (phone) and the rail (large window) have four places: Journal, Library, Search, More. The app opens on the Journal.
2. The Journal starts with today's page in the live editor, under the heading "Today · Tue 22 Dec". The older days follow, newest first, one row each: the arrow opens the day in place, the title opens it as a page. Rows and their files load while scrolling.
3. The destination numbers stay as they were (0, 2, 3, 4); 1, the old Journal, now means 0. `placeOf` in `lib/widgets/primary_nav.dart` maps them, with a test for each number.
4. Top bars over the main bar have no search icon. ⌘K on a Mac and Ctrl+K elsewhere open Search. A table keeps its own search icon: it searches that table.

## Consequences

- Today's page and the older days share one scroll view, so the editor grows with its text instead of scrolling by itself. The older days sit below it, so loading them cannot move the text being typed.
- A page of plain text over 32 KB still uses the editor that builds only the visible paragraphs, in the same scroll view.
- A day with a later date than today is not in the list; the calendar button opens it.
