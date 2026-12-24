# Diagrams before 0.49.0: work packages

Tasks UD.1, UD.2, UD.5, UD.6, UD.7 of `docs/plans/activity-plan.md`. One package = one worker. The dispatcher (`packages/anthorum_core/lib/src/diagram/mermaid/parse.dart`) and the empty functions are in place: fill in your function, keep its name and signature.

## Rules for every package

- Pure Dart, no new dependency, no code copied from another project. Write the syntax of today's Mermaid (12, 13) from its public documentation.
- Edit only the files your package names. Don't touch `parse.dart`, `fences.dart`, `diagram_samples.dart`, `doors_test.dart`, `anthorum_core.dart`, CHANGELOG or docs.
- A statement you can't draw is never dropped in silence and never misread: throw `MermaidParseError(lineNumber, trimmedLine)` (1-based line of the given text). Exceptions that only colour, click or describe are skipped: `%%` comments, `style`, `classDef`, `class A cssName`, `:::name`, `click`, `linkStyle`, `accTitle`, `accDescr`.
- Unicode names and labels work (Portuguese, Cyrillic). Quoted labels lose their quotes, `<br>`, `<br/>` and `\n` become a line break (or a space where one line is all there is), `#quot;` `#lt;` `#gt;` `#amp;` `#59;` become their character. Windows line ends and a trailing `;` are accepted.
- The `title` a diagram gives itself becomes the board's title when the caller passed the default `'Mermaid'`.
- The result is a `Board` with `layout: 'free'`. Cards: `type: 'note'` with `text` and `w`, `h` (about 9 px per letter + 24, height 56; two lines need 64); `record` (see `uml.dart`: header 28 + 20 per row); `point` (w 0, h 0, not drawn) as an anchor for lines. `extra: {'shape': 'diamond'|'stadium'|'circle'|'round'}` gives a card an outline. Lines: `BoardEdge(extra: {'head':..., 'tail':..., 'style':...})`, ends `none arrow open inherit compose aggregate crow-one crow-many zero-one zero-many`, styles `solid dashed dotted`; bends with `edgeVia` (`edge_style.dart`). Frames: `BoardFrame(id, title, x, y, w, h)`, title in the top left corner, parents before children. The same data prints through `typst/packages/anthorum-diagram`: don't change that package.
- A line whose `from` and `to` are the same card is not drawn: give a self-loop two points.
- Cards never overlap (8 px gap), lines don't run through cards, labels don't cover each other or a card, nothing sticks out of its frame. Test this on the geometry, as `test/diagram_layout_rules_test.dart` does.
- Tests first go for real-life input: at least 4 diagrams a researcher or developer would write, one of them big (20+ elements), plus one test per syntax rule and per refused line.

## A. Class and state (`class.dart`, `state.dart`, `mermaid_board.dart`, tests `mermaid_class_test.dart`, `mermaid_state_test.dart`)

`parseMermaidClass`: `kind: 'class'`; `class Name`, `class Name["Label"]`, `class Name~T~` (shown as `Name<T>`), body in braces, `Name : +member`, members with `+ - # ~`, `$` static and `*` abstract (keep the text readable, drop the mark), generics `List~int~`, `<<interface>>` and the like in the body, on its own line or inline (header reads `«interface» Name`), `direction`, `namespace X { }` as a group, `note "..."` and `note for X "..."` as a note card with a dotted line. Relations in both directions: `<|-- *-- o-- --> -- ..> ..|> .. --()` and mixed ends (`<|--|>`, `*--o`), multiplicity in quotes at each end and a label. Fields first, then methods (a member with `(`), a rule between them: put the number of fields where `mermaidBoard` can make `sections`. Multiplicity must show in the drawing next to its own end. If a `BoardEdge` has no place for it, put it in the label in reading order (`1 has 0..*`).

`parseMermaidState`: `kind: 'state'`; `[*]` start (small filled dot: a `circle` card with a dark `color`, no text) and end (a circle with a different text or colour, clearly not the start), `s1 --> s2 : label`, `s1 : description`, `state "long text" as s1`, `<<choice>>` (diamond), `<<fork>>` `<<join>>` (thin dark bar), composite `state X { }` as a group, nested ones too, `--` for concurrent parts, `direction`, notes `note right of X : text` and the block form. Self transitions must be visible. Lines to and from a composite state must work.

`mermaidBoard` lays both out with `layoutLayersRouted` / `layoutLayerGroups` as it does for flowcharts.

