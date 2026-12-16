# Workers: logic that runs outside Anthorum

A worker is a program that runs somewhere else (a bot on a lab machine, a
script on a desktop) and talks to a vault only through files. Anthorum never
runs a worker's code, and a worker never edits the user's notes. This keeps
extensions to data plus a built-in switch: the logic lives in the worker,
the vault stays plain files.

Worked example: the News desk and the Amadora news bot,
[workers/news-desk.md](workers/news-desk.md).

## The rules

1. **Records are the worker's.** A worker writes its own records with MCP
   `upsert_record` ([../mcp.md](../mcp.md)), with `owner` set to the worker's
   name. Record files live under `notes/records/<kind>/<id>.typ`. Anthorum shows
   them but never writes into an owned record file.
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
- Write the contract as one page next to `workers/news-desk.md`: records
  (who writes each field), outbox actions, schedule.
- If Anthorum needs screens for your records, that is a built-in extension:
  propose it in an issue first. Most workers need none, because records show
  in Library, search, tables and boards like any note.
- Keep requests slow and on change only; a worker that polls a free cloud
  service must state its requests per day.
