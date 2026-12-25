# Boards are the diagrams: the data format

Every diagram is an ordinary board (`boards/<id>.board.json`, `packages/anthorum_core/lib/src/board.dart`).
ER, family tree, UML and Mermaid import are **generators that return a `Board`**; printing turns any
`Board` into the input of one Typst function. There is no second diagram model.

## Why plain Typst shapes (measured 2026-12-05, Typst CLI 0.15.1)
- fletcher 0.6.0 accepts absolute coordinates (`axes: (ltr, ttb)` for y down), but 500 nodes + 499 edges
  took **89 s** (50 nodes 1.8 s). Plain Typst `place` + `box` + `line` + `polygon` drew the same 500/499
  in **0.16 s**. So the renderer is pure Typst primitives, with no dependencies. Fletcher, cetz and
  chronos are not shipped (chronos would also have needed a second cetz, 0.4.2).
- Our own package: files under `typst/packages/<name>/<version>/` go to
  `_system/packages/<name>/<version>/` (`AnthorumAssets.managedVaultFiles`). A note or print source imports
  it as `@preview/anthorum-diagram:0.1.0` (the engine maps `@preview` to `_system/packages`, offline).

## New card types and fields (all through existing fields or `extra`; no board schema bump)
| card `type` | meaning | fields used |
|---|---|---|
| `record` | ER entity / UML class box | `text` = title; `extra.rows` = `["name: type", ...]`; `extra.sections` = row indexes where a divider line starts (UML: fields │ methods) |
| `person` | family tree person | `ref` = person note id; title + years resolved at print time |
| `point` | invisible anchor (family union point, sequence message ends) | `w = h = 0` |
| existing `note/entity/task/asset/url/text` | unchanged | unchanged |

Card `extra.shape` (Mermaid generators): `diamond | stadium | circle | round`; printed as node `outline`.

Edge `extra.via` + `extra.viaAt` (layered layouts): bend points in board pixels, valid while the two cards
sit at the top-left corners in `viaAt`; printed as edge `via`. Edge `extra.labelAt` (0..1, default 0.5):
where on the longest part of the line the label sits; printed as `label-at`.

Edge `extra`: `head` and `tail` ∈ `none | arrow | open | crow-one | crow-many | zero-one | zero-many | inherit | compose | aggregate` (defaults: head `arrow`, tail `none`); `style` ∈ `solid | dashed | dotted` (default `solid`).
Old apps keep these keys untouched (`extra` round-trips) and draw a plain line.

## Print input (`boardDiagramData` → JSON → Typst)
```json
{"title": "Board title",
 "nodes": [{"id": "c1", "x": 0, "y": 0, "w": 240, "h": 120, "shape": "card|record|person|point|text",
            "title": "Alpha", "body": "first line of the note", "rows": ["id: int"], "sections": [1],
            "color": "#RRGGBB or null", "frame": "f1 or null"}],
 "edges": [{"from": "c1", "to": "c2", "label": "", "head": "arrow", "tail": "none", "style": "solid"}],
 "frames": [{"id": "f1", "title": "Group", "x": 0, "y": 0, "w": 600, "h": 400}]}
```
- Coordinates are board pixels, top-left origin, y down, exactly as stored on the board. The renderer
  scales the bounding box of all nodes and frames to the page (A4; landscape when wider than tall).
- `boardTypstSource(data)` returns:
  `#import "@preview/anthorum-diagram:0.1.0": board` + `#board(json(bytes("<escaped JSON>")))`.
  Typst 0.15 `json` takes bytes; the JSON string is escaped as a Typst string literal.

## Typst package `typst/packages/anthorum-diagram/0.1.0/` (MIT, compiler 0.15.0, no imports)
- `board(data, page: auto)`: sets the page, draws frames, then edges, then nodes. `page: none` draws inside
  the surrounding text (a note's Mermaid fence), shrunk to the text width and 85% of the page height.
- Big boards (`src/compact.typ`, `src/paginate.typ`): a board whose text would print smaller than
  `min-scale` (0.65 of drawn size, about 7 pt) is not shrunk further. With `compact: true` (the default)
  it is cut into blocks between ranks where the fewest lines cross, each block cropped to its content,
  and the blocks flow in reading order through columns (top-down boards) or rows (left-right boards) on
  as few pages as fit, portrait or landscape; blocks are numbered, and a line that does not continue
  straight into the next block gets a "→ N" tag. A ```family fence (person link or id) in a note prints that person's family tree the same way (`withMermaidDrawings(source, notes: ...)`). Cuts avoid going through a frame (journey sections, groups) and frames inside a block show whole. If one rank is too wide even at 0.6, or with
  `compact: false`, it prints an overview page with a numbered grid, then one page per grid part (cuts
  snap to gaps, 24 pt overlap, "→ p. N" tags). The same applies inline (`page: none`).
- `fit: "a4" | "a3" | "poster"` (default `none`) skips all of that and prints one page: the whole board
  on A4 or A3 (portrait or landscape, whichever is larger, title above, however small the text gets), or
  `poster`, one page the board's own size at full scale, which a print dialog scales to any paper. The
  app's Print button offers these as "One page, A4 / A3 / full size" next to "Readable pages".
- Edges are straight lines clipped to the border of each node's rect (a `point` node is its centre; a
  `diamond` node clips to the diamond), or polylines through `via`. The
  label sits at the midpoint on a white pad. Heads and tails are drawn with `polygon` / `line` / `circle`.
- Node shapes: `card` (rounded rect, title bold + body 2 lines), `record` (header band + rows, divider
  at `sections`), `person` (rounded rect, name + years), `text` (no border; the app does not use it: its text cards print as `card`, boxed like the canvas), `point` (nothing).
- Colours come from the board (`color`); otherwise neutral ink/line greys. No theme import, so the
  package stays standalone. Text is set in the document font.

## Generators (core, return `Board`)
- `layoutLayers(ids, edges, sizes)`: longest-path layering, then barycenter ordering; deterministic.
- `erSchemaBoard(ontology, kinds)`: a `record` per class (rows = `fieldsFor`); an edge per entity slot
  → `range` (head `crow-many` if `multiple`, else `crow-one`); an `is_a` edge with head `inherit`.
- `erInstanceBoard(rows, relations)`: a `record` per row; an edge per relation cell.
- `familyBoard(people)` (`diagram/family_pack.dart`; fields `parents`, `adoptive_parents`, `spouse`, `partners`, `names`, `sex`): `person` cards, `point` union nodes, generations by `layoutFamily`.
- `parseMermaid(text)` → `MermaidDiagram` → `mermaidBoard(...)` via `layoutLayers`; a sequence diagram
  becomes participant cards + `point` pairs per message (dashed lifelines).
