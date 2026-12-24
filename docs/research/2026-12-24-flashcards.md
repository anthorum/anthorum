# Flashcards: what others do (2026-12-24)

Question (ID.41): how should a line of a page become a card, where does the progress live, and which schedule decides the next day?

| Tool | Licence | Card | Progress | Schedule |
|---|---|---|---|---|
| [Spaced Repetition for Obsidian](https://github.com/st3v3nmw/obsidian-spaced-repetition) | MIT | `front::back`, `:::` for both ways, `?` between lines, cloze | its page does not say | SM-2 or FSRS |
| [Decks for Obsidian](https://community.obsidian.md/plugins/decks) | AGPL-3.0 | a heading and its text, tables, cloze | its page does not say; synced and merged between devices | FSRS |
| [Hashcards](https://borretti.me/article/hashcards-plain-text-spaced-repetition) | not checked | `Q:` / `A:` lines, `C:` for cloze | a database next to the files; a card is the hash of its text | FSRS |
| Logseq ([our notes](../research-logseq-db-features.md)) | AGPL-3.0 | a block with the tag `#card` | in the graph | rewritten for the database version; old progress was not taken over |
| [fsrs for Dart](https://pub.dev/packages/fsrs) 2.0.1 | MIT | none, only the schedule | none | FSRS-6, a port of py-fsrs |

**Chosen:** `front :: back` on pages with the tag `flashcards`, FSRS from the Dart package, and an answer log per device.

**Taken:** the two and three colons, which people know from Obsidian; the tag that marks a page, so only those pages are read and `::` elsewhere means nothing; the hash as a card's name (Hashcards), but of the page and the front only, so a corrected back keeps the progress. The `fsrs` package is a dependency, not a copy.

**Different:** the next date is not stored. Each device adds its answers to its own file and works the dates out from all files, so two devices never conflict and a better schedule later can use every old answer. For that the random day FSRS can add is off. Two answers (Forgot, Knew it) instead of four: fewer choices for a family; the file format has room for all four.

**Left out:** cloze, answers of several lines, pictures on cards, import from Anki, statistics, and weights trained on a person's own answers.

**Gap closed:** nothing in the app helped to learn by repetition; lessons had only tasks with a date.
