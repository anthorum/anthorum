part of '../nextcloud_sync.dart';

typedef _SyncState = ({
  Map<String, SyncCursor> cursors,
  bool recovered,
  bool remoteMismatch,
  String? rootEtag,
  Map<String, String?> folders,
  bool legacy,
});

typedef _CachedSyncState = ({
  String remoteKey,
  int size,
  int modifiedMs,
  _SyncState state,
});

/// The last state read or written per state file. Keyed by path as well as
/// vault: Nextcloud and each paired device have their own file, and polls that
/// alternate between them must not evict each other. A vault of 28k files has
/// a 10 MB state, so a miss costs a large decode on the UI isolate.
final Expando<Map<String, _CachedSyncState>> _syncStateCache = Expando();

/// The states already looked for among half-finished writes.
final Expando<Set<String>> _strandedStates = Expando();

/// A cursor as [SyncCursor.fromJson] would read it back.
SyncCursor _storedCursor(SyncCursor cursor) =>
    cursor.uploadedSha256 != null || cursor.localSha256 == null
    ? cursor
    : SyncCursor.fromJson(cursor.toJson());

_SyncState _copySyncState(_SyncState state) => (
  cursors: Map.of(state.cursors),
  recovered: state.recovered,
  remoteMismatch: state.remoteMismatch,
  rootEtag: state.rootEtag,
  folders: Map.of(state.folders),
  legacy: state.legacy,
);

@visibleForTesting
Future<
  ({
    Map<String, SyncCursor> cursors,
    bool recovered,
    bool remoteMismatch,
    String? rootEtag,
    Map<String, String?> folders,
    bool legacy,
  })
>
loadSyncStateForTesting(NextcloudSync sync, Vault vault) =>
    sync._loadSyncState(vault);

@visibleForTesting
Future<void> saveSyncStateForTesting(
  NextcloudSync sync,
  Vault vault,
  Map<String, SyncCursor> cursors, {
  String? rootEtag,
  Map<String, String?>? folders,
}) => sync._saveSyncState(vault, cursors, rootEtag: rootEtag, folders: folders);

extension _SyncStatePersistence on NextcloudSync {
  bool _isChanged(DateTime? now, int? previousMillis) {
    if (now == null) return false;
    if (previousMillis == null) return true;
    return now.millisecondsSinceEpoch != previousMillis;
  }

  bool _isSyncInternal(String path) =>
      isSyncInternalPath(path) || config.isPeer && isGroupMemberPath(path);

  String get _remoteKey {
    // A peer's loopback port changes every run; its identity is the peer id.
    if (config.isPeer) {
      return sha256.convert(utf8.encode('peer:${config.peerId}')).toString();
    }
    final root = config.rootUri;
    final normalized = Uri(
      scheme: root.scheme.toLowerCase(),
      host: root.host.toLowerCase(),
      port: root.hasPort ? root.port : null,
      path: root.path,
    );
    return sha256
        .convert(utf8.encode('$normalized\n${config.username.trim()}'))
        .toString();
  }

