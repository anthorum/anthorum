import 'dart:convert';
import 'dart:isolate';

import 'package:anthorum_ui/vault_storage.dart';

/// The files a vault's saved sync record lists. [bytes] is null when the
/// record does not say every size.
typedef SyncRecordSize = ({int files, int? bytes});

/// Where the cursors of one remote are: the server's or a paired device's.
final syncRecordPath = RegExp(r'^\.anthorum/sync_state(\.peer-[^./]+)?\.json$');

/// The size of the newest sync record; null when there is none to read. A
/// large one is megabytes of JSON, so it is decoded off the main isolate.
Future<SyncRecordSize?> readSyncRecordSize(VaultStorage storage) async {
  try {
    final records = [
      for (final entry in await storage.list(path: '.anthorum'))
        if (!entry.isDirectory && syncRecordPath.hasMatch(entry.path)) entry,
    ];
    if (records.isEmpty) return null;
    final epoch = DateTime.fromMillisecondsSinceEpoch(0);
    records.sort(
      (a, b) => (b.modified ?? epoch).compareTo(a.modified ?? epoch),
    );
    return await _countInBackground(await storage.readText(records.first.path));
  } catch (_) {
    return null;
  }
}

/// Of its own, so the isolate is sent only the text.
Future<SyncRecordSize?> _countInBackground(String text) =>
    Isolate.run(() => _count(text));

SyncRecordSize? _count(String text) {
  final decoded = jsonDecode(text);
  if (decoded is! Map) return null;
  final cursors = decoded['cursors'];
  if (cursors is! Map || cursors.isEmpty) return null;
  var bytes = 0;
  var complete = true;
  for (final cursor in cursors.values) {
    final size = cursor is Map ? cursor['localSize'] : null;
    if (size is num) {
      bytes += size.toInt();
    } else {
      complete = false;
    }
  }
  return (files: cursors.length, bytes: complete ? bytes : null);
}
