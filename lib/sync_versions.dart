import 'package:crypto/crypto.dart';

import 'vault.dart';
import 'write_turns.dart';
import 'package:anthorum_ui/vault_storage.dart';

/// The copies sync keeps before it replaces a file:
/// `.anthorum/undo/sync-<microseconds>/<path>`. They stay 30 days (sync prunes
/// them) and never leave the device.
const _root = '.anthorum/undo';
const _prefix = 'sync-';

class SyncVersion {
  const SyncVersion({
    required this.copyPath,
    required this.path,
    required this.at,
    required this.size,
  });

  final String copyPath; // where the copy is
  final String path; // vault path of the file
  final DateTime at; // UTC, when the copy was taken
  final int size; // bytes
}

/// What [restoreSyncVersion] did, enough to take it back.
class SyncRestore {
  const SyncRestore({
    required this.path,
    required this.restoredSha256,
    this.previousCopy,
  });

  final String path;
  final String restoredSha256;

  /// The copy of the file as it was before; null when there was no file.
  final String? previousCopy;
}

/// Largest file that a copy is kept of when another device deleted or replaced
/// it: a larger one is not read into memory for that.
const keptOnDelete = 10 * 1024 * 1024;

/// Keeps a copy of [file] before a paired device deletes or replaces it.
Future<void> keepDeletedCopy(
  VaultStorage storage,
  VaultStorageEntry file,
) async {
  if (file.path.startsWith('_system/') ||
      (file.size ?? keptOnDelete + 1) > keptOnDelete) {
    return;
  }
  final stamp = DateTime.now().microsecondsSinceEpoch;
  await storage.writeBytes(
    '$_root/$_prefix$stamp/${file.path}',
    await storage.readBytes(file.path),
  );
}

/// Newest first.
Future<List<SyncVersion>> listSyncVersions(VaultStorage storage) async {
  final versions = <SyncVersion>[];
  for (final entry in await storage.list(path: _root, recursive: true)) {
    if (entry.isDirectory) continue;
    final parts = entry.path.split('/');
    // The other folders there are maintenance snapshots, not sync copies.
    if (parts.length < 4 || !parts[2].startsWith(_prefix)) continue;
    final stamp = int.tryParse(parts[2].substring(_prefix.length));
    if (stamp == null) continue;
    versions.add(
      SyncVersion(
        copyPath: entry.path,
        path: parts.sublist(3).join('/'),
        at: DateTime.fromMicrosecondsSinceEpoch(stamp, isUtc: true),
        size: entry.size ?? 0,
      ),
    );
  }
  versions.sort((a, b) {
    final byTime = b.at.compareTo(a.at);
    return byTime != 0 ? byTime : a.path.compareTo(b.path);
  });
  return versions;
}

/// Keeps [bytes] as a copy of [path], as sync does before it replaces a file.
/// Returns where the copy is.
Future<String> keepSyncVersion(
  VaultStorage storage,
  String path,
  List<int> bytes,
) async {
  var stamp = DateTime.now().microsecondsSinceEpoch;
  // A coarse clock must not overwrite an earlier copy.
  while (await storage.exists('$_root/$_prefix$stamp/$path')) {
    stamp++;
  }
  final copy = '$_root/$_prefix$stamp/$path';
  await storage.writeBytes(copy, bytes);
  return copy;
}

/// Puts [version] back as an edit of this device. The present file is kept as
/// a new copy first; when that fails, nothing is written.
Future<SyncRestore> restoreSyncVersion(Vault vault, SyncVersion version) async {
  final storage = vault.storage;
  final path = version.path;
  final bytes = await storage.readBytes(version.copyPath);
  String? previousCopy;
  await inWriteTurn(storage, path, () async {
    if (await storage.exists(path)) {
      previousCopy = await keepSyncVersion(
        storage,
        path,
        await storage.readBytes(path),
      );
    }
    await vault.writeRestored(path, bytes);
  });
  return SyncRestore(
    path: path,
    restoredSha256: sha256.convert(bytes).toString(),
    previousCopy: previousCopy,
  );
}

/// Takes [restore] back. False, and nothing changes, when the file is no
/// longer what the restore wrote.
Future<bool> undoSyncRestore(Vault vault, SyncRestore restore) => inWriteTurn(
  vault.storage,
  restore.path,
  () => _undoSyncRestore(vault, restore),
);

Future<bool> _undoSyncRestore(Vault vault, SyncRestore restore) async {
  final storage = vault.storage;
  final path = restore.path;
  if (!await storage.exists(path) ||
      await storage.hash(path) != restore.restoredSha256) {
    return false;
  }
  final previous = restore.previousCopy;
  if (previous == null) {
    await vault.deleteNote(path);
  } else {
    await vault.writeRestored(path, await storage.readBytes(previous));
  }
  return true;
}
