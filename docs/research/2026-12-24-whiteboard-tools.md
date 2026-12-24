# Whiteboard tools: what people ask for, old Logseq, PureRef (2026-12-24)

Owner, 2026-12-24: plan and add a pen, aligning selected blocks, grouping, at least everything the old Logseq whiteboard had, and PureRef's features. Read from the public pages below; nothing was installed. No code was copied. This follows the comparison of the same day (ideas ID.33 to ID.35, now planned as WB).

## What people ask for

| Asked for | Where | We have | Task |
|---|---|---|---|
| Select several things, then move, copy, delete | tldraw basics (Logseq's canvas) | one card at a time | WB.3 |
| Undo and redo | every canvas tool | only after a delete | WB.3 |
| Align, distribute, same size | PureRef Organize, Obsidian plugins (Advanced Canvas, Canvas Enhance) | no | WB.1, WB.4 |
| Group with a visible box and a title; a thing moved in joins it | [Logseq: Better group](https://discuss.logseq.com/t/better-group-for-whiteboard/21254) | frames with a title; cards join only when made | WB.4, WB.7 |
| Pen that is good enough for handwriting: colour menu, a few saved pens, thicker lines, dashed lines, part of a stroke erased, the pen draws and the finger moves the board | [Logseq: Better pen support](https://discuss.logseq.com/t/better-pen-support-and-general-whiteboard-drawing-feedback/23821), [Make the whiteboard better](https://discuss.logseq.com/t/make-the-whiteboard-better/19833), [Obsidian: freehand drawing](https://forum.obsidian.md/t/add-freehand-drawing-function-to-obsidian-canvas/93405) | no | WB.2, WB.5 |
| Straight line with the pen | Logseq, PureRef (Shift) | no | WB.5 |
| Curved arrows, arrows from any edge | [Logseq: Whiteboards requests](https://discuss.logseq.com/t/whiteboards-requests/16288) | straight arrows from a card, styles and labels | later |
| Export as a picture | same thread | PDF only | WB.8 |
| Bring to front, send to back | [Obsidian requests](https://forum.obsidian.md/tags/c/feature-requests/8/canvas), PureRef | no | WB.4 |
| Text turned into a page | Logseq requests | no | later |
| Plain file format others can read | [Logseq: use JSON Canvas](https://discuss.logseq.com/t/use-json-canvas-format-for-whiteboards/25692) | our own readable JSON | later (import and export of `.canvas`) |

## Old Logseq whiteboard, tool by tool

From [Logseq's own page](https://github.com/logseq/docs/blob/master/pages/Whiteboard.md). It was a fork of tldraw.

| Logseq | Anthorum today | Task |
|---|---|---|
| Select, move the board | one card; pan and zoom | WB.3 |
| Portal (a page or block on the board) | note, entity, person, task and record cards | have |
| Pencil, highlighter, eraser | no | WB.5 |
| Connector | arrows with heads, line styles, labels | have |
| Text | text cards | have |
| Shapes: circle, rectangle, triangle | no | WB.6 |
| Colour for the selected thing | the file stores it, no control | WB.4 |
| Size S to XL for the selected thing | free resize of one card | WB.4 (same size) |
| Drop pages, blocks, pictures | Add menu, paste of text and links | WB.9 (pictures) |
| YouTube, tweet, web page inside a card | link card that opens the page | left out |
| PDF and video on the board | no | left out |
| Board preview inside a page | no | WB.8 |
| Boards dashboard | Library > Boards | have |
| Group, ungroup, lock, align, distribute (tldraw menu) | no | WB.4 |
| Undo, redo | only after a delete | WB.3 |
| Export picture | PDF, print | WB.8 |

## PureRef

From the [2.0 handbook](https://www.pureref.com/handbook/2.0/features/) and its [Organize page](https://pureref.com/handbook/images/organize/). PureRef is closed source; only the list of actions is used.

| PureRef | Task |
|---|---|
| Paste or drop many pictures at once | WB.9 |
| Optimal pack; arrange by name or by order added | WB.1 (tidy), WB.9 |
| Align left, right, top, bottom; distribute; stack | WB.1, WB.4 |
| Normalize height, width, size | WB.1, WB.4 |
| Group and ungroup, locked group | WB.4 |
| Notes on the board, a note attached to a picture | text cards; attached: groups (WB.4) |
| Draw: pen and eraser, colour, thickness, Shift for straight | WB.5 |
| Grey picture, flip, crop (kept beside the picture, the file stays whole) | WB.9 |
| Front and back | WB.4 |
| Always on top, click-through, see-through window, one window per picture | later: needs a window plug-in on each desktop |
| Hierarchy list, slideshow, GIF frames, colour picker, pixel sampling | left out |

## Taken as ideas

- **One selection, one bar** (tldraw, PureRef): everything that can be done to the selected things sits in one bar that appears with the selection; no new rows of buttons.
- **Arranging is plain arithmetic on boxes**: it lives in the core as pure functions, so the command line and agents get it too.
- **Strokes are data in the board file** (points with pressure), drawn smooth by [`perfect_freehand`](https://pub.dev/packages/perfect_freehand) 2.5.2 (MIT, no dependencies besides Flutter, the Dart port of the library tldraw uses). The file stays readable and an old app keeps strokes it cannot draw.
- **The pen draws, the finger moves** (asked for in Logseq and never built there).
- **Part of a stroke can be erased** (asked for in Logseq): the eraser cuts a stroke in two.
- **A group is a box with a title** (Logseq request): our frame is that box; WB.7 makes a card dropped into it join.

## Gaps this closes

- Everything the old Logseq whiteboard had, except web pages, PDF and video inside a card.
- The three things its users asked for and never got: a pen fit for handwriting, real groups, partial erase.
- A board of reference pictures as in PureRef, inside the vault, on a phone too.

## Left out, and known limits

- Desktop window modes of PureRef (always on top, click-through): a later task.
- Live web pages, PDF and video cards; curved arrows; text to page; `.canvas` import and export: later.
- Work by two people on one board at once belongs to the real-time work on documents.
