# Devices dashboard at Syncthing's level: plan (DD, 2026-12-24)

Why and what: `docs/research/2026-12-24-syncthing-dashboard.md`. Tasks: tracker section DD.

## Rules

- Nothing in DD.1 to DD.6 changes which files sync, when, or how. A failure to read or write history never fails a sync.
- Labels say only what this device knows. Until receipts (SR.5) exist, no text claims that another device holds a file. "Synced 4 min ago" is allowed: that is when an exchange finished.
- Simple by default: IDs, routes, sizes and paths appear only on a device's or vault's page. No stacked rows of buttons.
- Design system components and tokens only (`docs/design-system.md`). Lists of files are `ContentList`.
- Names and vaults in tests are made up.

## DD.1 History: `lib/p2p/sync_history.dart`

```dart
enum SyncChangeKind { changed, deleted, renamed, conflict }

class SyncChange {
  const SyncChange({required this.at, required this.path, required this.kind,
      required this.incoming, this.remote});
  final DateTime at;        // UTC
  final String path;        // vault path
  final SyncChangeKind kind;
  final bool incoming;      // true: it came to this device
  final String? remote;     // the other device's node id; null: Nextcloud/WebDAV
  Map<String, Object?> toJson();
  static SyncChange? fromJson(Object? json); // null when damaged
}

/// Adds [changes] to `.anthorum/sync_history.jsonl` of the device-local storage.
Future<void> appendSyncHistory(Vault vault, List<SyncChange> changes);
/// Newest first. Damaged lines are left out; a missing file is an empty list.
Future<List<SyncChange>> readSyncHistory(VaultStorage storage);
```

- Keep the newest 5,000 lines; trim only above 6,000. No changes, no write. Writes of one vault run one after another, so two at once lose nothing.
- Recorded by `NextcloudSync.sync` once per run, on success, failure and cancel, only for files really moved so far. The quick push path makes no `decisions`: its files must be recorded too. `remote` is `config.peerId`.
- The serving side: a device that only answers never runs the sync, so `VaultDavServer` gets an optional callback `onServed(String user, String path, SyncChangeKind kind)` after a successful PUT, DELETE or MOVE by a paired device; `P2pService` collects these and writes them two seconds after the last one, and on stop.
- Left out: the app's own files (`isDeviceScopedVaultPath`, `_index/`, `_system/index/`, `_system/revisions/`, `.anthorum/`).
- Tests: `test/p2p/sync_history_test.dart` and one sync run in each direction with the fakes of `test/p2p_peer_sync_test.dart`.

## DD.2 What needs you and honest states: `lib/p2p/sync_attention.dart`, `lib/p2p/sync_overview.dart`, `lib/widgets/settings/sync_overview_page.dart`

```dart
enum SyncAttentionKind { conflicts, failed, offer, storage, skippedNames, neverSynced, longUnseen, twin }

class SyncAttention {
  final SyncAttentionKind kind;
  final String title;     // "2 conflicts in Journal"
  final String detail;    // what it means and what a tap does
  final String? vaultId, nodeId;
  final PendingVaultOffer? offer;
}

List<SyncAttention> syncAttention(SyncOverview data, {
  Map<String, String> failed, Map<String, int> conflicts,  // by vault id
  List<String> skippedNames, bool storageHealthy, required DateTime now});
```