## B. Sequence and use case (`sequence.dart`, `usecase.dart`, `../sequence_board.dart`, tests `mermaid_sequence_test.dart`, `mermaid_usecase_test.dart`)

`mermaidSequenceBoard`: `participant` and `actor` (with `as`), `create`, `destroy`, `box colour title ... end` (a frame), every arrow `-> --> ->> -->> -x --x -) --)` and `<<->> <<-->>`, `+`/`-` after an arrow and `activate`/`deactivate` (accepted; a thin bar on the life line if it stays clean, else ignored), `Note left of|right of|over A,B: text`, `loop alt else opt par and critical option break rect ... end`, nested, as frames whose title reads `loop every minute`, `alt ok`, with a dashed line and its text for each `else`/`and`/`option`; `autonumber` puts numbers before the texts; self messages as a visible loop. Column width follows the longest text between two neighbours. Extend `sequenceBoard` or leave it and build on your own; keep its test green.

`mermaidUseCaseBoard`: header `usecase` or `usecase-beta`; `actor Name`, `actor id as "Label"` / `actor id["Label"]`, `(Use case)` ovals (`stadium`), `id(Label)`, `[Rectangle]`, `systemBoundary Name ... end` frame, `direction LR|TB`, lines `-- --> --o --x`, `--|>` generalisation (`inherit`), `..> : include X` and `..> : extend X` dashed with the label `«include»` / `«extend»`, line labels, `note for X "text"`. Refuse `json` tables. Actors are on the outside of the boundary, left and right. An actor is a card whose text starts with `👤 `? No: use a plain `round` card with `«actor»` on the first line and the name on the second.

## C. Gantt and timeline (`gantt.dart`, `timeline.dart`, tests `mermaid_gantt_test.dart`, `mermaid_timeline_test.dart`)

`mermaidGanttBoard`: `title`, `dateFormat` (YYYY MM DD HH mm ss, DD-MM-YYYY and the like, `X`, `x`), `axisFormat`, `tickInterval`, `excludes weekends, 2026-01-01, friday` (working days as Mermaid counts them), `todayMarker` (accepted, no marker), `section`, tasks with tags `done active crit milestone vert`, id, start date or `after a b`, end date, `until x` or a duration (`3d 2w 5h 30m 1M 1y`), a task without a start follows the one before. Drawing: one row per task; a bar card from start to end (colours: done grey, active blue, crit red, others the board's blue), the task name inside when it fits, else a borderless-looking text to the right of the bar (type `text`), milestones as a small diamond with the name beside it, sections as frames with their title, a date axis on top (type `text` cards) with thin vertical lines (two points and a `dotted` line). Ticks: days, weeks, months or years, whichever gives 4 to 12. Width 900 to 1200 px. Dates in `axisFormat` when given, else ISO.

`mermaidTimelineBoard`: `title`, `section`, `period : event : event`, continuation lines `: event`, `timeline TD|LR` header. Periods in a row joined by a line, events below each, sections as frames with their own colour.

## D. Pie and xy chart (`chart.dart`, test `mermaid_chart_test.dart`)

`mermaidChartTypst(text)` returns self-contained Typst markup (`#block(...)`), no import, no package, that compiles with Typst 0.15 and draws the chart in the text width (at most 460pt), never split over pages. Use code mode built-ins (`curve`, `polygon`, `line`, `rect`, `place`, `calc`). All text from the note goes in as a Typst string through `typstStringLiteral` (`../board_source.dart`), never as markup, so `#`, `$`, `*` and quotes in a label are safe.

`pie`: `showData`, `title`, `"Label" : 42.5` (positive numbers; refuse others). Slices in order from 12 o'clock clockwise, percent in or next to the slice, small slices stay readable, a legend with label, percent and, with `showData`, the value. One slice of 100% must draw a full circle.
`xychart` / `xychart-beta`, also `horizontal`: `title`, `x-axis "title" [a, b, "c d"]` or `x-axis title 0 --> 10`, `y-axis "title" 0 --> 100`, several `bar [..]` and `line [..]`, series names, negative numbers, numbers like `+1.3 .6 -.34`; without a range take it from the data with round tick numbers. Bars start at 0. Long category names don't cover each other.
Colours: a calm palette of 8 that also differs in brightness (prints in black and white, works for colour-blind readers). Black text on white.
The test compiles the output with the `typst` command when it is installed (skip when it is not) and checks the markup otherwise.
