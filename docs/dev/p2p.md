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
| Bluetooth between phones (Android) | `BluetoothSync.kt` (when), `BluetoothRadio.kt` (Android's radio), `BluetoothLink.kt` (pieces, port), `lib/p2p/bluetooth_sync.dart`, `lib/widgets/settings/bluetooth_tiles.dart` |
| Who has what: files that wait, the confirmation, the vault's id | `lib/p2p/sync_files.dart`, `sync_confirm.dart`, `lib/vault_id.dart` |
| Pair code, status and history on screen | `lib/p2p/pairing_code.dart`, `pair_hello.dart`, `sync_overview.dart`, `sync_attention.dart`, `sync_history.dart` |

## Names that must not change

These go over the wire. Renaming one cuts off every device that has not been updated, so they keep the old app name.

- Protocols: `tylog/dav/1` (files) and `tylog/pair/1` (pairing).
- Pair code: `TYLOG1` and then base32.
- Paths: `/tylog-vault-dav/`, `/tylog-share/`, `/tylog-drop/`, `/tylog-notify`, `/tylog-offer`, `/tylog-unpair`, `/anthorum-live`, `/anthorum-conflicts`, `/anthorum-confirm`, `/anthorum-upload/`.

## Pairing

A code holds the device's id, a secret and its addresses. It works once and for 10 minutes, and only while the page that shows it is open. After pairing, the scanning device asks the other whether it is let in (`/tylog-hello`, repeated for a few seconds) and says "Connected" only then. The scanning device waits 20 seconds for the showing one, then says what to do; an answer that still comes connects both. Closing the Share page waits for that answer. Connecting a device with a code ends an old pause of it on this device. Two day pages that meet for the first time are joined (`nextcloud_sync/day_join.dart`), and a page that is open takes what the other device wrote at once, unless it has unsaved typing. After pairing each side keeps the other's id in its list, and a password per vault and device in the system's password store. The list is checked for each new request, so a removed device is refused at once.

## Who syncs

In a pair only one device runs the sync: the one with the smaller node id. The other only serves, and sends `POST /tylog-notify` when it has a change. This way the two never write against each other. A device has one node id for all its vaults, and a front server chooses the vault by the name and password of the request.

## When it may sync

`lib/sync_when.dart` (`SyncWhen`) says whether sync may run by itself now, for paired devices and for Nextcloud. A person chooses it under When to sync, per kind of connection; `NetworkBridge.kt` says which one a phone has. By default nothing waits.

- While it waits, this device lets no other one in (`isHeld`, beside `isPaused`), or the one that runs the pair's sync would go on fetching. It is not a pause: nothing is written to the list of boxes, and Sync now or connecting a device opens that one box (`allow`).
- Timed sync opens for five minutes at :00 and :30, longer while something still moves. Two devices that both sync every 30 minutes therefore meet. When it opens, the device asks the others to sync even if it has nothing new.
- A time in which nothing synced comes back at the next half hour, also with "Once a day".
- When the connection changes to one that has to wait, a sync that runs by itself stops after the file it is at. One that a person asked for goes on.
- Without any network nothing waits, so Bluetooth works as before.
- With the app closed, Android's job for Nextcloud follows the same choice (`vault_service.dart`).

Compared with Syncthing-Fork (run conditions for Wi-Fi, metered Wi-Fi, mobile data and roaming, and a schedule of some minutes per hour): the same conditions, with one choice per connection instead of switches beside a schedule, and times that follow the clock.

## When it says "Synced"

Contact alone proves nothing, so both devices say "Synced" only after two messages around a run (`POST /anthorum-confirm`, JSON):

1. `{"step": "begin"}`: the serving device answers with a mark for this run (`run`) and remembers the time.
2. After a run in which no file failed: `{"step": "end", "run": …, "left": n, "vault": id}`. `left` counts the files that still differ: conflicts and files that wait for a faster line. The serving device answers `{"confirmed": true}`, or 409 when it does not know the mark (it restarted, another run began), a big file is under way or its vault has another id.

Only then does each side write to `vaults.json`, for that device: `coversTo` (changes made here up to this time were in the run; a later one waits), `left`, and `confirmedAt` when nothing was left. `lastSyncAt` stays the last contact.

- **An older app** answers 404, or lists the files without a `begin`. The other side writes `confirms: false`, and the screens say that Anthorum needs an update there. The files sync as before.
- **A device that is away** keeps its last confirmation. "Synced 3 days ago" is still true while nothing changed here; what changed since is counted as waiting.
- **What a device was asked to fetch** goes on waiting until the run ends. A page deleted on the serving device stands in `.anthorum/deleted_waiting.json` until then, because after a restart nothing else says that it was there.
- **Nextcloud** confirms what it has stored, not that another device fetched it. A vault with no paired device says "Saved to Nextcloud".
- **A person who only reads** a shared vault keeps changes on their own device on purpose; these do not count as left.

The vault's id (`_system/settings/vault-id.json`) is made before the first run with another device and syncs like any setting. When two devices make one at the same time, both keep the smaller. A copied folder has the id of the original.

Syncthing does it the same way: a remote device is "Up to Date" only by what that device itself announced ([completion](https://docs.syncthing.net/rest/db-completion-get.html)). We left out its numbered index of every change, because our record of each file (`sync_state.peer-….json`) already says what the other one had.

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

Devices on one network find each other there. Otherwise iroh tries a direct route and then a relay, and the status shows which one is used (`lan`, `direct`, `relay`, `bluetooth`, `offline`). `refused` is a device that answers and does not let this one in: it paused this one, or removed it. The Share page says "Connected" only after a first sync, and Sync now says which of these stopped it. A connection attempt ends after 30 seconds and begins anew after 5 and 15: a call that began before the other device was there hangs, also when it comes meanwhile. The first of its three tries goes to the relay that the address lookup names. The others also ask at every relay iroh has, because a network can block the lookup, or the one relay the other device is at; a relay that does not know the device costs one small answer. A sync first asks for 6 seconds whether the device answers; Sync now and the rounds of closed boxes, five minutes apart on a phone, wait for the whole attempt. Android tells only the app that its network changed, so `MainActivity.followNetwork` passes it to the node (`network_change`). A start that failed is tried again every 20 seconds while the box has devices. On Android `initP2p` has to run before the node starts.

## Bluetooth

Two paired Android phones that no network connects sync over Bluetooth while both have the app open. It is off until the switch in Settings > Sync > My other devices is on, on both phones. Android 10 or later; the Google Play build from Android 12 ([google-play.md](../google-play.md)).

- **The tunnel is the same.** For each paired phone the app opens a port on 127.0.0.1 (`BluetoothPeer`), and the tunnel takes it for one more address of that phone (`set_bridge` in `p2p_node.rs`). What it sends there is already encrypted and goes over Bluetooth in pieces. Who may connect, the sync and its conflict rules are therefore those of any other connection, and a device that is not paired gets no port.
- **Finding each other.** The phone with the smaller node id looks and connects, the other one calls out over Low Energy: our service id and a mark (`BluetoothTag`) made of its node id and the time, new every 15 minutes. Only a paired device can tell whose mark it is. Android's own pairing is not used.
- **Two kinds.** Low Energy (an L2CAP channel) finds the phone and carries text. Classic Bluetooth (RFCOMM) is faster, but Android hides the address it needs: "Use faster Bluetooth" on the device's page makes one phone visible for two minutes, the other one finds it by its name and remembers the address. From then on every Low Energy link changes to classic by itself. The port stays, so a transfer goes on.
- **When.** A link starts when no other route reached the phone for 25 seconds (3 without internet) and ends a minute after another route is in use. When both phones have internet and the tunnel still uses Bluetooth, the link rests for a minute, at most once in ten, so that the tunnel tries the network.
- **A slow line.** `NextcloudConfig.largestFile`: over Low Energy files up to 512 KB go, over classic up to 20 MB. Larger ones are left alone on both sides, count as not sent, and wait for a network. The list of files is packed, and is not sent again when nothing changed (`x-anthorum-listing`; an earlier version ignores the header). Android takes a megabyte into its buffers at once, so a sender waits for the other side to say what arrived.
- **Speed** is measured while bytes go and stands on the device's page. Between two emulators it says nothing about real phones.

Not there yet: with the app closed, passing changes on through a third person's phone other than by syncing with it, iPhone and computers.

## Testing

`BluetoothLinkTest.kt` plays two phones without a radio; `a_bluetooth_link_carries_the_tunnel_with_no_network` in the Rust tests gives each device a network of its own with nothing in it. Two emulators on one computer hear each other over Bluetooth, both kinds: `.github/workflows/bluetooth.yml` pairs two of them with only a relay between them, closes and opens both apps, changes their network, turns every network off and checks text, a phone that goes away, one page changed on both and a large file (`tool/bluetooth_two_phones.py`).


`test/p2p/` and `test/p2p_*` run without a network. The Rust side is tested with `cargo test` in `packages/typst_flutter/rust`.
