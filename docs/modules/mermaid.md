# Which Mermaid text Anthorum understands

Anthorum reads [Mermaid](https://mermaid.js.org) text with its own parser (`packages/anthorum_core/lib/src/diagram/mermaid/`) and draws it with Typst. It aims at the meaning of the diagram, not at the exact look. How a diagram becomes a board is in [board-diagrams.md](board-diagrams.md); the user's side is in the [handbook](../../USER_MANUAL.md#diagrams-from-text).

| First word | Drawn | Can become a board |
|---|---|---|
| `flowchart`, `graph`, `mindmap`, `erDiagram`, `journey` | yes | yes |
| `classDiagram`, `stateDiagram`, `stateDiagram-v2`, `sequenceDiagram`, `usecase`, `usecase-beta` | yes | yes |
| `gantt`, `timeline` | yes | yes |
| `pie`, `xychart`, `xychart-beta` | yes | no |

Any other type (for example `gitGraph`), or a line the parser can't read, leaves the text in the note as it is, with a line under it that says why. The parser never draws half a diagram.

## Not read: the diagram stays as text

- PlantUML (`@startuml`) is not read and stays as text.
- In a `flowchart`: arrows other than `-->`, `---`, `-.->`, `-.-`, `==>` and `===` (so no `--o`, `--x`, `<-->` or longer `---->`), the shapes `[(database)]` and `{{hexagon}}`, and the newer `A@{ shape: ... }`.
- In a `sequenceDiagram`: half arrows and connections to the middle of a line.
- `accTitle` and `accDescr` in `flowchart`, `erDiagram` and `journey`, and `style` in `erDiagram`.

## Accepted, but without effect

- **Colours and styles** where the type has them: `style`, `classDef`, `class`, `:::name`, `linkStyle`, `cssClass`. Boards have their own colours.
- **Links and clicks:** `click`, `link`, `callback`.
- **Settings:** the block between `---` lines is skipped, only its `title:` is used. Comments (`%%`) are skipped, and so are `accTitle` and `accDescr` in the types not named above.
- **Direction inside a group:** a `direction` line in a `subgraph` or in a composite state. The whole diagram has one direction.
- **`activate` and `deactivate`** in a sequence diagram, also the `+` and `-` on an arrow: no bar is drawn, because it would cover the message lines.
- **In `gantt`:** `todayMarker`, `topAxis` and `weekday` (weeks start on Monday).
- **In `mindmap`:** `::icon(...)`.

## Dates in `gantt`

- `dateFormat` knows `YYYY`, `YY`, `MM`, `M`, `DD`, `D`, `HH`, `H`, `mm`, `m`, `ss`, `s`, and `X` or `x` for a Unix time in seconds or milliseconds. Month names and AM/PM are not read. Without the line it is `YYYY-MM-DD`.
- A date that does not exist, such as 30 February, is an error.
- A length is a number with `ms`, `s`, `m`, `h`, `d`, `w`, `M` (months) or `y`. Months and years are whole numbers.
- `tickInterval` is a number with `millisecond`, `second`, `minute`, `hour`, `day`, `week`, `month` or `year`.
- `excludes` takes `weekends`, names of days and dates; `weekend friday` or `weekend saturday` says when the weekend starts.

## Text in labels

Quotes around a label are removed. `<br>` and `\n` start a new line, or become a space where a label has one line. Five codes are changed to their characters: `#quot;`, `#lt;`, `#gt;`, `#amp;` and `#59;`. Every other code stays as written. Markdown inside a label is not formatted.

## Changing the parser

A new word needs a test in `packages/anthorum_core/test/mermaid_*_test.dart` with a text from Mermaid's own documentation, and its line here. Prefer an error over a guess: a wrong diagram is worse than a text with a reason.
