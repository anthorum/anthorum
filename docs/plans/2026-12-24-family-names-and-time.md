# Family tree: names, symbols, years, life lines (FV.8 to FV.12)

Research: [2026-12-24-family-names-and-time.md](../research/2026-12-24-family-names-and-time.md). Made-up people only, everywhere.

## FV.8 data (anthorum_core)

Page properties of a person, all optional:

- `names`: a list, one item per name the person has had: `"Nora Lind, born"`, `"Nora Moss, married 1980"`, `"Nora Reed, married 1990"`, `"Tom Reed, adopted 1993"`, `"Nora Hill, changed 2001"`, `"Nonna, also known as"`. The words after the last comma give the reason and the date; an item without a comma is "also known as". A map `(name:, kind:, from:)` is read too. The page title stays the name in use.
- `sex`: `male`, `female` or anything else; read `m`, `f`, `man`, `woman` too.
- `adoptive_parents` items may end with a date: `"[[id|Name]] adopted 1993"`. A plain link works as before.

Code, in `family_notes.dart`:

- `enum FamilyNameKind { birth, married, adopted, changed, aka }`
- `typedef FamilyName = ({String name, FamilyNameKind kind, String? from})`
- `List<FamilyName> familyNames(Object? raw)`: in time order, birth first, undated ones keep their written order, `aka` last.
- `enum FamilySex { male, female, unknown }` and `FamilySex familySex(Object? raw)`
- `FamilyTreeData` gains `Map<String, List<FamilyName>> names`, `Map<String, FamilySex> sexes`, `Map<String, String> died`, `Map<String, String> adopted` (person id to the adoption date as written). `familySubset` in `family_view.dart` keeps them. Every place that builds the record is updated.
- `String familyBirthLine(String title, List<FamilyName> names)`: `born Lind, then Moss` when only the surname differs from the title, `born Tomas Vale` when the first name differs, empty without names or when the birth name is the title. `also known as` names are left out.
- The Surname filter also matches a person's other names.

`family_pack.dart`: the fields `names` (text, many) and `sex` (choice or text, as the ontology allows). A vault that still has the previous pack unchanged gets the new one, as `isFamilyPackV1` does now. A shared tree already removes unknown fields of living people (`_limitedKeep`): add a test that `names` and `sex` go too.

Three cases from the owner (24 Dec), covered by tests with made-up people:

- **Half-brother** (same mother, another father): each child lists its own two parents, the mother lists both `partners`. She stands between them. "How are we related?" says half-brother, step-brother or adoptive brother (`familySibling`); with a parent missing it says nothing.
- **Maiden name**: `"Nora Lind, born"`. The Surname chips count and match earlier surnames too.
- **One surname, two Latin spellings** (transliteration rules changed): `"Dina Beliak, spelled 2014"`, kind `spelling`. Not a name change, so no line on the card and no new part of a life line (`familyNameInUse`). `familySurnameKey` compares Cyrillic and all common Latin spellings as one.

## FV.9 cards

- A card: the sex shape (square, circle, diamond when not given; nothing at all when no one in the tree has `sex`), the title, the birth line, then `* 1931  † 2009`. The first line of the note, shown today, gives way when there is a birth line or dates. The card's size stays; large text sizes must not overflow.
- Adopted (someone in `extras.adoptiveParents`): square brackets left and right of the card in the tertiary colour. The dashed line to the adoptive parents stays. The year stands on the card with the dates (`* 1989  adopted 1993`): on the line a card can cover it.
- A couple's line carries a painted sign: two joined rings for married, two rings with a stroke for divorced or separated, two rings apart for partners; the years stand beside it. Paint them, don't use Unicode signs (fonts on phones lack them). No sign when the status is unknown.
- A section "On the cards" in the Filters sheet: chips Dates, Birth name, Symbols, all on at first. They are no filters: they don't count in the badge and Reset leaves them. Kept per device, beside the other per-device view settings.
- Print shows the same.

## FV.10 year lines

- Years on: a dotted line for every tick, behind lines and cards, across the whole tree: vertical when the oldest are on the left, horizontal when they are at the top. Every 50 years a little stronger.
- A ruler pinned to the top edge (oldest left) or the left edge (oldest at the top) of the visible area. It follows pan and zoom. The step is 10, 20, 50 or 100 years, whichever keeps labels at least 56 px apart on screen; the lines use the same step. The labels that scroll with the tree go away on screen; print keeps them and gets the lines.
- Colours from the theme (outlineVariant, onSurfaceVariant), spacing from `constants.dart`. New widget and painter in `lib/widgets/family_year_ruler.dart`; `whiteboard.dart` only calls it.

## FV.11 life lines

- Core, `family_life_lines.dart`: from `FamilyTreeData` a list of rows in family order (a couple next to each other, their children under them, each person once) with: person id, start and end year, whether start or end is a guess (no birth year: the estimate Years uses; no death year: today, or birth + 90 when that is past), and segments (name, from, to) split at each dated name. Plus links: marriage and divorce (two rows, year), birth and adoption (parent row, child row, year). Undated links are left out. Pure functions, tested.
- Widget, `lib/widgets/family_life_lines.dart`: the look of `gantt_view.dart` (sticky name column, header, rounded bars, today line) with the ruler and lines of FV.10. A guessed end fades out. Bars of one surname share a colour from the theme's containers. Zoom: fit, and steps. Faded people as in the tree. A tap opens the person's menu, as holding a card does.
- Opened from the toolbar's Layout menu (Oldest at the top, Oldest on the left, Life lines, By birth year): three separate buttons pushed the focus chip off a phone's screen. It follows focus, generations and filters.

## FV.12

Frames in light and dark by `design/figcraft/family_frames.py`, `design/screens.json`, `design/screen_inventory.json`, the manual, the changelog, a phone check on the real tree.
