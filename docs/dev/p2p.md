# How paired devices sync

Two paired devices sync without a server in between. One device serves its vault as a small WebDAV server that only listens on itself, a tunnel carries the other device's requests to it, and that other device runs the same sync engine it uses for Nextcloud. Conflicts and deletions are therefore handled in one place, `lib/nextcloud_sync.dart`.

| Part | Code |
|---|---|
| Tunnel and pairing ([iroh](https://www.iroh.computer)) | `packages/typst_flutter/rust/src/p2p_node.rs`, `api/p2p_tunnel.rs` |
| Same functions in a build without it | `packages/typst_flutter/rust/src/p2p_stub.rs` (Cargo feature `p2p`, on by default) |
| One node per device, shared by all vaults | `lib/p2p/p2p_node.dart` |
| One vault: who syncs, when, with whom | `lib/p2p/p2p_service.dart` |
| The served vault | `lib/p2p/vault_dav_server.dart` |
| Pair code, status and history on screen | `lib/p2p/pairing_code.dart`, `sync_overview.dart`, `sync_attention.dart`, `sync_history.dart` |

## Names that must not change

These go over the wire. Renaming one cuts off every device that has not been updated, so they keep the old app name.

- Protocols: `tylog/dav/1` (files) and `tylog/pair/1` (pairing).
- Pair code: `TYLOG1` and then base32.
- Paths: `/tylog-vault-dav/`, `/tylog-share/`, `/tylog-drop/`, `/tylog-notify`, `/tylog-offer`, `/tylog-unpair`, `/anthorum-live`, `/anthorum-conflicts`.

## Pairing

A code holds the device's id, a secret and its addresses. It works once and for 10 minutes. After pairing each side keeps the other's id in its list, and a password per vault and device in the system's password store. The list is checked for each new request, so a removed device is refused at once.

## Who syncs

In a pair only one device runs the sync: the one with the smaller node id. The other only serves, and sends `POST /tylog-notify` when it has a change. This way the two never write against each other. A device has one node id for all its vaults, and a front server chooses the vault by the name and password of the request.

## The served vault

- Only paths that sync may touch are visible (`isSyncableVaultPath`). Anything else answers 403 or 404.
- Every request needs the password, because other apps on the device can reach a local port too.
- An ETag is size, time and a counter of the app's own writes. The time alone misses a same-size edit within one second on Android's folder access.

## Connection

Devices on one network find each other there. Otherwise iroh tries a direct route and then a relay, and the status shows which one is used (`lan`, `direct`, `relay`, `offline`). A connection attempt ends after 30 seconds. On Android `initP2p` has to run before the node starts.

## Testing

`test/p2p/` and `test/p2p_*` run without a network. The Rust side is tested with `cargo test` in `packages/typst_flutter/rust`. The feature `p2p-harness` adds a scratch transfer for measurements; `tool/assert_source_built.sh` fails a release that contains it.
