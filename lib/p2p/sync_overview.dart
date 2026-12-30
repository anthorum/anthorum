import 'dart:io';

import '../sync_paths.dart' show isNextcloudManagedVault;
import '../vault_registry.dart';
import 'peer_entry.dart';

/// How a device is linked to one vault.
enum DeviceLinkKind {
  /// Paired for P2P sync: both sides read and write the whole vault.
  sync,

  /// Gets this vault's live shares (only the packages it was given).
  shareTo,

  /// This vault is a shared space fetched from that device.
  shareFrom,
}

/// One vault as seen from one device.
class DeviceLink {
  const DeviceLink({
    required this.vaultId,
    required this.vaultName,
    required this.kind,
    this.active = false,
    this.lastSyncAt,
    this.route,
    this.waiting = const {},
    this.error,
    this.shares = const [],
  });

  final String vaultId;
  final String vaultName;
  final DeviceLinkKind kind;

  /// The vault open on this device.
  final bool active;
  final DateTime? lastSyncAt;
  final String? route;

  /// Changes on this device the other one has not taken yet.
  final Set<String> waiting;
  int get pending => waiting.length;

  /// The last sync failure with this device.
  final String? error;

  /// For [DeviceLinkKind.shareTo]: the share ids the device may fetch.
  final List<String> shares;
}

/// A device paired with any vault on this one, across all vaults. The P2P
/// node key is app-wide, so one node id is one device everywhere.
class OverviewDevice {
  const OverviewDevice({
    required this.nodeId,
    required this.name,
    required this.tags,
    required this.links,
    required this.missing,
    this.paused = false,
    this.pairedAt,
  });

  final String nodeId;
  final String name;
  final List<String> tags;
  final List<DeviceLink> links;

  /// Vaults on this device that the other one does not get.
  final List<String> missing;

  /// Sync with this device is paused (in every vault).
  final bool paused;

  /// When it was first paired with any vault here.
  final DateTime? pairedAt;

  DateTime? get lastSeen {
    DateTime? latest;
    for (final link in links) {
      final at = link.lastSyncAt;
      if (at != null && (latest == null || at.isAfter(latest))) latest = at;
    }
    return latest;
  }

  String? get error => links.map((link) => link.error).nonNulls.firstOrNull;
  int get pending => links.fold(0, (sum, link) => sum + link.pending);
  bool get syncsOpenVault =>
      links.any((link) => link.active && link.kind == DeviceLinkKind.sync);
}

/// One vault and who it reaches.
class OverviewVault {
  const OverviewVault({
    required this.id,
    required this.name,
    required this.active,
    required this.syncDevices,
    required this.shareDevices,
    this.sharedFrom,
    this.cloud = false,
    this.cloudByApp = false,
    this.paused = false,
    this.deviceIds = const [],
  });

  final String id;
  final String name;
  final bool active;
  final List<String> syncDevices;
  final List<String> shareDevices;
  final String? sharedFrom;

  /// Also syncs through Nextcloud/WebDAV.
  final bool cloud;

  /// [cloud] through the Nextcloud app of this computer, which does not say
  /// when it last synced.
  final bool cloudByApp;

  /// P2P sync of this vault is paused.
  final bool paused;

  /// Node ids of every device linked to this vault (sync, share or source).
  final List<String> deviceIds;

  bool get onlyHere =>
      syncDevices.isEmpty &&
      shareDevices.isEmpty &&
      sharedFrom == null &&
      !cloud;
}

/// The Syncthing-style picture: every vault with the devices it reaches, and
/// every device with the vaults it gets and does not get.
class SyncOverview {
  const SyncOverview({
    required this.vaults,
    required this.devices,
    this.offers = const [],
    this.cloudSyncAt = const {},
  });

  final List<OverviewVault> vaults;
  final List<OverviewDevice> devices;

  /// Vaults other devices offered this one, waiting for an answer.
  final List<PendingVaultOffer> offers;

  /// When a vault last synced with Nextcloud, by vault id. Only the open vault
  /// knows it.
  final Map<String, DateTime> cloudSyncAt;

  /// The devices tagged [tag] that do not sync [vaultId] yet.
  List<OverviewDevice> lacking(String tag, String vaultId) => [
    for (final device in devices)
      if (device.tags.contains(tag) &&
          !device.links.any(
            (link) =>
                link.vaultId == vaultId && link.kind == DeviceLinkKind.sync,
          ))
        device,
  ];

