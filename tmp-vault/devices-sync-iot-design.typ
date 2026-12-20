#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "20261219-devices-sync-iot-design",
  title: "Devices, sync and IoT: future architecture and dashboard",
  kind: "research",
  date: "2026-12-19",
  tags: ("anthorum", "sync", "devices", "iot", "design"),
  aliases: ("Device sync design", "Devices and IoT design"),
  properties: (status: "proposal", master: "vault", updated: "2026-12-20 11:30"),
)

= Devices, sync and IoT: future architecture and dashboard

This note is the master copy. The repository keeps a copy in `docs/plans/2026-12-19-device-sync-iot-concept.md`. Concept screens are on the FigCraft Alternatives page (`devsync_*` specs). Nothing here is built yet.

== Short answer

Every device has a key and one of three roles: *peer* (full Anthorum app), *hub* (always on, stores and forwards: old phone, Pi), *leaf* (ESP32, camera: sends only). Data travels in three lanes: notes, streams (sensor readings) and media. Readings stay plain files in the vault, so a correction is a new line that points at the old one. The dashboard answers three separate questions per device: is it reachable, has my data arrived, is its newest reading fresh. First to build: device jobs with fallback, then device kind and delivery receipts. Sensors come later.

Input: ChatGPT study "Anthorum Device Sync UX" (19 Dec), Anthorum code at main a298b59, research on iroh, Zenoh, Reticulum, Espressif mesh, W3C SOSA.

== Today's sync and where it breaks

Each device runs one iroh node with one key for all vaults. Paired devices reach a small WebDAV server per vault through a tunnel; the Nextcloud sync code moves the files. The devices screen reads `SyncOverview`.

#table(
  columns: (1fr, 1fr, 1fr),
  [*The code knows*], [*It does not know*], [*Effect*],
  [Last sync time and route per device], [Whether the other side confirmed each change], ["Synced" while the PC still misses files],
  [Pending count, open vault only], [Pending for closed vaults], [Mac shows nothing to send, PC is behind],
  [Link kinds: sync, share to, share from], [Device kind (phone, Pi, sensor)], [No place for a sensor or camera],
  [Whole vault per pairing], [Which collections a device should get], [Phone bridged PC and Mac vaults on 17 Dec],
  [Last error text], [What is still unknown], [Freeze at sync finish has no explanation],
)

== Three device roles

- *Peers*: write notes, run agents and heavy work, keep full copies, sync directly with each other (MacBook, Studio PC, Nothing Phone).
- *Hubs*: always on; collect readings, keep what offline peers missed, sign readings for their leaves (old P30, Raspberry Pi).
- *Leaves*: readings and media go up, settings come down; never write notes (ESP32 sensor, camera, later LoRa node).

A role says what a device may do, not what hardware it is.

== Three kinds of data

#table(
  columns: (auto, 1fr, 1fr, 1fr),
  [*Kind*], [*Shape*], [*Sync rule*], [*Freshness question*],
  [Notes], [Typst files edited in place], [Files with revisions; two edits of one paragraph keep both], [Did every device get my edit?],
  [Streams], [One file per sensor per day, lines only added], [Append only; send missing lines], [When was the newest reading measured?],
  [Media], [Large blobs written once], [Content hash, verified transfer], [How many of N files arrived?],
)

Stream file: `streams/<device>/<sensor>/2026-12-19.jsonl`, one JSON line per reading with `t` (measured), `rx` (received by hub), value, unit and id. A SQLite index is rebuilt locally and never synced. Notes only quote streams, for example a daily report line with a link to the reading id.

== Corrections of sensor data

A wrong reading is never edited or deleted. A correction is a new line with `fix` (the id it corrects), the new value or null, `why` and `by`. It reaches every device like any new line. People, agents (as proposals) and calibration rules can correct. Readers see the corrected value with a mark that opens the original. Names follow W3C SOSA (phenomenon time vs result time). This is the same rule the thesis uses: corrections travel, originals stay traceable.

== Transports and mesh

#table(
  columns: (auto, 1fr, 1fr),
  [*Option*], [*State (19 Dec 2026)*], [*Use*],
  [iroh], [1.0 since 15 Jun 2026, stable wire; Swift, Kotlin, Python, Node], [The one peer and hub layer (already in the app)],
  [Zenoh + zenoh-pico], [1.10 (Aug 2026); `zenoh_dart` only 0.2], [Future leaf protocol, no broker],
  [MQTT], [Mature, needs a broker], [First sensor prototype only],
  [ESP-NOW], [Under 10 ms within 150 m, under 100 nodes], [Battery sensors near a hub],
  [ESP-Mesh-Lite], [Wi-Fi mesh with IP, up to 20 Mbps], [Cameras or many nodes],
  [Thread / Matter], [Needs a border router], [Only for bought smart-home sensors],
  [Reticulum / Sideband], [Off-grid LoRa; 20+ sensor types], [Reference only],
)

