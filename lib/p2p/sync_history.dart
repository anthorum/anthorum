import 'dart:convert';

import '../sync_paths.dart' show isDeviceScopedVaultPath;
import '../vault.dart';
import '../vault_id.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'serial_runner.dart';

/// What happened to the files this device exchanged, newest last, one JSON
/// object per line. It is a record for the owner only: nothing in the sync
/// reads it, and a failure here never fails a sync.
enum SyncChangeKind { changed, deleted, renamed, conflict }

class SyncChange {
  const SyncChange({
    required this.at,
    required this.path,
    required this.kind,
    required this.incoming,
    this.remote,
  });

  final DateTime at; // UTC
  final String path; // vault path
  final SyncChangeKind kind;
  final bool incoming; // true: it came to this device
  final String? remote; // the other device's node id; null: Nextcloud/WebDAV

  Map<String, Object?> toJson() => {
    'at': at.toUtc().toIso8601String(),
    'path': path,
    'kind': kind.name,
    'incoming': incoming,
    if (remote != null) 'remote': remote,
  };

  /// Null when damaged.
  static SyncChange? fromJson(Object? json) {
    if (json is! Map) return null;
    final at = json['at'];
    final path = json['path'];
    final kind = SyncChangeKind.values
        .where((value) => value.name == json['kind'])
        .firstOrNull;
    final incoming = json['incoming'];
    final remote = json['remote'];
    final time = at is String ? DateTime.tryParse(at) : null;
    if (time == null ||
        path is! String ||
        path.isEmpty ||
        kind == null ||
        incoming is! bool ||
        remote is! String?) {
      return null;
    }
    return SyncChange(
      at: time.toUtc(),
      path: path,
      kind: kind,
      incoming: incoming,
      remote: remote,
    );
  }
}

const _historyPath = '.anthorum/sync_history.jsonl';
const _keptLines = 5000;
const _trimAbove = 6000;

/// One writer per vault: each write reads the file first.
final _writers = <Object, SerialRunner>{};

/// The app's own files, which say nothing about the owner's.
bool isAppOwnSyncPath(String path) =>
    isDeviceScopedVaultPath(path) ||
    path == vaultIdPath ||
    path.startsWith('_index/') ||
    path.startsWith('_system/index/') ||
    path.startsWith('_system/revisions/') ||
    path.startsWith('.anthorum/');

List<String> _lines(List<int> bytes) => [
  for (final line in const LineSplitter().convert(
    utf8.decode(bytes, allowMalformed: true),
  ))
    if (line.isNotEmpty) line,
];

/// Adds [changes] to `.anthorum/sync_history.jsonl` of the device-local storage.
Future<void> appendSyncHistory(Vault vault, List<SyncChange> changes) {
  final added = [
    for (final change in changes)
      if (!isAppOwnSyncPath(change.path)) jsonEncode(change.toJson()),
  ];
  if (added.isEmpty) return Future<void>.value();
  return _writers.putIfAbsent(vault.storage.syncIdentity, SerialRunner.new).run(
    () async {
      try {
        final storage = await deviceLocalStorage(vault.storage);
        var lines = [
          if (await storage.exists(_historyPath))
            ..._lines(await storage.readBytes(_historyPath)),
          ...added,
        ];
        if (lines.length > _trimAbove) {
          lines = lines.sublist(lines.length - _keptLines);
        }
        await storage.writeBytes(
          _historyPath,
          utf8.encode('${lines.join('\n')}\n'),
        );
      } catch (_) {
        // The history is a convenience; the files themselves have synced.
      }
    },
  );
}

/// Newest first. Damaged lines are left out; a missing file is an empty list.
/// A file that is there and can't be read throws: "no changes" would be wrong.
Future<List<SyncChange>> readSyncHistory(VaultStorage storage) async {
  final local = await deviceLocalStorage(storage);
  if (!await local.exists(_historyPath)) return [];
  final lines = _lines(await local.readBytes(_historyPath));
  final changes = <(int, SyncChange)>[];
  for (var i = 0; i < lines.length; i++) {
    try {
      final change = SyncChange.fromJson(jsonDecode(lines[i]));
      if (change != null) changes.add((i, change));
    } on FormatException {
      // A line cut off mid-write.
    }
  }
  // The serving side writes a little late, so line order is not time order.
  changes.sort((a, b) {
    final byTime = b.$2.at.compareTo(a.$2.at);
    return byTime != 0 ? byTime : b.$1.compareTo(a.$1);
  });
  return [for (final (_, change) in changes) change];
}
