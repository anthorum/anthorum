# News desk contract, schema 1 (Anthorum ⇄ news bot)

The News desk extension (built-in `news`, off by default) shows a bot's records and sends the user's decisions back. The bot owns its records; Anthorum never edits a record file. Every user decision is a new file in the outbox, which the bot reads and applies, then writes the record again. This replaces the advisory `outbox/decisions.jsonl` of [bot vault contract v1](../../plans/2026-11-05-bot-vaults/contract-v1.md) for records in the main vault.

## Records (bot → vault)

Written with MCP `upsert_record` ([docs/mcp.md](../../mcp.md)), owner = the bot's name (`amadora-news`). The record files reach the synced vault one way (rclone copy), so a field the user changes is never written into the file by Anthorum. When a record changed both on Nextcloud and on a device (the device got an older copy from a paired device), Nextcloud sync keeps the Nextcloud copy without asking, as long as both copies name the same `owner` (`agentRecordFromServer` in `lib/nextcloud_sync/conflict_store.dart`).

`news-item`, `notes/records/news-item/<id>.typ`:

| Property | Meaning |
|---|---|
| `status` | `pending`, `queued`, `published`, `skipped` |
| `source`, `link`, `drafted_at`, `decided_at`, `reason`, `note` | as today |
| `decided_from` | `telegram` or `tylog`, once decided |
| `decision_id` | the outbox event the bot applied (Anthorum decisions only) |
| `conflict` | set when a later decision lost to an earlier one, e.g. `tylog skip lost to telegram publish` |

`reason` carries `duplicate` or `error` for those skips.

`channel`, `notes/records/channel/<id>.typ`, id `channel-<slug>`:

| Property | Written by |
|---|---|
| `platform` (`telegram`, `site`, `youtube`, `instagram`, `facebook`, `tiktok`, `x`, `reddit`) | bot |
| `url` | bot |
| `found_via`: link to the channel it was found through, `[[channel-x\|Title]]` (draws the Graph edge) | bot |
| `found_by` (`cites`, `forward`, `peer link`, `tag search`, `manual`) | bot |
| `subscribers`, `posts_per_week`, `mention_rate`, `last_post_at` | bot (locked) |
| `tags` (list), `language`, `place` | bot, user edits via outbox |
| `status` (`found`, `watching`, `trial`, `active`, `disabled`, `rejected`) | user via outbox |
| `source`, `monitor`, `archive`, `competitor` (`"true"`/`"false"`) | user via outbox |
| `activity` (`active`, `quiet`, `dormant`, `failing`, `unknown`), `drafted`, `published`, `failures`, `reason` (why a feed is off), `found_at` | bot (locked) |
| `decision_id` | the last outbox event applied |

Ids: `channel-<name>` for feeds, `channel-tg-<handle>` for Telegram peers, `channel-<host>` for candidates. Tags go in the `tags` property as a list; the note-level tags stay empty.

## Outbox (Anthorum → bot)

One JSON file per decision, created once and never rewritten, so two devices never edit the same file:

`_system/outbox/<owner>/<yyyyMMddTHHmmss>-<id>.json`

```json
{"schema": 1, "id": "9f0c…32 hex", "record": "amadora-1659", "kind": "news-item",
 "action": "queue", "at": "2026-12-14T22:40:00Z", "from": "tylog"}
```

`action` for `news-item`: `publish`, `queue`, `skip`, `duplicate`, `error`; `error` may carry `"reason": "typo" | "location" | "other"` (default `other`). For `channel`: `set`, with `fields` holding only the changed user fields, for example `{"status": "watching", "monitor": "true", "tags": ["cultura"]}`.

Corrections: `edit` carries `"text"` (the corrected post without its source line, at most 3500 characters) and may carry `"then": "publish" | "queue"`; `reopen` brings a skipped, expired or reported (`error`) draft back to `pending` as it was. Both work on a `skipped` record as long as the bot still has its text (an `edit` also reopens it), and `edit` on a `queued` one, which keeps its place. The bot keeps the source line, and the tags when the text has none. A refused edit comes back with the event's `decision_id` and a `conflict`. A name spelled differently in the corrected text becomes a rule for the bot's next and waiting drafts.

On a pending story the peek shows **Publish** and **Edit**; `duplicate` is **Already posted**, `error` is **Report a mistake…**, `skip` is **Skip this story** and `queue` is **Put in the queue** (only when Publish posts at once), all in the ⋮ menu. The Publish button writes `queue` unless the vault setting `_system/news-desk.json` says `{"publish": "now"}` (default `queue`). The bot may still treat `publish` as queue + Undo.

The bot answers an Anthorum queue by editing the Telegram draft to say it was queued from Anthorum, with an unqueue button.

Bot rules: every 5 minutes, pull the folder (rclone copy from `TyLogVault/_system/outbox/<owner>/`), handle each unseen `id` once, ignore rows with another schema or an unknown record, never delete outbox files. First decision per draft wins, Telegram or Anthorum; a later one is kept as `conflict` on the record. After applying, upsert the record with the new values, `decided_from: tylog` and `decision_id`.

Anthorum labels `skip` as **Skip this story** (the bot never posts a skipped story); while the bot has not applied it, the peek offers **Undo**, which sends `reopen`. A channel's **Remove channel** sends `set` with `status: rejected`, and its Undo sends the status it had. Nothing is deleted, so the bot cannot add a skipped story or removed channel back.

Anthorum shows a decision as "waiting for the bot" until the record's `decision_id` equals the event id (or, for a news item, its status is no longer `pending`; `edit` and `reopen` also wait while it is `queued` or `skipped`).
