# Feeds contract, schema 1 (RSS and Atom → a vault of their own)

`tool/feeds_worker.py` reads RSS and Atom feeds and writes each item as a note in a vault of its own, which Anthorum connects read-only. An item you accept is copied into your own notes. There is no reader screen: the items use Incoming, search and the Library. The general rules are in [WORKERS.md](../WORKERS.md), "A vault of its own".

```
python3 tool/feeds_worker.py add ~/Documents/Anthorum/Feeds https://example.org/feed.xml --tag lab
python3 tool/feeds_worker.py import ~/Documents/Anthorum/Feeds subscriptions.opml
python3 tool/feeds_worker.py run ~/Documents/Anthorum/Feeds --notes ~/Documents/Anthorum/MyVault
python3 tool/feeds_worker.py keep ~/Documents/Anthorum/Feeds <item id or link>
python3 tool/feeds_worker.py list ~/Documents/Anthorum/Feeds
```

It needs Python 3.11 or newer and nothing else. `import` reads the OPML file every feed reader can export; its folders become tags. An entry that is no web address is named and left out.

## Set up

1. `add` the first feed. This makes the folder; it must be new or empty.
2. `run` it once, then connect it in Anthorum on a computer: Settings > Extensions > News desk > Add bot vault (turn News desk on first).
3. Run it every 15 minutes from a timer (launchd, systemd or Task Scheduler), one run at a time. A run asks only the feeds that are due.

The phone app can't connect a folder yet, so decisions are made on a computer; the pages you kept reach every device with your own vault's sync.

## An item's way

| Step | Where the file is | `status` |
|---|---|---|
| New | `items/`, shown in Incoming | `waiting` |
| Accept | moves to `older/`; the next run with `--notes` writes the copy | `kept` |
| Reject or Dismiss | deleted, and never comes back | |
| Newer items of the same feed push it out (5 wait per feed) | `older/`, still found by search; `keep` still works | `older` |
| 30 days after it was read, not kept | deleted | |

A feed's first run takes its 10 newest items, not its whole history.

The copy is a new page in the `notes` folder of `--notes`, named after the item, with `link`, `source`, `author`, `published` and the feed's tags. It has no `owner`: change, move or delete it as you like, the worker never opens it again. Without `--notes` an accepted item waits in `older/` until a run has it.

## Files

| File | Written by | Holds |
|---|---|---|
| `bot-vault.json` | worker, once | `{"schema": 1, "bot": "feeds"}` |
| `feeds.json` | you, and `add` or `import` | the feeds, below |
| `items/`, `older/` | worker | one `feed-item` note per item: `item-<sha256 of its link>.typ` |
| `entities/` | worker, once per feed | a `website` note per feed; items link to it, so the graph joins them |
| `outbox/decisions.jsonl` | Anthorum | your decisions |
| `.anthorum/feeds-state.json` | worker | when to ask next, what it has seen. Without it each feed counts as new |

```json
{"schema": 1, "keep_days": 30, "feeds": [
  {"url": "https://example.org/feed.xml", "name": "Example", "tags": ["lab"], "interval": 60, "waiting": 5}]}
```

Only `url` is needed. `interval` is in minutes, at least 15. `waiting: 0` sends a feed's items straight to `older/`: search only, nothing in Incoming. `keep_days: 0` deletes nothing.

`feed-item` properties, all written by the worker: `owner` (`feeds`), `status`, `feed` (link to the feed's note), `link`, `author`, `published`, `fetched_at`; after a decision `decision_id`, `decided_at`, and `kept_as` (the id of your page).

## Requests

- One request per feed and hour by default: 24 a day per feed, 96 at the shortest interval. No other service is called, and articles are not fetched.
- `ETag` and `Last-Modified` are sent back, so an unchanged feed costs one empty answer.
- A longer `Cache-Control: max-age` or `Retry-After` is respected, up to a day. A failing feed waits twice as long each time, up to a day. A feed that answers 410 (gone) is not asked again.

## Safety

- A feed is a stranger's text: it is written as plain text with every Typst sign escaped, without scripts or pictures, and only `http` and `https` links are kept.
- A feed's address can hold a private key. It stays in `feeds.json` and the state file and is never printed or written in a note.
- The worker refuses a folder it did not make.

## Limits

- A feed with broken XML is reported and skipped, not repaired.
- An item is not updated when its feed changes the text later.
- On another machine, copy the folder to your devices one way and `outbox/` back the other way, as for the news bot; `--notes` then points at a folder that reaches your vault's root. Nothing is installed on the news bot's machine yet.

## Compared with (2026-12-24)

| Tool | What it does | Taken | Left |
|---|---|---|---|
| [Miniflux](https://github.com/miniflux/v2) (Apache-2.0) | A feed reader on a server | OPML import, scripts stripped, conditional requests | The reader, its database, full article download, filter rules, JSON Feed |
| [rss2email](https://github.com/rss2email/rss2email) (GPL-2.0) | Sends each new item by mail, run from a timer | One run per timer, a list of seen items; its first run can send everything, so ours takes 10 | Mail |
| [RSS Reader for Obsidian](https://github.com/joethei/obsidian-rss) (GPL-3.0) | Reader inside the notes app; makes a note from an article | The properties a kept note has; feed text never runs as code | The reader screen, templates |
| [Vault Feed Reader](https://github.com/kywk/obsidian-feed-reader) (MIT) | Same, with the list of feeds as a file in the vault | The list as a file | Favourites and read-later lists: Incoming does this |
| [feedparser](https://github.com/kurtmckee/feedparser) (BSD) | Python parser that repairs broken feeds | Nothing | A package to install; worth it if real feeds fail |

Request rules follow [ctrl.blog on feed caching](https://ctrl.blog/entry/feed-caching) and the [feed2exec list](https://gitlab.com/anarcat/feed2exec/-/issues/34). Only public descriptions were read; no code was copied.
