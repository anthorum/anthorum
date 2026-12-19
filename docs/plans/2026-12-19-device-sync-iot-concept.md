# Devices, sync and IoT: concept (2026-12-19)

Design only; nothing here is built. Full write-up with sources:
[Devices, sync and IoT: future architecture and dashboard](https://claude.ai/artifact/MpKAFjSVv4xWnDz5hUimmx).
Input: the owner's ChatGPT study "Anthorum Device Sync UX" (Tailscale, Syncthing, Resilio, Dropbox, Obsidian Sync,
Signal and ThingsBoard patterns).

## Proposal

- Every device has a key and a role: **peer** (full app), **hub** (always on, stores and forwards: old phone, Pi),
  **leaf** (ESP32, camera: sends only, never writes notes).
- Three data lanes: notes (files that merge), streams (sensor readings, append-only
  `streams/<device>/<sensor>/<day>.jsonl` in the vault), media (verified blobs).
- A correction of a reading is a new line that points at the old one; the original stays.
- The devices screen keeps Connection, Data and Freshness apart. Labels say only what the app can prove
  ("Saved here", "Waiting for Studio PC", "Journal synced with Pi", "Reading overdue · 18 min").
- Sync rules for the redesign: receipts per peer and collection, pending for every vault, pairing links devices and
  sharing picks collections, a `kind` and `expectedEvery` on the device record.
- Transports: iroh 1.0 between peers and hubs; Zenoh-pico (MQTT first) between hubs and leaves.

## Concept frames

FigCraft page Alternatives, slots 44-57, specs `design/figcraft/specs/alternatives/devsync_*` (light and dark):
Devices (phone), Devices wide (desktop table), Sensor detail, Correct reading, Collections, Activity,
Share after pairing. They have no code yet, so they are not in `screens.json`; when a screen is built, its frame
moves to its page and joins `screens.json` and a screen test as usual.
