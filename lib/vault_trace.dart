/// The diagnostic events a vault keeps on this device.
library;

import 'dart:convert';

import 'p2p/serial_runner.dart';
import 'vault.dart';
import 'package:anthorum_ui/vault_storage.dart';

/// Appends diagnostic events to `.anthorum/sync_trace.jsonl`, trimming the file
/// when it grows past half a megabyte.
///
/// Top-level rather than a method on `NextcloudSync` because indexing needs it
/// too, and indexing happens whether or not a cloud is configured — the case
/// where donor health matters most is a device that cannot sync at all.
Future<void> appendVaultTrace(
  Vault vault,
  List<Map<String, Object?>> events,
) async {
  if (events.isEmpty) return;
  // One at a time: each call writes the whole file back, and of two at once
  // (a sync and an index run) the later would drop the other's lines.
  await (_traceWrites[vault] ??= SerialRunner()).run(
    () => _appendVaultTrace(vault, events),
  );
}

final _traceWrites = Expando<SerialRunner>();

const _tracePath = '.anthorum/sync_trace.jsonl';

/// Reads what [appendVaultTrace] wrote. The Sync page asks twice a second: the
/// file, up to half a megabyte, is read and parsed only when it has changed.
class VaultTraceReader {
  Object? _read;
  List<Map<String, Object?>> _events = const [];

  Future<List<Map<String, Object?>>> newestFirst(Vault vault) async {
    final storage = await deviceLocalStorage(vault.storage);
    final stat = await storage.stat(_tracePath);
    if (stat == null) return const [];
    final version = (storage.syncIdentity, stat.size, stat.modified);
    if (version == _read) return _events;
    final events = <Map<String, Object?>>[];
    for (final line in (await storage.readText(_tracePath)).split('\n')) {
      if (line.trim().isEmpty) continue;
      try {
        final event = jsonDecode(line);
        if (event is Map) events.add(event.cast<String, Object?>());
      } on FormatException {
        // A line cut off by a crash says nothing.
      }
    }
    _read = version;
    return _events = events.reversed.toList();
  }
}

Future<void> _appendVaultTrace(
  Vault vault,
  List<Map<String, Object?>> events,
) async {
  const path = _tracePath;
  final storage = await deviceLocalStorage(vault.storage);
  var bytes = await storage.exists(path)
      ? await storage.readBytes(path)
      : <int>[];
  if (bytes.length > 512 * 1024) {
    var start = bytes.length - 256 * 1024;
    while (start < bytes.length && bytes[start] != 10) {
      start++;
    }
    bytes = bytes.sublist(start < bytes.length ? start + 1 : bytes.length);
  }
  await storage.writeBytes(path, [
    ...bytes,
    for (final event in events) ...utf8.encode('${jsonEncode(event)}\n'),
  ]);
}
