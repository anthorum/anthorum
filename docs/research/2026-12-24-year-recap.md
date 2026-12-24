# Your year: a recap in numbers (ID.53)

Looked at on 2026-12-24, before building the page. No code was copied.

| Tool | What it does | Licence | Taken | Left out |
|---|---|---|---|---|
| Wrapped (Obsidian) | Eight cards from the vault, saved as pictures | MIT | Few cards, one number each | A "writing personality": a label nobody can check |
| Awesome Yearbook (Obsidian) | Dashboards and a year picture in several shapes; nothing stored, no network | MIT | One scan when it is opened, a 4:5 picture, no network | Goals, a vault score, palettes, a caption |
| Day One (journal) | No recap; its forum asks for one: entries, words, longest streak, fullest months | closed | The list of numbers people ask for | Themes and feelings found by AI |

What went wrong there and what we did about it:

- Awesome Yearbook and Wrapped count words on the day a file last changed. A sync or an edit moves them to the wrong day. Here a page counts on the date it carries, else the date in its file name; a page with neither is left out.
- Clipped articles, papers, text read from pictures and recordings, and pages an agent saved are not the person's words and are not counted as such.
- The picture to share holds numbers only. A name or a page title in it could show something private.
- Letters typed and the way scrolled cannot be found in old notes. The app counts them from the version that has this page: a sum per year in `usage.json` in the app's own folder, per device, not in the vault and never sent.
- A page with more than 10,000 words is left out of the words, and the recap says so. One long generated list can otherwise outweigh a month of writing and make its day the fullest of the year.

Limits: a page an agent wrote straight into a file, without `agent` in its header, cannot be told from the person's own; a novel kept on one page is left out as too long; words are counted as the page is now, not as it was typed; a pasted text on an own page counts; a screen's real size is unknown, so the way scrolled assumes 160 points to the inch on a phone and 110 on a computer.

Gap closed: nothing in the app looked back at a year.

Sources: [Wrapped](https://community.obsidian.md/plugins/wrapped), [Awesome Yearbook](https://community.obsidian.md/plugins/awesome-yearbook), [Day One forum](https://forums.dayoneapp.com/forums/topic/dayone-should-introduce-a-year-in-journaling-recap/).
