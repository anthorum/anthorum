# Contact book from a Telegram group

`tool/contact_book.py` turns a Telegram group's introductions into a vault with one person page per member, so the group can find somebody for help, a shared project or paid work. It is a script, not part of the app; it becomes an extension if the first group finds it useful (tracker CB.3).

```
python3 tool/contact_book.py import "~/Downloads/Telegram Desktop" ~/Documents/Anthorum/<Group>
python3 tool/contact_book.py pdf ~/Documents/Anthorum/<Group>
python3 tool/contact_book.py tags ~/Documents/Anthorum/<Group>
python3 tool/contact_book.py remove ~/Documents/Anthorum/<Group> <telegram id>
```

- **Input:** a Telegram Desktop export with JSON format. Tick Photos to get the picture people sent with their introduction; Telegram never exports members' profile pictures or user names.
- **What is read:** a member's first 5 messages and up to 3 later ones that read like an introduction, without forwards. A local model (Ollama, `gemma4:12b`; `CONTACT_BOOK_URL`, `CONTACT_BOOK_MODEL`) says which one is the introduction. Nothing leaves the computer.
- **What is written:** the introduction word for word with its links, and the properties `area` (fixed list), `keywords`, `looking_for`, `open_to`, `city`, `link`, `intro_link`, `introduced`, `pictures`. A name or city that the text does not contain is dropped. The fields are declared in the vault's `contact-book` ontology, so the People table shows and filters them.
- **Table and graph:** in the app, Library > People chip > the table button opens the People table: every field is a column with filter, sort, group, board and saved views. Area and keywords are also written as tags, because the graph joins pages by tag: Territory shows people by area, Topics the skills that go together, Neighbourhood who shares a skill with one person. `tags` adds them to pages written before 2026-12-24 and leaves the rest of the page alone. Tested with 159 made-up people in 0.48.0.
- **Quality:** on the first group (161 pages, every page then read by hand) the model alone was a draft: areas were wrong on 114 pages, 7 pages were not introductions and 2 introductions were missed. The rules and the keyword list in the prompt were changed after that and are not measured yet; read new pages before you share them.
- **PDF to share:** `pdf` writes `outputs/<title>.pdf` in the vault (needs the `typst` command). Phone-sized pages: areas, each person once with photo or initials, facts, their own text and a link to their message (it opens for group members only), then a keyword index. Text added below the introduction in the app stays out, and so does everybody whose page does not say `publish: "yes"`. `--not-asked` adds the people nobody asked yet, for a copy you keep to yourself. When `publish_fields` is filled in, only those fields are shown.
- **Again:** a newer export adds only new people. An existing page is never rewritten, except to add a photo it lacks. State: `_system/contact-book/people.json` (Telegram id and status, no text).
- **Removing somebody:** `remove` deletes the page and the photo. A page deleted in the app counts as removed too; the next import deletes its photo. Either way only the id is kept, and the person does not come back.
- **Consent:** every page starts with `publish: "not asked"`. `yes` or `no`, and the fields a person agreed to show (`publish_fields`), are set by hand. Nothing publishes the pages yet; whatever does must take only `yes`.
- **Privacy:** these are other people's data. The script only writes to a vault of its own, and real people never go into this repository, its tests or its issues.

## Compared with (2026-12-22)

| Tool | What it does | Taken | Left |
|---|---|---|---|
| [vas3k.club](https://github.com/vas3k/vas3k.club) (MIT) | A community site with accounts, posts and tags | A fixed list of areas beside free keywords, so filters stay usable | The site itself: it needs a server and accounts |
| Telegram export parsers ([tg-parser](https://pypi.org/project/tg-parser/), [telegram-download-chat](https://pypi.org/project/telegram-download-chat/)) | Turn a chat into text or tables | Reading `text_entities`, which keeps links hidden behind a word | They stop at messages; none finds introductions or keeps one page per person |

Only their public descriptions were read; no code was copied.
