# AI setups as packs, and family AI on the owner's machine

Andre (2026-12-15 15:02): share AI settings as a package too, so mama and
papa get the family tree plus settings that process their screenshots on
Andre's unsloth machine; keep a library of settings as modules.
Decision record: openlabtwin 0059. Tasks: AIP in `activity-plan.md`.

## Part 1: AI setup packs (built, AIP.1-AIP.3)

An AI setup is an ordinary `.tylogpack` whose only file is
`settings/ai.json`, a piece of `_system/settings/ai.json`:

- `connections`: servers by id, `url`, `label`, `kind`, `cloud`. Address
  only: a login in the URL, a query string, or any field or value that looks
  like a key, token or password rejects the pack. Each device keeps its own
  keys (`lib/ai/api_keys.dart`).
- `tasks`: per task (`transcribe`, `translate`, `articles`, `screenshots`,
  `enrich`, `phrases`), only the routing fields: `quality`, `model`,
  `connection`, `mode`, `time`, `host`, `priority`, `fallback_connection`,
  `slm` (per class). Worker state, heartbeats and `_written_by` never travel.

Install merges the piece into the vault's AI settings (the device-only
`ai.local.json` when it exists) and records each value it replaced in
`_system/modules/<id>.json` (`aiSettings`). Uninstall puts the old values
back where they still hold what the pack set; a value changed by hand after
the install stays. An upgrade takes back the old version's values first.
Several setups stack ("Screenshots on Andre's PC", "Transcribe Russian",
"Translate RU to PT") and come off one by one; all show in the one
Installed list. Every AI setup `requires.builtin: ["ai"]`.

Make one: `tylog ai-pack <vault> <id> <name> <out.tylogpack>
[--connections a,b] [--tasks screenshots,transcribe]`. Install it like any
pack; the date picker is the confirm step and names the servers it brings.

## Part 2: family AI on the owner's machine (planned, AIP.4-AIP.8)

A pack alone does not help mama and papa: their phones are not on Tailscale
and hold no keys, so a server address of Andre's PC is unreachable for them.
The family share already pairs their devices with Andre's (live P2P, PR 134),
so the work travels over that link instead:

1. Owner: a live share gets "Process their screenshots on my AI" (per
   share, off by default). Their devices may then POST images to
   `/tylog-drop/<share-id>` on the owner's device; nothing else opens, the
   same recipient check as `/tylog-share/` applies, size and type are capped.
2. Drops land in `_system/drops/<share-id>/<recipient>/` in the owner's vault
   (synced, not indexed), so the screenshots host (the PC with unsloth)
   processes them with the owner's own servers and keys.
3. Results are written to `_system/drops-out/<share-id>/<recipient>/` as
   screenshot notes, never into the owner's own notes, and served back on
   the recipient's next "Check for updates" (same path as share updates).
4. Recipient: an AI setup pack with `screenshots.via: "share:<id>"` turns on
   sending; the phone's Screenshots inbox sends new screenshots when on
   Wi-Fi, and imports the finished notes into their own vault.
5. Later: audio transcription by the same route.

Tasks AIP.4-AIP.8 below. Device checks need two phones (a recipient Android
and the owner's PC online).
