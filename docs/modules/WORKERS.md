# Workers: logic that runs outside Anthorum

A worker is a program that runs somewhere else (a bot on a lab machine, a
script on a desktop) and talks to a vault only through files. Anthorum never
runs a worker's code, and a worker never edits the user's notes. This keeps
extensions to data plus a built-in switch: the logic lives in the worker,
the vault stays plain files.

Worked examples: [workers/news-desk.md](workers/news-desk.md) (the Amadora
news bot, records in the main vault), [workers/feeds.md](workers/feeds.md)
(RSS and Atom, a vault of its own) and [workers/readings.md](workers/readings.md)
(readings from small boards, a vault of its own with no queue).
[workers/local-ai.md](workers/local-ai.md) is different: it does the app's own
jobs (screenshots, recordings, translations) on a tester's computer.

## Where the records live

| | A vault of its own | The main vault |
|---|---|---|
| Pick it when | The worker collects things: feeds, sensor readings, an archive. The default for a new worker | The records belong among the user's own pages, and every device must be able to decide |
| The app | Connects it read-only: Settings > Extensions > News desk > Add bot vault (computers only today) | Shows the records like any note |
| The worker writes | Files in its own folder | MCP `upsert_record` |
| Decisions | `outbox/decisions.jsonl` in that folder | `_system/outbox/<owner>/`, one file each |
| Example | Feeds | News desk |

The rules below are for both, except where they name a path.

### A vault of its own

```
bot-vault.json            {"schema": 1, "bot": "<owner>"}: what makes the folder connectable
items/item-<id>.typ       waits for the user: listed in Incoming, Accept or Reject
<any other folder>/*.typ  read-only records: search, Library, tables, graph
outbox/decisions.jsonl    written by the app only, one line per decision
.anthorum/                the worker's private state; sync leaves it alone
```

- **`items/` is a queue, not a store.** Every file in it stands in Incoming on
  the Journal, every day, until the worker takes it away. Keep it short, and
  put what needs no decision (a reading, an old item) in another folder.
- `<id>` has only letters, digits, `-` and `_`, and never changes for the same thing.
- A record imports `/_system/tylog.typ`, the helper every vault has. The
  worker ships no helper of its own.
- A decision line is `{"schema": 1, "id", "item_id", "at", "action"}` with
  `action` `accepted`, `rejected` or `dismissed`. Skip a line without its line
  break: it is still being written. The first decision on an item wins.
- The worker is the only writer of everything but the outbox, so copy the
  folder one way and the outbox the other way when it runs on another machine.
- **Handing something over:** a worker may add a new page to the user's
  vault for an accepted item. It creates the file once, without `owner`, under
  a name that is free, and never opens it again: the page is the user's.

## The rules

1. **Records are the worker's.** A worker writes its own records with MCP
   `upsert_record` ([../mcp.md](../mcp.md)), with `owner` set to the worker's
   name. Record files live under `notes/records/<kind>/<id>.typ`. Anthorum shows
   them but never writes into an owned record file. In a vault where agents
   only suggest changes, the user first allows the worker:
   `anthorum proposals <vault> mode propose --allow save_conversation,owner:<name>`.
   Without that, each upsert waits in Incoming.
2. **Decisions go through the outbox.** A user's change (approve, skip, edit
   a field) is a new JSON file, created once and never rewritten:
   `_system/outbox/<owner>/<yyyyMMddTHHmmss>-<id>.json`, with at least
   `schema`, a random `id`, `record`, `kind`, `action`, `at` and `from`. Two
   devices never edit the same file, so sync never conflicts.
3. **The worker applies each event once.** It reads the outbox on its own
   schedule, skips ids it has seen, ignores rows with another schema or an
   unknown record, never deletes outbox files, then upserts the record with
   the new values and the applied `decision_id`.
4. **Locked fields stay the worker's.** A field the worker measures
   (counts, activity, timestamps) is never sent back from Anthorum. The
   contract names, per field, who writes it.
5. **Anthorum shows "waiting" until it lands.** A decision counts as done once
   the record's `decision_id` equals the event id.
6. **First decision wins.** When the same item is decided in two places
   (Anthorum and a chat app), the first wins and the later one is kept on the
   record as `conflict`.

## Writing a new worker

- Pick a stable owner name and the record kinds you own; add the kinds to an
  ontology (`ontology.json` in a pack, see [PACK-SPEC.md](PACK-SPEC.md)).
- Write the contract as one page in `workers/`: records
  (who writes each field), outbox actions, schedule.
- If Anthorum needs screens for your records, that is a built-in extension:
  propose it in an issue first. Most workers need none, because records show
  in Library, search, tables and boards like any note.
- Keep requests slow and on change only; a worker that polls a free cloud
  service must state its requests per day.
