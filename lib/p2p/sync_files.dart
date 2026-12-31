import '../sync_paths.dart'
    show isDeviceScopedVaultPath, isSyncInternalPath, isSyncableVaultPath;
import '../nfc.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'sync_history.dart' show isAppOwnSyncPath;

/// One file a vault syncs, as it is on the disk now.
typedef SyncFile = ({String path, int size, DateTime modified});

/// The folder on the disk behind [storage], null when it is reached another
/// way. The open vault comes wrapped, with its extensions mounted in it.
LocalVaultStorage? localVaultFolder(VaultStorage storage) => switch (storage) {
  LocalVaultStorage() => storage,
  CompositeVaultStorage(:final main) => localVaultFolder(main),
  _ => null,
};

/// The files [storage] syncs; null for a folder reached through Android's
/// file picker, where listing every file takes far too long for a screen.
Future<List<SyncFile>?> listSyncFiles(VaultStorage storage) async {
  if (localVaultFolder(storage) == null) return null;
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
/// [known] is what a device this one leads has had, with the change time of the
/// copy here: a file outside it waits even when its date is old, as with a
/// photo copied in from elsewhere, and one that still has that time does not.
///
/// A file deleted outside the app is not in it: nothing on the disk says when
/// that happened.
Set<String> filesWaiting(
  List<SyncFile>? files, {
  required DateTime? lastSync,
  Set<String> pending = const {},
  Map<String, DateTime> exchanged = const {},
  Map<String, int?> known = const {},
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
          (pending.contains(file.path) ||
              (file.modified.isAfter(lastSync) &&
                  known[nfcPath(file.path)] !=
                      file.modified.millisecondsSinceEpoch) ||
              (known.isNotEmpty && !known.containsKey(nfcPath(file.path)))) &&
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
