# Using the Amadora news bot from TyLog

The bot finds news, writes short drafts and posts them to the Telegram channel. You decide each draft, either with the buttons in Telegram or in TyLog. Both work side by side. Needs TyLog 0.40.0 or newer, with the vault synced through Nextcloud.

## Set up once

1. Open Settings > Extensions > Built in and turn on **News desk**.
2. Choose what Publish does, with the switch under it, **Publish posts at once**:
   - Off (default): Publish puts the draft in the bot's queue.
   - On: Publish posts to the channel straight away, with no undo.
3. Sync. **News desk** and **Channels** now appear under More.

The publish choice is saved in the vault, so it applies on all your devices.

## Decide drafts

1. Open More > News desk and pick the **To decide** view. It is at the far right of the row of chips, so swipe the row. If it isn't there, tap Table, then Cards. **By status** shows the same items as a board.
2. Tap an item. To read the draft text, tap **Open page** at the bottom, then go back and tap the item again to decide.
3. Choose one:

| Button | What the bot does |
|---|---|
| Publish | Queues it, or posts it at once (see the switch above) |
| Queue | Posts it at the next free slot: 07:30 to 23:30 Lisbon time, at least 45 minutes after the last post |
| Skip | Drops it |
| Duplicate | Drops it and records that the story was already covered |
| Error | Drops it and records why: Typo, Wrong place or Other |

4. The item says **Waiting for the bot** until the bot has applied the choice. The bot looks every 5 minutes and its answer takes up to 5 more to come back, plus your own sync, so allow about 10 to 15 minutes.

Good to know:

- You can't edit a draft's text in TyLog. The bot keeps these records, so their fields are read-only.
- Once an item is queued, TyLog has no buttons for it. Use the draft in Telegram: «Опубликовать сейчас» posts it now, «Убрать из очереди» removes it, which also skips it.
- A draft nobody decides is skipped after 2 days.
- If you decide the same draft in both places, the first decision wins and TyLog shows the conflict.

## Manage channels

Open More > Channels. **To review** (swipe the row of chips to the right) lists the sites the bot found and you have not judged yet. Tap one and set:

- **Source** on: the bot starts drafting news from it. Off: it stops.
- **Status** Disabled or Rejected: the bot stops reading it, even with Source on. The other statuses are labels for you.

Source works for sites with a news feed. It does nothing for Telegram channels, which the bot only measures. **Monitor**, **Archive** and **Competitor** are saved and you can filter by them, but the bot does not act on them yet.

You can't add a new channel from TyLog. The bot looks for new sites every Saturday.

## Use news in your notes

Each news item and channel is an ordinary Typst note under `notes/records/`, so you can search it and link to it. In a note, type `[[` and pick the item by its title, or write the Typst yourself:

```typst
#tylog.ref-note("amadora-1234")[Title of the news item]
```

Put your own comments in your own note. Don't edit the files under `notes/records/`: the bot overwrites them. A decision works only through the buttons, not by changing `status` in the file.

## If something looks wrong

| You see | Do this |
|---|---|
| No News desk under More | Turn the extension on in Settings > Extensions, in this vault |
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

`tylog-upload.timer` copies the bot's records to Nextcloud every 5 minutes. These lines in the bot's `.env` connect it to TyLog: `TYLOG_MCP_CMD` (writes the records), `TYLOG_CHANNELS=1` (sends the channels) and `TYLOG_OUTBOX_REMOTE` (the Nextcloud folder with your decisions).

The file format is in the [News desk contract](plans/2026-12-14-news-desk/contract.md).