An old phone fits as a hub: Wi-Fi, Bluetooth, camera, mic, GPS, motion and light sensors, battery as UPS. It needs a foreground service and a charger.

== Dashboard

One row per device with three columns: *Connection*, *Data*, *Freshness*. Details open on select. A problem rises to a banner with its fix. Views: Devices, Jobs, Collections, Activity, later Network.

Labels say only what the app can prove: Saved here; 4 notes queued for Pi; Checking for changes; 3 of 5 photos sent; Waiting for Studio PC; Journal synced with Pi; Paused on this phone; 2 versions of Bench notes; Reading overdue, 18 min; Reading flagged. Colour always with text; every count opens its items.

Pairing links devices only. After pairing the app asks which collections to share and whether to include old data. Joining a non-empty vault asks: merge or new vault.

== Sync rules for the redesign

+ One key per device, a `kind` and `expectedEvery` per device.
+ Receipts, not guesses: per peer and collection, the last revision the peer confirmed. "Synced" only from a receipt.
+ Pending for every vault.
+ Collections, not whole vaults.
+ Lanes by data kind: a photo batch never blocks a note.
+ Store and forward through hubs; later an introducer hub.
+ Leaves never write notes.
+ Explain the unknown: show the last confirmed transfer.

== Device jobs and fallback

Decided by the owner: build this before sensors. The backup takes over by itself, without asking, and logs it in Activity (20 Dec 2026). The priority list has any number of devices.

+ *Capabilities*: each device announces local model, GPU, mic, camera, always on, battery, send only. An ESP32 is send only: no jobs, only ping and status.
+ *Jobs*: `_system/settings/jobs.json` lists each job with devices in order. Screenshots: Studio PC, then MacBook, then Archive Pi. Audio: MacBook, then Studio PC.
+ *Lease*: the running device writes a heartbeat every minute. After the job's limit (for example 10 min) the next device takes the lease. The first takes the job back when it returns.
+ *No double work*: each item is marked done by whoever processed it.
+ Replaces today's single `tasks.screenshots.host` in `ai.json`.

=== Memory server for other people and cloud agents

Local agents on each computer read that computer's copy, so they need no server. Cloud agents (claude.ai, phone apps) need one reachable address, so serving memory is one more job in the same list as audio and screenshots (owner, 20 Dec 2026).

- *Job "Memory server"*: ordered devices with the same self-acting fallback, for example Studio PC, then Archive Pi.
- *Who can serve*: only always-on devices that can expose HTTPS (Tailscale Funnel today). A laptop or a sensor is greyed out.
- *Use Anthorum relay*: shown greyed as "later", for people without an always-on device.

Three levels for any user:
+ Local agents only: `anthorum agents install` connects Claude Code, Codex, pi and Hermes on each computer. Works for everyone.
+ Own server: one always-on device runs the Memory server job behind Tailscale Funnel; cloud agents reach it over HTTPS with sign-in.
+ Hosted relay (later, optional): Anthorum passes requests to the user's own device; the vault stays on the user's devices.

== Agent memory on several computers

Agent memory is vault files (decisions in `_system/decisions/facts.jsonl`, notes), so it syncs like any note. Each computer's agents read their local copy through that computer's Anthorum MCP server.

+ Memory files only gain lines, so two computers merge line by line.
+ Every recall says how fresh it is, from the sync receipts.
+ When a sync brings changed memory files, the MCP server tells running agents to read again.
+ Agents propose, the owner decides on any computer; every agent sees the same accepted set.

== Link to the thesis

Sensors are one more writer to the human-owned plain-file archive: readings are files, corrections are traceable lines, agents read the same files as people. IoT stays an example use case, not the thesis topic. The MSc test stays PC plus phone.

== Open questions

- Readings in the vault as plain JSONL files? Suggested: yes.
- First leaf protocol? Suggested: MQTT on the old P30, then Zenoh.
- Devices core or extension? Suggested: device list, receipts and jobs in core; hubs, leaves and streams in the Devices extension.

== Sources

- iroh 1.0: https://iroh.computer/blog/v1
- Zenoh 1.10: https://zenoh.io/blog/2026-08-17-zenoh-1.10/
- Espressif mesh comparison: https://docs.espressif.com/projects/esp-techpedia/en/latest/esp-friends/solution-introduction/mesh/mesh-comparison.html
- Sideband / Reticulum: https://github.com/markqvist/Sideband
- W3C SOSA/SSN: https://www.w3.org/TR/vocab-ssn-2017/
- Old Android phones as sensors: https://botmonster.com/smart-home/repurpose-old-android-phones-home-sensors-dashboards/