  Future<_SyncState> _loadSyncState(Vault vault) async {
    final path = config.syncStatePath;
    var present = await vault.storage.exists(path);
    if (!present && ((_strandedStates[vault] ??= {}).add(path))) {
      // Killed while it replaced this file: without its memory a sync takes a
      // deleted page for a new one. Once per start, as nothing strands later.
      final folder = path.substring(0, path.lastIndexOf('/'));
      if (await vault.storage.exists(folder)) {
        await recoverStrandedWrites(
          vault.storage,
          await vault.storage.list(path: folder),
        );
        present = await vault.storage.exists(path);
      }
    }
    if (!present) {
      return (
        cursors: <String, SyncCursor>{},
        recovered: false,
        remoteMismatch: false,
        rootEtag: null,
        folders: <String, String?>{},
        legacy: false,
      );
    }
    final stat = await vault.storage.stat(path);
    final remoteKey = _remoteKey;
    final cached = _syncStateCache[vault]?[path];
    final size = stat?.size;
    final modifiedMs = stat?.modified?.millisecondsSinceEpoch;
    if (size != null &&
        modifiedMs != null &&
        cached != null &&
        cached.remoteKey == remoteKey &&
        cached.size == size &&
        cached.modifiedMs == modifiedMs) {
      return _copySyncState(cached.state);
    }
    final source = await vault.storage.readText(path);
    try {
      final decoded = jsonDecode(source);
      if (decoded is! Map || decoded['cursors'] is! Map) {
        throw const FormatException('sync state requires a cursors map');
      }
      // `schema` and `remoteKey` absent means the file predates those fields,
      // and both are deliberately tolerated rather than treated as unknown.
      // An audit flagged this as "absent read as current", the same shape as a
      // real bug elsewhere — but here the safe-looking alternatives are worse.
      // Rejecting the file discards a deliberate, tested migration; accepting
      // it as *recovered* turns every path into a comparison and hands the
      // user a conflict per file on their first sync after upgrading. And the
      // risk it guards against is not real: an unbound cursor carries a
      // server-generated etag, so against a different server it simply fails
      // to match and the pass re-decides the path correctly. Each cursor entry
      // is validated on its own by _validSyncCursor regardless.
      if (decoded['schema'] != null && decoded['schema'] != 2) {
        throw const FormatException('unsupported sync state schema');
      }
      if (decoded['remoteKey'] != null && decoded['remoteKey'] is! String) {
        throw const FormatException('sync state remoteKey must be a string');
      }
      if (decoded['rootEtag'] != null && decoded['rootEtag'] is! String) {
        throw const FormatException('sync state rootEtag must be a string');
      }
      final storedRemoteKey = decoded['remoteKey'] as String?;
      if (storedRemoteKey != null && storedRemoteKey != _remoteKey) {
        return (
          cursors: <String, SyncCursor>{},
          recovered: false,
          remoteMismatch: true,
          rootEtag: null,
          folders: <String, String?>{},
          legacy: false,
        );
      }
      final cursors = <String, SyncCursor>{};
      var normalizedKeys = false;
      for (final entry in (decoded['cursors'] as Map).entries) {
        if (entry.key is! String || entry.value is! Map) {
          throw const FormatException('sync cursor must be a map');
        }
        final cursor = (entry.value as Map).cast<String, Object?>();
        if (!_validSyncCursor(cursor)) {
          throw const FormatException('sync cursor has invalid fields');
        }
        final key = nfcPath(entry.key as String);
        normalizedKeys |= key != entry.key;
        cursors[key] = SyncCursor.fromJson(cursor);
      }
      final state = (
        cursors: cursors,
        recovered: false,
        remoteMismatch: false,
        rootEtag: decoded['rootEtag'] as String?,
        folders: {
          for (final entry in ((decoded['folders'] as Map?) ?? {}).entries)
            nfcPath(entry.key as String): entry.value as String?,
        },
        // Written before `schema`/`remoteKey` existed. Accepted rather than
        // discarded — that migration is deliberate — but reported, so the pass
        // rewrites the file and the ambiguity lasts exactly one pass instead
        // of until something else happens to change.
        legacy:
            normalizedKeys ||
            decoded['schema'] == null ||
            decoded['remoteKey'] == null,
      );
      if (!state.recovered &&
          !state.remoteMismatch &&
          size != null &&
          modifiedMs != null) {
        (_syncStateCache[vault] ??= {})[path] = (
          remoteKey: remoteKey,
          size: size,
          modifiedMs: modifiedMs,
          state: _copySyncState(state),
        );
      }
      return state;
    } catch (error) {
      if (error is! FormatException && error is! TypeError) rethrow;
      final modified =
          (await vault.storage.stat(path))?.modified?.millisecondsSinceEpoch ??
          DateTime.now().millisecondsSinceEpoch;
      final archive = path.replaceFirst(
        RegExp(r'\.json$'),
        '.corrupt-$modified.json',
      );
      if (!await vault.storage.exists(archive)) {
        await vault.storage.writeText(archive, source);
      }
      return (
        cursors: <String, SyncCursor>{},
        recovered: true,
        remoteMismatch: false,
        rootEtag: null,
        folders: <String, String?>{},
        legacy: false,
      );
    }
  }

