# Bot vault contract, schema 1

A bot vault is a private directory of the bot's own that Anthorum mounts read-only. It needs `bot-vault.json` with integer `schema: 1`; `bot` (the bot's name) and unknown keys are optional and kept. Don't change a manifest with another schema. For records in the main vault use [the News desk contract](news-desk.md) instead.

**What the bot writes.** UTF-8 Typst notes under `items/`, source pages under `entities/` (kind `website`), with the managed header of [vault-format.md](../../vault-format.md). The path is `<directory>/<id>.typ`. An item id is `item-` plus the lowercase SHA-256 hex digest of the exact source link; a source id is `source-` plus the digest of the exact source name. A note is created once and never overwritten.

**What comes back.** Anthorum appends one JSON object per line to `outbox/decisions.jsonl`:

| Field | Value |
|---|---|
| `schema` | `1` |
| `id` | unique event id, the same one on a retry |
| `item_id` | the id of an exported item |
| `at` | UTC time, ISO 8601 |
| `action` | `accepted`, `rejected` or `dismissed` |

The writer keeps earlier rows and ends each with a newline. It writes one answer for an item and refuses a second, different one; an answered item is no longer asked, neither on the bot's page nor in Incoming. The bot reads the whole file again each time, skips rows that are broken, incomplete or name an unknown item, and keeps the first valid event of each id in its own state. It never deletes or rewrites the outbox. Decisions are advice: the bot decides what they change.