  /// Files some device that is not paused has not taken yet, each once
  /// however many devices wait for it.
  int get filesWaiting => {
    for (final device in devices)
      if (!device.paused)
        for (final link in device.links)
          for (final path in link.waiting) (link.vaultId, path),
  }.length;

  /// The latest sync of [vaultId] with any device or with Nextcloud.
  DateTime? lastSyncOf(String vaultId) {
    var latest = cloudSyncAt[vaultId];
    for (final device in devices) {
      for (final link in device.links) {
        final at = link.lastSyncAt;
        if (link.vaultId == vaultId &&
            at != null &&
            (latest == null || at.isAfter(latest))) {
          latest = at;
        }
      }
    }
    return latest;
  }

  /// Every tag in use, sorted, for the filter row.
  List<String> get tags =>
      ({for (final device in devices) ...device.tags}.toList()..sort());

  /// [waiting] (vault paths) and [errors] are keyed by vault id, then node id.
  factory SyncOverview.build(
    List<VaultEntry> entries, {
    required String activeId,
    Map<String, List<String>> tags = const {},
    Map<String, Map<String, Set<String>>> waiting = const {},
    Map<String, Map<String, String>> errors = const {},
    List<PendingVaultOffer> offers = const [],
    List<String> pausedDevices = const [],
    List<String> pausedVaults = const [],
    DateTime? cloudSyncAt,
  }) {
    final names = <String, String>{};
    final links = <String, List<DeviceLink>>{};
    final vaults = <OverviewVault>[];
    final paired = <String, DateTime>{};
    void add(PeerEntry peer, VaultEntry vault, DeviceLinkKind kind) {
      final active = vault.id == activeId;
      final first = paired[peer.nodeId];
      if (first == null || peer.pairedAt.isBefore(first)) {
        paired[peer.nodeId] = peer.pairedAt;
      }
      names.putIfAbsent(peer.nodeId, () => peer.name);
      (links[peer.nodeId] ??= []).add(
        DeviceLink(
          vaultId: vault.id,
          vaultName: vault.name,
          kind: kind,
          active: active,
          lastSyncAt: peer.lastSyncAt,
          route: peer.lastRoute,
          waiting: kind == DeviceLinkKind.sync
              ? (waiting[vault.id]?[peer.nodeId] ?? const {})
              : const {},
          error: errors[vault.id]?[peer.nodeId],
          shares: peer.shares,
        ),
      );
    }

    for (final vault in entries) {
      final byApp =
          vault.cloud == null && isNextcloudManagedVault(Directory(vault.path));
      for (final peer in vault.peers) {
        add(peer, vault, DeviceLinkKind.sync);
      }
      for (final peer in vault.shareRecipients) {
        add(peer, vault, DeviceLinkKind.shareTo);
      }
      final source = vault.shareSource;
      if (source != null) add(source, vault, DeviceLinkKind.shareFrom);
      vaults.add(
        OverviewVault(
          id: vault.id,
          name: vault.name,
          active: vault.id == activeId,
          syncDevices: [for (final peer in vault.peers) peer.name],
          shareDevices: [for (final peer in vault.shareRecipients) peer.name],
          sharedFrom: source?.name,
          cloud: vault.cloud != null || byApp,
          cloudByApp: byApp,
          paused: pausedVaults.contains(vault.id),
          deviceIds: {
            for (final peer in vault.peers) peer.nodeId,
            for (final peer in vault.shareRecipients) peer.nodeId,
            ?source?.nodeId,
          }.toList(),
        ),
      );
    }
    final devices = [
      for (final MapEntry(key: id, value: deviceLinks) in links.entries)
        OverviewDevice(
          nodeId: id,
          name: names[id]!,
          tags: tags[id] ?? const [],
          links: deviceLinks,
          missing: [
            for (final vault in entries)
              if (!deviceLinks.any((link) => link.vaultId == vault.id))
                vault.name,
          ],
          paused: pausedDevices.contains(id),
          pairedAt: paired[id],
        ),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return SyncOverview(
      vaults: vaults,
      devices: devices,
      offers: offers,
      cloudSyncAt: {activeId: ?cloudSyncAt},
    );
  }
}

/// A tag as stored: lower case, no leading `#`, spaces as dashes.
String normalizeDeviceTag(String raw) => raw
    .trim()
    .replaceFirst(RegExp(r'^#+'), '')
    .trim()
    .toLowerCase()
    .replaceAll(RegExp(r'\s+'), '-');
