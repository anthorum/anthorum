part of '../nextcloud_sync.dart';

bool isSyncInternalPath(String path) =>
    !isSyncableVaultPath(path) ||
    path.startsWith('.anthorum/') ||
    path.startsWith('.tylog/') ||
    path.startsWith('_index/') ||
    path.contains('.remote-conflict-') ||
    path.endsWith('.tmp') ||
    isSafBackupPath(path);

/// Appends diagnostic events to `.anthorum/sync_trace.jsonl`, trimming the file
/// when it grows past half a megabyte.
///
/// Top-level rather than a method on [NextcloudSync] because indexing needs it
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

bool isMachineRevisionPath(String path) =>
    path.startsWith('_system/revisions/') && path.endsWith('.json');

/// A path holding a regenerable cache rather than anything a user wrote.
///
/// Index donors are the only such thing inside the sync allowlist. They matter
/// here because the two halves of the donor mechanism disagree by design:
/// `pruneUnusable` deletes a donor this build cannot read, and the sync engine
/// cannot tell that deletion from a user deleting a file. When a schema bump
/// crosses with the publishing device republishing — exactly what happened on
/// the P30 at 15:47 with `_system/index/cli-7e1afd3ac405.json` — the two race
/// and produce a conflict over a cache file, which is nobody's idea of
/// something to review.
///
/// Nothing is lost by taking the remote copy: a donor is derived data, and the
/// worst case is that this device prunes it again on the next scan.
bool isRegenerableCachePath(String path) =>
    path.startsWith('_system/index/') && path.endsWith('.json');

// The leftover predicates and the sweep itself now live in anthorum_core, beside
// the maintenance routine that runs them, so the CLI sweeps too. Notes kept
// there: a `.tmp` that outlives its rename is dead weight nothing will ever
// look at again (three were sitting in the live vault, the oldest three weeks
// old, two of them whole articles that never landed), and the forked-lock
// pattern is matched exactly rather than generalised to "anything with (n)" —
// `Report (1).typ` is perfectly ordinary user content and a broader sweep would
// delete notes.

/// This device's own bookkeeping inside the syncable `_system/` tree: reading
/// progress (rewritten on every note open) and the index donor (rewritten
/// after every scan). Both are per-device by path, so uploading one tells us
/// only that *we* wrote it — never that the vault's content moved.
///
/// Worker heartbeats (`_system/workers/<host>.json`) are the same kind: the
/// Mac worker rewrites its file every minute, and counting that as content
/// made every phone poll sync and rescan the whole vault.
bool isDeviceScopedVaultPath(String path) =>
    path.startsWith('_system/reading/') ||
    path.startsWith('_system/workers/') ||
    // Rewritten by every healer run.
    path == '_system/heal/last-run.json' ||
    path.startsWith('${Vault.indexDonorsPath}/');

bool isSyncableVaultPath(String path) => sync_paths.isSyncableVaultPath(path);

bool isNextcloudManagedVault(
  Directory vault, {
  Map<String, String>? environment,
  bool? desktop,
}) {
  if (!(desktop ?? (Platform.isMacOS || Platform.isLinux))) return false;
  final home = (environment ?? Platform.environment)['HOME'];
  if (home == null) return false;
  // Only macOS and Linux reach here in the app, so paths are POSIX. A test on
  // a Windows host would get the working directory prefixed by `absolute`.
  final path = vault.path.startsWith('/') ? vault.path : vault.absolute.path;
  return path == '$home/Nextcloud' ||
      path.startsWith('$home/Nextcloud/') ||
      (path.startsWith('$home/Library/CloudStorage/') &&
          path
              .substring('$home/Library/CloudStorage/'.length)
              .split('/')
              .first
              .toLowerCase()
              .contains('nextcloud'));
}

/// Whether a path holds text we may reason about line-wise.
bool isTextSyncPath(String path) => const {
  '.typ',
  '.yml',
  '.yaml',
  '.json',
  '.txt',
  '.md',
  '.csv',
}.any(path.toLowerCase().endsWith);
