import 'peer_entry.dart';
import 'sync_overview.dart';

/// What needs the owner, in the order the list shows it.
enum SyncAttentionKind {
  bigSync,
  conflicts,
  failed,
  offer,
  storage,
  skippedNames,
  neverSynced,
  longUnseen,
  twin,
}

/// One row of the dashboard's "Needs you" list.
class SyncAttention {
  const SyncAttention({
    required this.kind,
    required this.title,
    required this.detail,
    this.vaultId,
    this.nodeId,
    this.offer,
  });

  final SyncAttentionKind kind;

  /// Such as "2 conflicts in Journal".
  final String title;

  /// What it means and what a tap does.
  final String detail;
  final String? vaultId, nodeId;
  final PendingVaultOffer? offer;
}

/// A device not synced for this long is worth a look.
const _longUnseen = Duration(days: 7);

/// Time a new pairing has for its first sync.
const _firstSync = Duration(hours: 1);

/// [text] with a full stop, so that another sentence can follow.
String _sentence(String text) =>
    RegExp(r'[.!?]$').hasMatch(text) ? text : '$text.';

/// What needs the owner on the dashboard, in the order of
/// [SyncAttentionKind]. [failed] and [conflicts] are keyed by vault id;
/// [peerConflicts], keyed by vault id and node id, wait on that device;
/// [bigSyncs] are the vaults in which a big sync waits for a yes, and
/// [peerReviews], keyed like [peerConflicts], those that wait on that device;
/// failures with a device come from [data] itself. [skippedNames] and
/// [storageHealthy] describe the open vault.
List<SyncAttention> syncAttention(
  SyncOverview data, {
  Map<String, String> failed = const {},
  Map<String, int> conflicts = const {},
  Map<String, Map<String, int>> peerConflicts = const {},
  Set<String> bigSyncs = const {},
  Map<String, Map<String, int>> peerReviews = const {},
  List<String> skippedNames = const [],
  bool storageHealthy = true,
  required DateTime now,
}) {
  final open = data.vaults.where((vault) => vault.active).firstOrNull?.id;
  final items = <SyncAttention>[];

  for (final vault in data.vaults) {
    if (bigSyncs.contains(vault.id)) {
      items.add(
        SyncAttention(
          kind: SyncAttentionKind.bigSync,
          title: 'A big sync waits in ${vault.name}',
          detail: vault.active
              ? 'Nothing has moved yet. Tap to see what would change.'
              : 'Nothing has moved yet. Open the vault to see what would '
                    'change.',
          vaultId: vault.id,
        ),
      );
    }
    for (final device in data.devices) {
      if ((peerReviews[vault.id]?[device.nodeId] ?? 0) <= 0) continue;
      items.add(
        SyncAttention(
          kind: SyncAttentionKind.bigSync,
          title: 'A big sync waits in ${vault.name}',
          detail: 'Open Anthorum on ${device.name} to see what would change.',
          vaultId: vault.id,
          nodeId: device.nodeId,
        ),
      );
    }
  }

  for (final vault in data.vaults) {
    final count = conflicts[vault.id] ?? 0;
    if (count <= 0) continue;
    items.add(
      SyncAttention(
        kind: SyncAttentionKind.conflicts,
        title:
            '${count == 1 ? '1 conflict' : '$count conflicts'} '
            'in ${vault.name}',
        detail:
            'The same file changed in two places. Tap to choose what to keep.',
        vaultId: vault.id,
      ),
    );
  }
  // A device that runs the sync holds the pair's conflicts: say where.
  for (final vault in data.vaults) {
    for (final device in data.devices) {
      final count = peerConflicts[vault.id]?[device.nodeId] ?? 0;
      if (count <= 0) continue;
      items.add(
        SyncAttention(
          kind: SyncAttentionKind.conflicts,
          title:
              '${count == 1 ? '1 conflict' : '$count conflicts'} '
              'in ${vault.name}',
          detail: 'Open Anthorum on ${device.name} to choose what to keep.',
          vaultId: vault.id,
          nodeId: device.nodeId,
        ),
      );
    }
  }

  for (final vault in data.vaults) {
    if (vault.paused) continue;
    // A failure with a device says more than the vault's own.
    final withDevices = [
      for (final device in data.devices)
        if (!device.paused)
          for (final link in device.links)
            if (link.vaultId == vault.id && link.error != null)
              (device, link.error!),
    ];
    for (final (device, error) in withDevices) {
      items.add(
        SyncAttention(
          kind: SyncAttentionKind.failed,
          title: '${vault.name} did not sync with ${device.name}',
          detail: '${_sentence(error)} Tap to see the device.',
          vaultId: vault.id,
          nodeId: device.nodeId,
        ),
      );
    }
    final error = failed[vault.id];
    if (error != null && !withDevices.any((item) => item.$2 == error)) {
      items.add(
        SyncAttention(
          kind: SyncAttentionKind.failed,
          title: '${vault.name} did not sync',
          detail: '${_sentence(error)} Tap to see the vault.',
          vaultId: vault.id,
        ),
      );
    }
  }

  for (final offer in data.offers) {
    items.add(
      SyncAttention(
        kind: SyncAttentionKind.offer,
        title: '${offer.fromName} offers ${offer.vaultName}',
        detail: 'Tap to accept or decline.',
        nodeId: offer.from,
        offer: offer,
      ),
    );
  }

  if (!storageHealthy) {
    items.add(
      SyncAttention(
        kind: SyncAttentionKind.storage,
        title: 'Folder access unavailable',
        detail: 'The open vault cannot be read or written. Tap to open Sync.',
        vaultId: open,
      ),
    );
  }

  if (skippedNames.isNotEmpty) {
    final count = skippedNames.length;
    items.add(
      SyncAttention(
        kind: SyncAttentionKind.skippedNames,
        title: count == 1
            ? '1 file has a name this device cannot keep'
            : '$count files have names this device cannot keep',
        detail: 'Not synced here until renamed. Tap to open Sync.',
        vaultId: open,
      ),
    );
  }

  final paused = {
    for (final vault in data.vaults)
      if (vault.paused) vault.id,
  };
  // Devices that should be syncing: not paused, with a vault that is not.
  final syncing = [
    for (final device in data.devices)
      if (!device.paused &&
          device.links.any(
            (link) =>
                link.kind == DeviceLinkKind.sync &&
                !paused.contains(link.vaultId),
          ))
        device,
  ];

  for (final device in syncing) {
    final paired = device.pairedAt;
    if (device.lastSeen != null ||
        paired == null ||
        now.difference(paired) <= _firstSync) {
      continue;
    }
    items.add(
      SyncAttention(
        kind: SyncAttentionKind.neverSynced,
        title: '${device.name} has never synced',
        detail: 'Open Anthorum on it. Tap to see the device.',
        nodeId: device.nodeId,
      ),
    );
  }

  for (final device in syncing) {
    final seen = device.lastSeen;
    if (seen == null || now.difference(seen) < _longUnseen) continue;
    items.add(
      SyncAttention(
        kind: SyncAttentionKind.longUnseen,
        title:
            '${device.name} has not synced for '
            '${now.difference(seen).inDays} days',
        detail: 'Changes may be missing. Tap to see the device.',
        nodeId: device.nodeId,
      ),
    );
  }

  final byName = <String, List<OverviewDevice>>{};
  for (final device in data.devices) {
    (byName[device.name] ??= []).add(device);
  }
  DateTime since(OverviewDevice device) =>
      device.pairedAt ??
      device.lastSeen ??
      DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  for (final MapEntry(key: name, value: same) in byName.entries) {
    if (same.length < 2) continue;
    final older = same.reduce((a, b) => since(b).isBefore(since(a)) ? b : a);
    items.add(
      SyncAttention(
        kind: SyncAttentionKind.twin,
        title: 'Two devices are called $name',
        detail:
            'The older one was probably reinstalled. Tap to see it and '
            'remove it.',
        nodeId: older.nodeId,
      ),
    );
  }
  return items;
}
