# Book highlights: what exists and what we built (2026-12-24)

Task ID.44: a Kindle's clippings and other readers' exports become one page per book. Read from each project's public page or, for KOReader, its exporter's source; none was installed. No code was copied.

| Tool | Licence | Reads | Second import | Notes on passages | Other Kindle languages |
|---|---|---|---|---|---|
| [Kindle Highlights for Obsidian](https://github.com/hadynz/obsidian-kindle-plugin) | MIT | Amazon account, `My Clippings.txt` | adds new ones, keeps edits | yes | not said |
| [fyodor](https://github.com/rc2dev/fyodor) (Ruby) | GPL-3.0 | `My Clippings.txt` | writes files again | shown differently | the user types the words into a settings file |
| [dekindler](https://github.com/mattstein/dekindler) (PHP) | not checked | `My Clippings.txt` | overwrites, or not | separate entries | not said |
| [KOReader](https://github.com/koreader/koreader) | AGPL-3.0 | its own books, `My Clippings.txt` | writes files again | yes, in the JSON | English and Chinese |

## Taken as ideas

- **Add only what is new and keep the reader's edits** (Kindle Highlights). Ours also remembers what was imported, so a deleted passage does not come back.
- **Drop repeats** (fyodor, dekindler): a Kindle writes a new entry each time a highlight changes. The last version counts, also when the first was imported earlier.
- **A line in an unknown language is still a highlight** (fyodor). The words for note and bookmark are listed for ten languages, with nothing to set; the lines of five are in the tests.

## Gaps this closes

- Reading leaves a trace: a page per book, and the books on the day's page under Reading.
- Readwise's CSV brings highlights from readers we don't read ourselves.

## Left out, and known limits

- Signing in to Amazon: it needs the account's session, and breaks when the site changes.
- The Kindle app's notebook export (HTML), Kobo and Apple Books: not read yet.
- Dates of highlights are not kept.
- The clippings in the tests are made up from the layouts these projects describe. A real file from a Kindle, KOReader or Readwise has not been tried.
