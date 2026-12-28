# How paired devices sync

Two paired devices sync without a server in between. One device serves its vault as a small WebDAV server that only listens on itself, a tunnel carries the other device's requests to it, and that other device runs the same sync engine it uses for Nextcloud. Conflicts and deletions are therefore handled in one place, `lib/nextcloud_sync.dart`.

| Part | Code |
|---|---|
| Tunnel and pairing ([iroh](https://www.iroh.computer)) | `packages/typst_flutter/rust/src/p2p_node.rs`, `api/p2p_tunnel.rs` |
| Same functions in a build without it | `packages/typst_flutter/rust/src/p2p_stub.rs` (Cargo feature `p2p`, on by default) |
| One node per device, shared by all vaults | `lib/p2p/p2p_node.dart` |
| One vault: who syncs, when, with whom | `lib/p2p/p2p_service.dart` |
| The served vault | `lib/p2p/vault_dav_server.dart` |
| Big files that are only partly here | `lib/p2p/partial_files.dart` |
| Pair code, status and history on screen | `lib/p2p/pairing_code.dart`, `pair_hello.dart`, `sync_overview.dart`, `sync_attention.dart`, `sync_history.dart` |

## Names that must not change

These go over the wire. Renaming one cuts off every device that has not been updated, so they keep the old app name.

- Protocols: `tylog/dav/1` (files) and `tylog/pair/1` (pairing).
- Pair code: `TYLOG1` and then base32.
- Paths: `/tylog-vault-dav/`, `/tylog-share/`, `/tylog-drop/`, `/tylog-notify`, `/tylog-offer`, `/tylog-unpair`, `/anthorum-live`, `/anthorum-conflicts`, `/anthorum-upload/`.

## Pairing

A code holds the device's id, a secret and its addresses. It works once and for 10 minutes, and only while the page that shows it is open. After pairing, the scanning device asks the other whether it is let in (`/tylog-hello`, repeated for a few seconds) and says "Connected" only then. The scanning device waits 10 seconds for the showing one, then says what to do; an answer that still comes connects both. Two day pages that meet for the first time are joined (`nextcloud_sync/day_join.dart`), and a page that is open takes what the other device wrote at once, unless it has unsaved typing. After pairing each side keeps the other's id in its list, and a password per vault and device in the system's password store. The list is checked for each new request, so a removed device is refused at once.

## Who syncs

In a pair only one device runs the sync: the one with the smaller node id. The other only serves, and sends `POST /tylog-notify` when it has a change. This way the two never write against each other. A device has one node id for all its vaults, and a front server chooses the vault by the name and password of the request.

## The served vault

- Only paths that sync may touch are visible (`isSyncableVaultPath`). Anything else answers 403 or 404.
- Every request needs the password, because other apps on the device can reach a local port too.
- An ETag is size, time and a counter of the app's own writes. The time alone misses a same-size edit within one second on Android's folder access.

## Big files

A file of 4 MB or more goes on where it stopped when the connection breaks, also in the next sync.

- To the device that serves: `HEAD /anthorum-upload/<SHA-256>` says how many bytes it has, a `PUT` there adds the rest, and the file's own `PUT` with no body puts it in place after the hash is checked. A device with an earlier version answers 404 and gets the file in one piece.
- From it: an ordinary `GET` with `Range` and `If-Range`. An earlier version sends the whole file again.

What is there so far lies in the app's own folder (`partial`), never in the vault, and is deleted when the device is removed, or after three days without a new try. The last step still reads the whole file into memory.

The device that serves sees only requests. While a big file is under way, and for a minute after a break, it counts as syncing: the Devices page says so, and the device is marked as synced only when the file is in place.

## Connection

Devices on one network find each other there. Otherwise iroh tries a direct route and then a relay, and the status shows which one is used (`lan`, `direct`, `relay`, `offline`). A connection attempt ends after 30 seconds. On Android `initP2p` has to run before the node starts.

## Testing

`test/p2p/` and `test/p2p_*` run without a network. The Rust side is tested with `cargo test` in `packages/typst_flutter/rust`.
