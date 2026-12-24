import '../nextcloud_sync.dart'
    show isDeviceScopedVaultPath, isSyncInternalPath, isSyncableVaultPath;
import '../vault_storage.dart';
import 'sync_history.dart' show isAppOwnSyncPath;

/// One file a vault syncs, as it is on the disk now.
typedef SyncFile = ({String path, int size, DateTime modified});

/// The files [storage] syncs; null for a folder reached through Android's
/// file picker, where listing every file takes far too long for a screen.
Future<List<SyncFile>?> listSyncFiles(VaultStorage storage) async {
  if (storage is! LocalVaultStorage) return null;
  final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  return [
    for (final entry in await storage.list(recursive: true))
      if (!entry.isDirectory &&
          isSyncableVaultPath(entry.path) &&
          !isSyncInternalPath(entry.path) &&
          !isDeviceScopedVaultPath(entry.path))
        (
          path: entry.path,
          size: entry.size ?? 0,
          modified: entry.modified ?? epoch,
        ),
  ];
}

/// What a paired device has not taken yet: files changed after the last sync
/// with it, wherever they were changed, and the writes of this run it has not
/// heard of ([pending]). [exchanged] is the change time of each file it took
/// or sent in this run. Never synced with: nothing waits, the first sync
/// brings everything.
///
/// A file deleted outside the app is not in it: nothing on the disk says when
/// that happened.
Set<String> filesWaiting(
  List<SyncFile>? files, {
  required DateTime? lastSync,
  Set<String> pending = const {},
  Map<String, DateTime> exchanged = const {},
}) {
  if (lastSync == null) return const {};
  bool owners(String path) => !isAppOwnSyncPath(path);
  if (files == null) {
    return {
      for (final path in pending)
        if (owners(path) && !exchanged.containsKey(path)) path,
    };
  }
  final modified = {for (final file in files) file.path: file.modified};
  return {
    for (final file in files)
      if (owners(file.path) &&
          (pending.contains(file.path) || file.modified.isAfter(lastSync)) &&
          !(exchanged[file.path]?.isBefore(file.modified) == false))
        file.path,
    // Deleted here in this run.
    for (final path in pending)
      if (owners(path) &&
          !modified.containsKey(path) &&
          !exchanged.containsKey(path))
        path,
  };
}