- Order as in the enum. `longUnseen`: not synced for 7 days and not paused. `neverSynced`: paired over an hour ago without one sync. `twin`: two devices with one name; the older one was probably reinstalled.
- The page: a "Needs you" list on top, one `AppTile` per item, at most three and then "Show all"; the offer card moves in there. A tap goes to the fix (conflicts and storage: the Sync page; failed and devices: that page; offer: its sheet). Nothing to do: no list at all.
- The top card's title: "Syncing", "Needs you", "N changes waiting", "Not synced yet", "Paused", "Only on this device", else "Synced <when>" from the oldest latest sync among the vaults that have devices. "Up to date" goes away.
- A device card has the lines Connection ("Online · on this network", "Not reachable · last seen 10:42", "Paused") and Data ("3 changes waiting", "Synced 4 min ago", "Last try failed: ..."), then tags and vaults. The ID leaves the card, except on twins.
- The app bar gets an Activity button (`SyncActions.openActivity`, null hides it) beside +. Leaving and coming back refreshes; while the page is open the data reloads after each finished sync and connections are checked again every 60 s.
- Closed vaults: `SyncOverview.build` takes `pending` as vault id -> node id -> count and `errors` as vault id -> node id -> text. `_syncClosedVault` in `lib/app_mobile/p2p_flow.dart` keeps its last failure instead of dropping it; an unreachable device is not a failure.

## DD.3 Activity: `lib/widgets/settings/sync_changes_page.dart`

- `SyncChangesPage({load, deviceNames, vaultNames, onOpen, nodeId, vaultId})`: history of all vaults, newest first, with `ContentList`. Name = the note's title when known, else the file name; fields Device, Vault, What ("Received", "Sent", "Deleted here", "Deleted there", "Renamed", "Conflict"), Time. Chips: Device and What. Opened from a device or vault, it starts with that filter.
- A tap opens the note when its vault is open and the file exists; else a line says which vault to open.
- Empty: "No changes yet", with the hint that history starts with this version.

## DD.4 Device and vault pages: `lib/widgets/settings/sync_detail_pages.dart`, `lib/widgets/settings/sync_waiting_page.dart`

- Device: section Waiting (count, opens the list of files), Activity (opens DD.3 filtered), Details: ID with Copy, connection now and at the last sync, last seen, paired since. Sync now works for every vault the two share.
- Vault: Files ("4,870 files · 1.2 GB", from the saved sync record, read off the main isolate; hidden when unknown), Waiting per device, Activity, Older versions, Sync now, Open folder on desktop, and the files skipped for their names.
- The waiting list is a `ContentList` of paths with the device they wait for.

## DD.5 Older versions: `lib/sync_versions.dart`, `lib/widgets/settings/sync_versions_page.dart`

- Sync already keeps a copy before it replaces a file: `.anthorum/undo/sync-<microseconds>/<path>`, for 30 days. `listSyncVersions(storage)` lists them, newest first, with path, time and size.
- The page: a `ContentList` by file; a tap shows the text of the copy, or the size for other files, with Restore. Restore keeps the present file as a new copy first, then writes through the vault as an edit, so it syncs like one. The snack has Undo.
- The page says that copies stay 30 days and only on this device.
- Tests: list, restore, restore of a deleted file, undo, a present file changed in between.

## DD.6 Together

Wiring in `lib/app_mobile/p2p_flow.dart`, frames (light and dark) for the changed and new screens, `design/screens.json`, `design/screen_inventory.json`, `test/features/devices.yaml`, manual, changelog. Phone and Mac check on made-up vaults.

## After the three-day sync test

- **SR.5** receipts first: they turn "Synced 4 min ago" into "Studio PC has everything".
- **DD.7** direction per vault and device: both ways, only send, only receive. A device that only receives and has local edits offers "Put back" as Syncthing's Revert does.
- **DD.8** choose what a device keeps: whole vault, no large files, or picked folders. Leaving a folder out never deletes it elsewhere.
- **DD.9** when to sync: pause everything (for an hour or until resumed), Wi-Fi only, while charging, not on low battery, speed limit, stop when the disk is nearly full.
- **DD.10** accept vaults from a trusted device without asking (off by default), with SR.7.
- **DD.11** devices tell each other their name, app version, free space and what the shared vault is called there, so a card shows which vault pairs with which.
- **DD.12** "How this device can be reached": this network, internet, relay, and the Windows firewall hint.
- **DD.13** (later) a device that stores an encrypted copy it cannot read.
