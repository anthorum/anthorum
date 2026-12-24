# UML, Mermaid types and formulas: what others do (2026-12-24)

Question: draw the missing Mermaid types and hard formulas with our own code, or with a tool that exists?

| Tool | Licence | What it does | For us |
|---|---|---|---|
| [merman](https://typst.app/universe/package/merman) 0.7.0 | MIT or Apache-2.0 | all Mermaid types as pictures inside Typst, 6 MB | a possible fallback for rare types; a picture can't become a board |
| [mmdr](https://typst.app/universe/package/mmdr/) 0.2.2 | MIT | the same in 779 kB, made from [mermaid-rs-renderer](https://github.com/1jehuang/mermaid-rs-renderer) | the same |
| [pele](https://github.com/obsidianmd/pele) | not a standard one | Obsidian's own renderer | not usable |
| chronos | not checked | sequence diagrams written in Typst | another language to learn; the text would not be Mermaid |
| Mermaid itself | MIT | the reference, needs a browser | too heavy for a phone; its [syntax pages](https://mermaid.js.org/syntax/usecase.html) are what we follow |

**Chosen:** our own parsers in `anthorum_core`. The result is a board that can be changed, and class or sequence diagrams look like the ones that were there. Nothing was copied.

**Taken:** Mermaid's syntax, including the newer `usecase`; activity diagrams are flowcharts there too. From the Typst packages: a diagram is scaled to the text width in one piece.

**Formulas:** the app already carries the Typst engine, so the editor asks it to draw each formula. A second math engine (KaTeX, flutter_math) would need LaTeX and would differ from the PDF.

**Left out:**
- Sequence: activation bars; `-x` shows as a cross in the label; half arrows are refused.
- Class: the counts of a relation stand beside its name (`1 attends 1..*`), not at the ends of the line.
- Class and state: `direction` inside a composite state is ignored; a line from a composite state to its own inner state is refused.
- Use case: a boundary inside a boundary is refused.
- Types that still say "can't be drawn yet": gitGraph, quadrantChart, sankey, C4, block, packet, architecture, kanban, requirement.
