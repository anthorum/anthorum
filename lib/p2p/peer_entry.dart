import 'dart:convert';

/// A device paired with one vault for P2P sync, stored on its `VaultEntry` in
/// `vaults.json`. The shared DAV password lives in the OS keystore, never here
/// (as with the Nextcloud password).
class PeerEntry {
  const PeerEntry({
    required this.nodeId,
    required this.name,
    required this.pairedAt,
    this.lastSyncAt,
    this.lastRoute,
    this.shares = const [],
    this.confirmedAt,
    this.coversTo,
    this.left = 0,
    this.confirms,
  });

  /// The peer's iroh node id: its identity in the tunnel allowlist, and the
  /// key of its sync cursors (`.anthorum/sync_state.peer-<id>.json`).
  final String nodeId;
  final String name;
  final DateTime pairedAt;

  /// The last exchange with it, whether or not it was brought to its end.
  final DateTime? lastSyncAt;

  /// When both devices last agreed that they hold the same. Only this may be
  /// called "synced".
  final DateTime? confirmedAt;

  /// Changes made here up to this moment were part of the last exchange that
  /// both ended.
  final DateTime? coversTo;

  /// How many files that exchange left different: conflicts, or files that
  /// wait for a faster line.
  final int left;

  /// [confirmedAt] while it still holds: nothing was left since, and its app
  /// has not gone back to a version that can't say so.
  DateTime? get sameSince => confirms == false || left > 0 ? null : confirmedAt;

  /// Whether its app can confirm at all; null until it has shown.
  final bool? confirms;

  /// 'lan' (same network), 'direct' (over the internet), 'relay' or 'bluetooth' at the
  /// last successful sync.
  final String? lastRoute;

  /// For a live-share recipient (kept under `shareRecipients`, never under
  /// `peers`): the share ids it may fetch. It reaches nothing else.
  final List<String> shares;

  PeerEntry copyWith({
    String? name,
    DateTime? lastSyncAt,
    String? lastRoute,
    List<String>? shares,
    DateTime? confirmedAt,
    DateTime? coversTo,
    int? left,
    bool? confirms,
  }) => PeerEntry(
    nodeId: nodeId,
    name: name ?? this.name,
    pairedAt: pairedAt,
    lastSyncAt: lastSyncAt ?? this.lastSyncAt,
    lastRoute: lastRoute ?? this.lastRoute,
    shares: shares ?? this.shares,
    confirmedAt: confirmedAt ?? this.confirmedAt,
    coversTo: coversTo ?? this.coversTo,
    left: left ?? this.left,
    confirms: confirms ?? this.confirms,
  );

  Map<String, Object?> toJson() => {
    'nodeId': nodeId,
    'name': name,
    'pairedAt': pairedAt.toUtc().toIso8601String(),
    if (lastSyncAt != null) 'lastSyncAt': lastSyncAt!.toUtc().toIso8601String(),
    if (lastRoute != null) 'lastRoute': lastRoute,
    if (shares.isNotEmpty) 'shares': shares,
    if (confirmedAt != null)
      'confirmedAt': confirmedAt!.toUtc().toIso8601String(),
    if (coversTo != null) 'coversTo': coversTo!.toUtc().toIso8601String(),
    if (left > 0) 'left': left,
    if (confirms != null) 'confirms': confirms,
  };

  /// Null for an entry missing its node id (a hand-edited or damaged file):
  /// dropping it un-pairs that device rather than failing the whole registry.
  static PeerEntry? fromJson(Object? json) {
    if (json is! Map) return null;
    final nodeId = json['nodeId'];
    if (nodeId is! String || nodeId.isEmpty) return null;
    return PeerEntry(
      nodeId: nodeId,
      name: json['name'] as String? ?? 'Device',
      pairedAt:
          DateTime.tryParse(json['pairedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      lastSyncAt: DateTime.tryParse(json['lastSyncAt'] as String? ?? ''),
      lastRoute: json['lastRoute'] as String?,
      shares: json['shares'] is List
          ? (json['shares'] as List).whereType<String>().toList()
          : const [],
      confirmedAt: DateTime.tryParse(json['confirmedAt'] as String? ?? ''),
      coversTo: DateTime.tryParse(json['coversTo'] as String? ?? ''),
      left: json['left'] is int ? json['left'] as int : 0,
      confirms: json['confirms'] is bool ? json['confirms'] as bool : null,
    );
  }
}

/// A vault a paired device offered this one (SO.2), waiting for Accept or
/// Decline in Settings > Devices. Its pair secret is in the OS keystore
/// under [secretKey], never in `vaults.json`.
class PendingVaultOffer {
  const PendingVaultOffer({
    required this.from,
    required this.fromName,
    required this.vaultName,
    required this.offeredAt,
  });

  /// The offering device's node id.
  final String from;
  final String fromName;
  final String vaultName;
  final DateTime offeredAt;

  String get id => '$from/$vaultName';
  String get secretKey =>
      'p2p-offer-$from-${base64Url.encode(utf8.encode(vaultName))}';

  Map<String, Object?> toJson() => {
    'from': from,
    'fromName': fromName,
    'vault': vaultName,
    'at': offeredAt.toUtc().toIso8601String(),
  };

  static PendingVaultOffer? fromJson(Object? json) {
    if (json is! Map) return null;
    final from = json['from'];
    final vault = json['vault'];
    if (from is! String || vault is! String) return null;
    return PendingVaultOffer(
      from: from,
      fromName: json['fromName'] as String? ?? 'Device',
      vaultName: vault,
      offeredAt:
          DateTime.tryParse(json['at'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }
}
