# Family tree: names that change, symbols, and time (2026-12-24)

Question: how do other family tree tools keep a name that changes, show adoption, and use a time axis; what do we take?

## Compared

| Source | Licence | What it does | We take |
|---|---|---|---|
| [GEDCOM 7](https://github.com/FamilySearch/GEDCOM/blob/main/specification/gedcom-3-structures-4-enumerations.md) | open standard | name types birth, maiden, married, immigrant, professional, also known as, other; a child is linked to birth, adopted or foster parents | several names per person, each with a type; birth and adoptive parents side by side |
| [Gramps](https://gramps.discourse.group/t/how-to-deal-with-birth-name-and-married-name-of-a-person/9375) | GPL | users keep one primary name (mostly the birth name) and the rest as alternatives; the primary one shows in all reports, alternatives only in some | the page title stays the name in use; the birth name shows on the card |
| [LINEAGE for webtrees](https://github.com/huhwt/huhwt-wtlin) | GPL-3.0 | women as circles, men as squares; a timeline by birth year with a mark every 50 years | the shapes; stronger lines at 50 years |
| [TimeNets](https://homes.cs.washington.edu/~jheer/files/genvis.pdf) | paper | a life line per person, lines meet at marriage and part at divorce, dashed drop lines to children | life lines; 23% faster on questions about time (22 people), no clear difference on questions about structure |
| [Pedigree drawing guide, University of Iowa](https://humangenetics.medicine.uiowa.edu/resources/how-draw-pedigree) | guide | square, circle, diamond; brackets for adopted, dashed line to adoptive parents, solid to birth parents; two strokes for divorce | shapes, brackets, line styles |

No code is copied.

## Gaps this closes

- One name per person: no birth name, no name after a marriage, a second marriage or an adoption.
- An adopted person's card looks like any other; the year is not kept.
- No symbols for born, died, married, divorced.
- In Years, the years stand at the edge only and scroll away; no lines.
- Cards never show dates.
- No view with exact years: in Years a couple stands at the mean of both birth years.

## Left out

- Foster parents and other child links: no one asked; `adoptive_parents` can carry them later.
- Curved life lines as in TimeNets: straight bars read like our Gantt.
- The Gantt widget itself: it is built on tasks and days. Life lines take its look (name column, ruler, bars), not its code for dragging and pushing tasks.
