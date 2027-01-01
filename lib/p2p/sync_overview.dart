import 'dart:io';
import 'dart:math' show max;

import 'package:anthorum_core/anthorum_core.dart'
    show GroupMember, groupDeviceId;

import '../sync_paths.dart' show isNextcloudManagedVault;
import '../vault_facts.dart';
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
    this.left = 0,
    this.confirmedAt,
    this.confirms,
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
  int get pending => max(waiting.length, left);

  /// Files the last sync left different on the two devices.
  final int left;

  /// When both devices last said that they hold the same, and whether the
  /// other one's app can say so at all (null: not known yet).
  final DateTime? confirmedAt;
  final bool? confirms;

  /// When both last held the same; null when nothing proves it. A package of
  /// a share is whole when it arrives, so that needs no answer.
  DateTime? get syncedAt => kind != DeviceLinkKind.sync
      ? lastSyncAt
      : confirms == false
      ? null
      : confirmedAt;

  /// The last sync failure with this device.
  final String? error;

  /// For [DeviceLinkKind.shareTo]: the share ids the device may fetch.
  final List<String> shares;
}

/// Another person in a box, as the dashboard shows them.
class BoxPerson {
  const BoxPerson({
    required this.id,
    required this.name,
    required this.reads,
    this.comments = false,
    this.owner = false,
    this.lastSeen,
  });

  /// Their place on the box's list.
  final String id;
  final String name;

  /// The box is theirs.
  final bool owner;

  /// They only read; otherwise they can edit.
  final bool reads;

  /// They [reads], and write comments too.
  final bool comments;

  /// The last sync with one of their devices, or the last file from them.
  final DateTime? lastSeen;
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
    this.owner,
  });

  /// Whose device it is when it is another person's; null for my own.
  final String? owner;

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
    this.people = const [],
    this.keeper,
    this.comments = false,
  });

  /// This person, who changes no page of it, writes comments.
  final bool comments;

  /// The other people in it.
  final List<BoxPerson> people;

  /// Whoever keeps a box this device only reads ('' when not known); null
  /// when it may be changed here.
  final String? keeper;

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
    this.counted = true,
  });

  final List<OverviewVault> vaults;
  final List<OverviewDevice> devices;

  /// Vaults other devices offered this one, waiting for an answer.
  final List<PendingVaultOffer> offers;

  /// When a vault last synced with Nextcloud, by vault id. Only the open vault
  /// knows it.
  final Map<String, DateTime> cloudSyncAt;

  /// Whether the files that wait were counted. Without that nobody may say
  /// that all is synced now, only when it last was.
  final bool counted;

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

  /// The links that sync now: neither the device nor the vault is paused. Of
  /// [vaultId] or of every vault.
  Iterable<(OverviewDevice, DeviceLink)> _live(String? vaultId) {
    final resting = {
      for (final vault in vaults)
        if (vault.paused) vault.id,
    };
    return [
      for (final device in devices)
        if (!device.paused)
          for (final link in device.links)
            if (vaultId == null
                ? !resting.contains(link.vaultId)
                : link.vaultId == vaultId)
              (device, link),
    ];
  }

  /// Files some device that is not paused has not taken yet, each once
  /// however many devices wait for it; of [vaultId] or of every vault.
  int filesWaiting([String? vaultId]) {
    final links = _live(vaultId);
    final paths = {
      for (final (_, link) in links)
        for (final path in link.waiting) (link.vaultId, path),
    };
    return links.fold(paths.length, (most, live) => max(most, live.$2.left));
  }

  /// The names of the devices that had contact with this one and did not
  /// confirm that they hold the same; of [vaultId] or of every vault.
  List<String> unconfirmed([String? vaultId]) => {
    for (final (device, link) in _live(vaultId))
      if (link.lastSyncAt != null && link.syncedAt == null) device.name,
  }.toList();

  /// When [vaultId] was last the same as on another device; for a vault with
  /// no devices, when Nextcloud last had it.
  DateTime? lastSyncOf(String vaultId) {
    DateTime? latest;
    var alone = true;
    for (final device in devices) {
      for (final link in device.links) {
        if (link.vaultId == vaultId) alone = false;
        final at = link.syncedAt;
        if (link.vaultId == vaultId &&
            at != null &&
            (latest == null || at.isAfter(latest))) {
          latest = at;
        }
      }
    }
    return alone ? cloudSyncAt[vaultId] : latest;
  }

  /// Every tag in use, sorted, for the filter row.
  List<String> get tags =>
      ({for (final device in devices) ...device.tags}.toList()..sort());

  /// [waiting] (vault paths) and [errors] are keyed by vault id, then node id.
  factory SyncOverview.build(
    List<VaultEntry> entries, {
    required String activeId,
    Map<String, List<String>> tags = const {},
    Map<String, Map<String, Set<String>>>? waiting = const {},
    Map<String, Map<String, String>> errors = const {},
    List<PendingVaultOffer> offers = const [],
    List<String> pausedDevices = const [],
    List<String> pausedVaults = const [],
    DateTime? cloudSyncAt,
    Map<String, VaultFacts> facts = const {},
    Map<String, Map<String, DateTime>> seen = const {},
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
              ? (waiting?[vault.id]?[peer.nodeId] ?? const {})
              : const {},
          left: kind == DeviceLinkKind.sync ? peer.left : 0,
          confirmedAt: peer.confirmedAt,
          confirms: peer.confirms,
          error: errors[vault.id]?[peer.nodeId],
          shares: peer.shares,
        ),
      );
    }

    final allPeers = [for (final vault in entries) ...vault.peers];
    BoxPerson person(VaultFacts box, GroupMember member) {
      final times = [
        ?seen[box.entry.id]?[member.id],
        for (final peer in allPeers)
          if (member.devices.containsKey(groupDeviceId(peer.nodeId)))
            ?peer.lastSyncAt,
      ]..sort();
      return BoxPerson(
        id: member.id,
        name: member.name,
        owner: member.id == box.group!.ownerId,
        reads: box.group!.readsOnly(member.id),
        comments: box.group!.commentsOnly(member.id),
        lastSeen: times.lastOrNull,
      );
    }

    String? keeper(VaultFacts? box) {
      if (box?.share case final share?) return share.owner;
      final group = box?.group;
      if (group == null || !group.readsOnly(box!.me)) return null;
      return group.member(group.ownerId ?? '')?.name ?? '';
    }

    /// The person whose device [nodeId] is; null when it is mine.
    String? ownerOf(String nodeId, List<DeviceLink> deviceLinks) {
      final id = groupDeviceId(nodeId);
      for (final box in facts.values) {
        for (final member in box.others) {
          if (member.devices.containsKey(id)) return member.name;
        }
      }
      if (deviceLinks.every((link) => link.kind == DeviceLinkKind.shareFrom)) {
        final name = facts[deviceLinks.first.vaultId]?.share?.owner ?? '';
        return name.isEmpty ? 'Someone else' : name;
      }
      return deviceLinks.every((link) => link.kind == DeviceLinkKind.shareTo)
          ? 'Someone else'
          : null;
    }

    for (final vault in entries) {
      final box = facts[vault.id];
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
          people: [
            for (final member in box?.others ?? const <GroupMember>[])
              if (!member.left) person(box!, member),
          ],
          keeper: keeper(box),
          comments: box?.group?.commentsOnly(box.me) ?? false,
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
          owner: ownerOf(id, deviceLinks),
        ),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return SyncOverview(
      vaults: vaults,
      devices: devices,
      offers: offers,
      cloudSyncAt: {activeId: ?cloudSyncAt},
      counted: waiting != null,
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
