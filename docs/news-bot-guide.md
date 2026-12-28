# Using the Amadora news bot from Anthorum

The bot finds news, writes short drafts and posts them to the Telegram channel. You decide each draft, either with the buttons in Telegram or in Anthorum. Both work side by side. Needs Anthorum 0.40.0 or newer, with the vault synced through Nextcloud.

## Set up once

1. Open Settings > Extensions. **News desk** is on once the bot's first draft is in the vault; before that, turn it on.
2. Tap **News desk** to open its page and choose what Publish does with **Publish posts at once**:
   - Off (default): Publish puts the draft in the bot's queue.
   - On: Publish posts to the channel straight away, with no undo.
3. Sync. **News desk** and **Channels** now appear under More.

The publish choice is saved in the vault, so it applies on all your devices.

## Decide drafts

1. Open More > News desk and it opens on **To decide**, the drafts waiting for you, newest first. **By status** in the row of chips shows every item as a board.
2. Tap an item. The title has arrows to the previous and next draft, then one line with the source and the date, the draft text, and the buttons **Publish**, **Edit** and ⋮. The small line under them says when Publish posts: at the bot's next slot, or right away.
3. Choose one:

| Button | What the bot does |
|---|---|
| Publish | Queues it for the next free slot, or posts it at once (see the switch above). Slots are 07:30 to 23:30 Lisbon time, at least 45 minutes after the last post |
| Edit | Lets you correct the text. Save keeps the draft waiting, Save and publish does what Publish does |
| ⋮ > Already posted | Drops it and records that the story was already covered |
| ⋮ > Report a mistake… | Drops it and records why: Typo, Wrong place or Other |
| ⋮ > Skip this story | Drops it. Undo is right there until the bot applies it |
| ⋮ > Put in the queue | Only with posting at once on: queues it instead of posting now |
| ⋮ > Open page | Shows the whole record with the source article |

4. The item says **Waiting for the bot** until the bot has applied the choice. The bot looks every 5 minutes and its answer takes up to 5 more to come back, plus your own sync, so allow about 10 to 15 minutes.

Good to know:

- If the news is good but the text has a mistake, use Edit, not Report a mistake. A draft you already skipped or reported has **Reopen** and **Edit**. The text of a plain skip is kept for 14 days.
- In Telegram the same buttons are «Исправить» and «Вернуть». Answer the bot's question with the whole corrected text, or with lines like `Ойерасе -> Оэйраше`.
- The bot remembers a corrected name and fixes it in the other waiting drafts and in new ones. In Telegram, «Забыть» under its answer removes the rule.
- After «Не та локация» the bot offers to stop taking news about that place. News that also mention Amadora or Lisbon still come.
- Once an item is queued, Anthorum only has Edit for it. Use the draft in Telegram for the rest: «Опубликовать сейчас» posts it now, «Убрать из очереди» removes it, which also skips it.
- A draft nobody decides is skipped after 2 days.
- A choice that could not be sent says so under the draft; try again. Leaving a correction you have not saved asks first, and such a record is not closed by dragging it down.
- If you decide the same draft in both places, the first decision wins and Anthorum shows the conflict.

## Manage channels

Open More > Channels. It opens on **To review**, which lists the sites the bot found and you have not judged yet. Tap one and set:

- **Use it as** > **Source** on: the bot starts drafting news from it. Off: it stops.
- **Status** Disabled or Rejected: the bot stops reading it, even with Source on. The other statuses are labels for you.

Source works for sites with a news feed. It does nothing for Telegram channels, which the bot only measures. **Monitor**, **Archive** and **Competitor** are saved and you can filter by them, but the bot does not act on them yet.

You can't add a new channel from Anthorum. The bot looks for new sites every Saturday.

## Use news in your notes

Each news item and channel is an ordinary Typst note under `notes/records/`, so you can search it and link to it. In a note, type `[[` and pick the item by its title, or write the Typst yourself:

```typst
#anthorum.ref-note("amadora-1234")[Title of the news item]
```

Put your own comments in your own note. Don't edit the files under `notes/records/`: the bot overwrites them. A decision works only through the buttons, not by changing `status` in the file.

## If something looks wrong

| You see | Do this |
|---|---|
| No News desk under More | The vault has no draft yet, or News desk was switched off: look in Settings > Extensions, in this vault |
| News desk is empty or old | Sync, then check that the bot is running (below) |
| Waiting for more than 15 minutes | Sync the device you decided on. If it still waits, decide the draft in Telegram |
| No new drafts at night | Normal: the bot makes none from 02:00 to 06:00 |

## The bot's side

The bot runs as a service on its own computer, so your phone and Mac can be off. On that computer:

```bash
systemctl --user status amadora-news
```

```bash
journalctl --user -u amadora-news -n 50
```

```bash
systemctl --user restart amadora-news
```

`tylog-upload.timer` copies the bot's records to Nextcloud every 5 minutes. These lines in the bot's `.env` connect it to Anthorum: `TYLOG_MCP_CMD` (writes the records), `TYLOG_CHANNELS=1` (sends the channels) and `TYLOG_OUTBOX_REMOTE` (the Nextcloud folder with your decisions). The settings keep the app's old name. Since 25 December 2026 the bot writes its records with the new name, `anthorum`; only its optional export to a bot vault, which is switched off, still writes the old one.

The file format is in the [News desk contract](modules/workers/news-desk.md).
