import 'dart:async' show FutureOr;
import 'dart:io';

import 'nextcloud_sync.dart' show NextcloudConfig;
import 'p2p/live_share.dart';
import 'p2p/p2p_service.dart';
import 'p2p/peer_entry.dart';
import 'p2p/sync_overview.dart';
import 'sync_notices.dart' show SyncActivity;
import 'sync_when.dart';
import 'vault.dart';
import 'vault_registry.dart';

/// The device sync of one vault of [registry], open or closed: the paired
/// devices and share recipients are read from and written to its entry.
P2pService vaultP2pService(
  VaultRegistry registry,
  VaultEntry entry,
  Vault vault, {
  required Future<bool> Function(NextcloudConfig config) syncPeer,
  required void Function(String peerId) onPeerAsked,
  required FutureOr<void> Function(String from, VaultOffer offer) onOffer,
  required void Function(String peerId, String name) onUnpaired,
  void Function(String path)? onPeerWrote,
  Future<LivePackage?> Function(String shareId)? sharePackage,
  int Function(String peerId)? reviewCount,
}) {
  VaultEntry current() => registry.entries.firstWhere(
    (item) => item.id == entry.id,
    orElse: () => entry,
  );
  return P2pService(
    vaultId: entry.id,
    vault: vault,
    peers: () => current().peers,
    savePeers: (peers) => registry.setPeers(entry.id, peers),
    syncPeer: syncPeer,
    onPeerWrote: onPeerWrote,
    onPeerAsked: onPeerAsked,
    onOffer: onOffer,
    onUnpaired: onUnpaired,
    onBigFile: (moving) =>
        SyncActivity.instance.bigFile(entry.name, moving: moving),
    // Read at each question: pausing makes a new list.
    isPaused: (id) => registry.pausedDevices.contains(id),
    isHeld: () => SyncWhen.instance.holds(entry.id),
    onConnected: (id) => registry.setDevicePaused(id, false),
    recipients: () => current().shareRecipients,
    saveRecipients: (recipients) =>
        registry.setShareRecipients(entry.id, recipients),
    sharePackage: sharePackage,
    reviewCount: reviewCount,
  );
}

/// [overview] with the last Nextcloud sync that the list of vaults keeps, so
/// that a closed vault says it too. What the open vault knows itself wins.
SyncOverview withKeptCloudTimes(
  SyncOverview overview,
  List<VaultEntry> entries,
) => SyncOverview(
  vaults: overview.vaults,
  devices: overview.devices,
  offers: overview.offers,
  counted: overview.counted,
  cloudSyncAt: {
    for (final entry in entries)
      if (entry.cloud?.isReady ?? false) entry.id: ?entry.cloudSyncedAt,
    ...overview.cloudSyncAt,
  },
);

/// Makes a vault in the app's storage for [offer] and pairs it with the device
/// that offered it. The offer and its secret go only once the vault stands: a
/// full disk or a stop in between leaves the offer to be answered again. False
/// when the offer's secret is gone and the other device has to offer it anew.
Future<bool> acceptVaultOffer(
  VaultRegistry registry,
  PendingVaultOffer offer, {
  Directory? supportDirectory,
}) async {
  final secret = await P2pService.offerSecret(offer);
  if (secret == null || secret.isEmpty) {
    await registry.removeVaultOffer(offer.id);
    return false;
  }
  final entry = await registry.createAppLocal(
    offer.vaultName,
    supportDirectory: supportDirectory,
  );
  var paired = false;
  try {
    await P2pService.saveSecret(entry.id, offer.from, secret);
    await registry.setPeers(entry.id, [
      PeerEntry(
        nodeId: offer.from,
        name: offer.fromName,
        pairedAt: DateTime.now().toUtc(),
      ),
    ]);
    paired = true;
  } finally {
    // Only its starter files are in it, and a second try makes a new one.
    if (!paired) await registry.delete(entry);
  }
  await declineVaultOffer(registry, offer);
  return true;
}

/// Forgets [offer] and its secret.
Future<void> declineVaultOffer(
  VaultRegistry registry,
  PendingVaultOffer offer,
) async {
  await registry.removeVaultOffer(offer.id);
  await P2pService.forgetOfferSecret(offer);
}
