# 0007 - Search is part of Library, opened from the top bar

- Status: points 1 and 2 replaced by [0011](0011-journal-first-search-a-place.md) (2026-12-23); the rest accepted
- Date: 2026-12-13

## Context

The bottom bar had Today, Journal, Library, Search and More. Library browses the vault by shelf (Notes, Articles, Screenshots, Tasks, Calendar, Audio, Boards) and each shelf had its own filter field that also searched note text. Search found anything across all kinds by words or meaning, and its menu also held Problems. The owner could not tell the two apart.

Evidence weighed: in personal information, people mostly reach a known item step by step through familiar places and use keyword search in a minority of finds (Teevan et al., CHI 2004: 39%). Material 3 puts a search bar or a top-bar search icon on the screen it searches; a navigation destination for search is for apps whose main job is search. Obsidian mobile and Notion mobile (2026) have no Search tab. Spotify keeps Search and Your Library apart, but its Search tab also browses a catalogue, which TyLog's does not.

## Decision

1. The bottom bar (and rail) has four items: Today, Journal, Library, More. Destination numbers in the shell stay the same; `primary_nav.dart` maps them.
2. Search opens from the search icon in the top bar of Today, Journal and Library, and Library stays highlighted while it is open. Back returns to where it was opened.
3. Search results narrow by the Library shelves: Notes, Articles, Screenshots, Tasks and Audio chips at the end of the one control row.
4. The per-shelf filter field is no longer opened from the Library top bar: there is one full-text search.
5. Problems opens from More → Views.

## Consequences

- One fast search path (PR 92) instead of two; one less nav item.
- Search is one tap from the main pages but not from an open note's editor (the editor has its own find).
- The per-shelf filter code in `work_surface.dart` (`searchOpen`) is unreachable and can be removed in a follow-up.