  Future<void> _saveSyncState(
    Vault vault,
    Map<String, SyncCursor> state, {
    String? rootEtag,
    Map<String, String?>? folders,
  }) async {
    final path = config.syncStatePath;
    final remoteKey = _remoteKey;
    final _SyncState next = (
      cursors: {
        for (final e in state.entries) nfcPath(e.key): _storedCursor(e.value),
      },
      recovered: false,
      remoteMismatch: false,
      rootEtag: rootEtag,
      folders: {
        for (final e in (folders ?? const <String, String?>{}).entries)
          nfcPath(e.key): e.value,
      },
      legacy: false,
    );
    // Most full passes find nothing to do. Rewriting the same megabytes wears
    // the disk and used to throw the cache away.
    final cached = _syncStateCache[vault]?[path];
    if (cached != null &&
        !cached.state.legacy &&
        cached.remoteKey == remoteKey &&
        cached.state.rootEtag == next.rootEtag &&
        mapEquals(cached.state.folders, next.folders) &&
        mapEquals(cached.state.cursors, next.cursors)) {
      final onDisk = await vault.storage.stat(path);
      if (onDisk != null &&
          onDisk.size == cached.size &&
          onDisk.modified?.millisecondsSinceEpoch == cached.modifiedMs) {
        return;
      }
    }
    _syncStateCache[vault]?.remove(path);
    await vault.storage.writeText(
      path,
      jsonEncode({
        'schema': 2,
        'remoteKey': remoteKey,
        'rootEtag': ?rootEtag,
        'folders': ?folders,
        'cursors': {
          for (final e in next.cursors.entries) e.key: e.value.toJson(),
        },
      }),
    );
    final written = await vault.storage.stat(path);
    final size = written?.size;
    final modifiedMs = written?.modified?.millisecondsSinceEpoch;
    if (size == null || modifiedMs == null) return;
    (_syncStateCache[vault] ??= {})[path] = (
      remoteKey: remoteKey,
      size: size,
      modifiedMs: modifiedMs,
      state: next,
    );
  }

  Future<void> _trace(Vault vault, List<Map<String, Object?>> events) async {
    // App-storage vaults keep the trace in private storage; logcat is the
    // only way to read stage timings off a release build.
    for (final e in events) {
      if (e['stageMillis'] == null) continue;
      // ignore: avoid_print
      print(
        'ANTHORUM_SYNC ${e['trigger']} ${e['event']} ${jsonEncode(e['stageMillis'])} '
        'propfind=${jsonEncode(e['propfindMillis'])} '
        'folders=${e['listedFolders']} entries=${e['listedEntries']}',
      );
    }
    try {
      await _appendTrace(vault, events);
    } catch (_) {
      // Diagnostics must never stop file synchronization.
    }
  }

  Future<void> _appendTrace(Vault vault, List<Map<String, Object?>> events) =>
      appendVaultTrace(vault, events);
}

/// Whether [decision] left the two sides with different texts. What a person
/// who only reads the vault changed stays here on purpose and is not in it.
bool _leavesDifferent(SyncDecision decision) =>
    decision.action == SyncAction.conflict ||
    decision.reason.endsWith('-remote-moved') ||
    const {
      _waitsForFastLine,
      'unresolved-conflict',
      'waits-for-device',
      'left-to-server',
      'remote-changed-during-upload',
      'remote-changed-during-delete',
    }.contains(decision.reason);

extension SyncedTimes on NextcloudSync {
  /// Every file the other side has, with the change time this device's copy
  /// had when both held the same.
  Future<Map<String, int?>> syncedTimes(Vault vault) async => {
    for (final MapEntry(:key, :value) in (await _loadSyncState(
      vault,
    )).cursors.entries)
      key: value.localMillis,
  };
}
