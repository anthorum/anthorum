import 'dart:async';

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:anthorum_core/image_identity.dart';
import 'package:anthorum_core/safe_file_name.dart';
import 'package:anthorum_core/scanner.dart' show recoverStrandedWrites;
import 'package:anthorum_core/sync_paths.dart' as sync_paths;
import 'package:anthorum_core/maintenance.dart';
import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart'
    show compute, listEquals, mapEquals, visibleForTesting;
import 'secure_storage.dart';
// ignore: depend_on_referenced_packages
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'http_limits.dart';
import 'nextcloud_sync/chunked_upload.dart';
import 'nextcloud_sync/conflict_merge.dart';
import 'nextcloud_sync/dav_xml.dart';
import 'nextcloud_sync/line_merge.dart';
import 'nextcloud_sync/nfc.dart';
import 'p2p/serial_runner.dart';
import 'p2p/sync_history.dart';
import 'sync_versions.dart' show keepSyncVersion, keptOnDelete;
import 'vault.dart';
import 'vault_storage.dart';
import 'write_turns.dart';

export 'package:anthorum_core/maintenance.dart'
    show
        isForkedVaultLockPath,
        isOrphanedTempPath,
        isSafBackupPath,
        orphanTempGrace,
        sweepVaultLeftovers;

part 'nextcloud_sync/conflicts.dart';
part 'nextcloud_sync/path_sync.dart';
part 'nextcloud_sync/sync_state.dart';
part 'nextcloud_sync/webdav_client.dart';
part 'nextcloud_sync/remote_listing.dart';
part 'nextcloud_sync/vault_paths.dart';
part 'nextcloud_sync/conflict_store.dart';
part 'nextcloud_sync/sync_result.dart';

class NextcloudConfig {
  const NextcloudConfig({
    required this.serverUrl,
    required this.username,
    required this.password,
    this.remoteFolder = earlierRemoteFolder,
    this.kind = 'nextcloud',
    this.peerId,
  });

  /// The folder a new setup offers.
  static const newRemoteFolder = 'Anthorum';

  /// The folder of vaults set up before the app was renamed. A saved setup
  /// that names none means this one.
  static const earlierRemoteFolder = 'TyLogVault';

  final String serverUrl;
  final String username;
  final String password;
  final String remoteFolder;

  /// `nextcloud`, `webdav`, or `peer`: a paired device's vault served as plain
  /// WebDAV through the local P2P tunnel (`serverUrl` is a loopback port that
  /// changes every run, so its sync state is keyed by [peerId] instead).
  final String kind;
  final String? peerId;

  bool get isPeer => kind == 'peer' && (peerId?.isNotEmpty ?? false);
  bool get isWebDav => kind == 'webdav' || kind == 'peer';

  /// The vault-pending-writes key for this remote: null for the server.
  String? get pendingKey => isPeer ? peerId : null;

  /// Each remote keeps its own cursors: one shared file would be reset every
  /// time a different remote synced (see `remoteKey` in sync_state.dart).
  String get syncStatePath => isPeer
      ? '.anthorum/sync_state.peer-${peerId!.length > 16 ? peerId!.substring(0, 16) : peerId}.json'
      : '.anthorum/sync_state.json';

  bool get isReady {
    final server = Uri.tryParse(serverUrl.trim());
    final folders = _remoteFolders;
    if (server == null) return false;
    // ponytail: https required; http only to loopback (local/test dav). Basic auth
    // over cleartext http to a public host would leak the password on the wire.
    final loopback =
        server.host == 'localhost' ||
        (InternetAddress.tryParse(server.host)?.isLoopback ?? false);
    final schemeOk =
        server.scheme == 'https' || (server.scheme == 'http' && loopback);
    return schemeOk &&
        server.host.isNotEmpty &&
        username.trim().isNotEmpty &&
        password.isNotEmpty &&
        (isWebDav || folders.isNotEmpty) &&
        !folders.any((folder) => folder == '.' || folder == '..');
  }

  List<String> get _remoteFolders => remoteFolder
      .trim()
      .split('/')
      .where((folder) => folder.isNotEmpty)
      .toList();

  Uri get rootUri {
    final base = Uri.parse(serverUrl.trim().replaceFirst(RegExp(r'/+$'), ''));
    if (isWebDav) {
      return base.replace(
        path: '${base.path.replaceFirst(RegExp(r'/+$'), '')}/',
      );
    }
    if (base.path.contains('/remote.php/dav/files/')) {
      return base.path.endsWith('/')
          ? base
          : base.replace(path: '${base.path}/');
    }
    return base.replace(
      path:
          '${base.path.replaceFirst(RegExp(r'/+$'), '')}/remote.php/dav/files/${username.trim()}/${_remoteFolders.join('/')}/',
    );
  }

  bool get usesDirectWebDavUrl =>
      isWebDav ||
      Uri.parse(serverUrl.trim()).path.contains('/remote.php/dav/files/');

  Uri get filesUri {
    if (usesDirectWebDavUrl) return rootUri;
    final base = Uri.parse(serverUrl.trim().replaceFirst(RegExp(r'/+$'), ''));
    return base.replace(
      path:
          '${base.path.replaceFirst(RegExp(r'/+$'), '')}/remote.php/dav/files/${username.trim()}/',
    );
  }

  NextcloudConfig withPassword(String password) => NextcloudConfig(
    serverUrl: serverUrl,
    username: username,
    password: password,
    remoteFolder: remoteFolder,
    kind: kind,
    peerId: peerId,
  );

  // ponytail: password lives in the OS keystore only, never in vaults.json /
  // nextcloud.json. `password` is intentionally absent from toJson.
  Map<String, Object?> toJson() => {
    'serverUrl': serverUrl,
    'username': username,
    'remoteFolder': remoteFolder,
    if (kind != 'nextcloud') 'kind': kind,
    if (peerId != null) 'peerId': peerId,
  };

  static NextcloudConfig fromJson(Map<String, Object?> json) => NextcloudConfig(
    serverUrl: json['serverUrl'] as String? ?? json['url'] as String? ?? '',
    username: json['username'] as String? ?? '',
    // Legacy inline password (pre-keystore files); migrated out on next load/save.
    password: json['password'] as String? ?? '',
    remoteFolder: json['remoteFolder'] as String? ?? earlierRemoteFolder,
    kind: json['kind'] as String? ?? 'nextcloud',
    peerId: json['peerId'] as String?,
  );

  static const _secure = SafeSecureStorage();
  static String _secretKey(String? vaultId) =>
      'nextcloud-password-${vaultId ?? '__default__'}';

  Future<void> saveSecret({String? vaultId}) =>
      _secure.write(key: _secretKey(vaultId), value: password);

  static Future<String?> readSecret({String? vaultId}) =>
      _secure.read(key: _secretKey(vaultId));

  static Future<void> deleteSecret({String? vaultId}) =>
      _secure.delete(key: _secretKey(vaultId));

  static Future<File> settingsFile({String? vaultId}) async {
    final base = await getApplicationDocumentsDirectory();
    final suffix = vaultId == null
        ? ''
        : '-${sha256.convert(utf8.encode(vaultId))}';
    return File('${base.path}/nextcloud$suffix.json');
  }

  static Future<NextcloudConfig?> load({String? vaultId}) async {
    final file = await settingsFile(vaultId: vaultId);
    if (!await file.exists()) return null;
    final NextcloudConfig config;
    try {
      config = fromJson(
        jsonDecode(await file.readAsString()) as Map<String, Object?>,
      );
    } on FormatException {
      // Cut off or damaged: no server set up here, not a vault that won't open.
      return null;
    } on TypeError {
      return null;
    }
    final secret = await readSecret(vaultId: vaultId);
    if (secret != null) return config.withPassword(secret);
    // Migrate a legacy inline password into the keystore and strip it from disk.
    if (config.password.isNotEmpty) await config.save(vaultId: vaultId);
    return config;
  }

  Future<void> save({String? vaultId}) async {
    await saveSecret(vaultId: vaultId);
    final file = await settingsFile(vaultId: vaultId);
    await writeFileAtomic(file, utf8.encode(jsonEncode(toJson())));
  }
}

enum RemoteVaultKind { missing, empty, validVault, nonVault }

enum InitialSyncMode { uploadLocal, downloadRemote, safeMerge }

InitialSyncMode initialSyncModeFor({
  required bool localHasData,
  required bool remoteHasData,
}) => localHasData && !remoteHasData
    ? InitialSyncMode.uploadLocal
    : !localHasData && remoteHasData
    ? InitialSyncMode.downloadRemote
    : InitialSyncMode.safeMerge;

/// [config], or the same with the folder from before the app was renamed: when
/// the offered new name is not on the server and the vault is still under the
/// old one, a second vault beside it is never what the person wants.
Future<NextcloudConfig> withEarlierVault(NextcloudConfig config) async {
  if (config.usesDirectWebDavUrl ||
      config.remoteFolder.trim() != NextcloudConfig.newRemoteFolder) {
    return config;
  }
  final offered = await NextcloudSync(config).inspectRemoteVault();
  if (offered.kind != RemoteVaultKind.missing) return config;
  final earlier = NextcloudConfig(
    serverUrl: config.serverUrl,
    username: config.username,
    password: config.password,
  );
  final there = await NextcloudSync(earlier).inspectRemoteVault();
  return there.kind == RemoteVaultKind.validVault ? earlier : config;
}

class RemoteVaultInspection {
  const RemoteVaultInspection(this.kind, {this.userFileCount = 0});

  final RemoteVaultKind kind;
  final int userFileCount;
}

class LocalSyncInspection {
  const LocalSyncInspection({
    required this.userFileCount,
    required this.pristineStarterPaths,
  });

  final int userFileCount;
  final List<String> pristineStarterPaths;

  bool get hasUserContent => userFileCount > 0;
}

Future<LocalSyncInspection> inspectLocalSync(Vault vault) async {
  var userFiles = 0;
  final pristine = <String>[];
  for (final entry in await vault.storage.list(recursive: true)) {
    if (entry.isDirectory || !isSyncableVaultPath(entry.path)) continue;
    if (entry.path.startsWith('_system/')) continue;
    if (entry.path.startsWith('daily/') && entry.path.endsWith('.typ')) {
      final source = await vault.storage.readText(entry.path);
      if (isPristineStarterNote(entry.path, source)) {
        pristine.add(entry.path);
        continue;
      }
    }
    userFiles++;
  }
  pristine.sort();
  return LocalSyncInspection(
    userFileCount: userFiles,
    pristineStarterPaths: pristine,
  );
}

/// A poll is skippable only when both collection etags are known and match,
/// and the caller knows there are no unsaved local edits.
bool canSkipPoll({
  required bool dirty,
  required String? lastEtag,
  required String? currentEtag,
}) {
  if (dirty) return false;
  final previous = NextcloudSync._normEtag(lastEtag);
  final current = NextcloudSync._normEtag(currentEtag);
  return previous != null &&
      previous.isNotEmpty &&
      current != null &&
      current.isNotEmpty &&
      previous == current;
}

/// A WebDAV request that completed with a definitive error status. Unlike a
/// dropped connection (a plain [HttpException]/[SocketException]), retrying
/// cannot change the outcome, so [NextcloudSync._retryTransient] rethrows these
/// at once instead of burning the retry budget at every sync stage.
class WebDavStatusException extends HttpException {
  WebDavStatusException(super.message, this.statusCode);

  final int statusCode;
}

/// A cooperative stop after saving progress for the next run.
class SyncCancelled implements Exception {}

/// More failed files than this in one run means something every file hits
/// (a dropped network, a broken server): stop instead of trying them all.
const maxFailedPathsPerRun = 25;

/// Errors no other file can get past.
bool _stopsWholeRun(Object error) =>
    error is SyncCancelled ||
    error is SyncDeferred ||
    (error is WebDavStatusException &&
        const {401, 403, 507}.contains(error.statusCode));

class NextcloudSync {
  NextcloudSync(
    this.config, {
    this.onProgress,
    this.canReplaceLocal,
    this.onLocalContentChanged,
    bool? isWindows,
  }) : isWindows = isWindows ?? Platform.isWindows;

  /// Raised when the remote copy changed into something genuinely different
  /// while the user was deciding, so their choice was made about content that
  /// is no longer there.
  ///
  /// Only reached after one refresh-and-recompare: a file re-uploaded with
  /// identical bytes moves its etag without changing anything the user saw,
  /// and that case now proceeds instead of failing. Named so tests and
  /// [friendlySyncError] can pin it.
  static const remoteMovedDuringResolve =
      'Nextcloud changed this file while you were deciding. '
      'Reopen the conflict to see the new version.';

  final NextcloudConfig config;
  final void Function(String stage, String? path)? onProgress;
  final bool Function(String path)? canReplaceLocal;
  final void Function(String path)? onLocalContentChanged;
  final bool isWindows;
  final _windowsSkippedPaths = <String>{};

  // One object serves one call ([sync], [resolveConflict], ...): the call
  // closes this client when it ends, so a second one needs a new object.
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
  Future<Directory>? _tempFolder;

  /// Set while a person waits for one choice to be carried out: an unreachable
  /// server is said within seconds, and they can press again.
  bool _personWaits = false;
  final _remoteWrites = <String>{};

  /// How many sent files one run reads back itself to confirm them. After more
  /// writes than this the cursors are also saved before the check starts.
  @visibleForTesting
  static int readBackLimit = 20;
  bool _localContentChanged = false;
  var _listedFolders = 0;
  var _listedEntries = 0;
  // Where PROPFIND time goes (connect, server wait, body, parse), summed per
  // run. It separates a slow server from a lossy phone link.
  final _propfindMillis = <String, int>{};
  // Concurrent uploads into a new folder wait for the same MKCOL.
  final _ensuredParents = <String, Future<void>>{};

  /// The files this remote and this device have both had, by the record of
  /// their last sync; empty when there is none.
  Future<Set<String>> syncedPaths(Vault vault) async =>
      (await _loadSyncState(vault)).cursors.keys.toSet();

  void _recordLocalContentChange(String path) {
    if (!isDeviceScopedVaultPath(path)) {
      _localContentChanged = true;
      onLocalContentChanged?.call(path);
    }
  }

  /// How often a run may persist its cursor map mid-loop.
  ///
  /// Bounds checkpoint cost by wall-clock instead of by vault size — see the
  /// comment at the call site. `@visibleForTesting` so a test can drive many
  /// checkpoints without waiting real seconds.
  @visibleForTesting
  static Duration checkpointInterval = const Duration(seconds: 5);

  static Duration propfindBodyTimeout = const Duration(seconds: 60);
  static List<Duration> connectionRetryDelays = const [
    Duration(seconds: 1),
    Duration(seconds: 3),
  ];
  // ponytail: fixed schedule (~50 s total) for 423/429/500 (_retryTransient);
  // honour Retry-After if a server ever needs longer.
  static List<Duration> busyRetryDelays = const [
    Duration(seconds: 2),
    Duration(seconds: 8),
    Duration(seconds: 15),
    Duration(seconds: 25),
  ];

  /// Cheap, conservative preflight for a background poll: uncertain remote
  /// state falls through to a full sync.
  ///
  /// Deliberately does *not* verify the local tree against the cursors. That
  /// check costs a full recursive listing (~2.3s of the storage thread on a
  /// 1700-note SAF vault, every 25s) and this is not the path local edits
  /// travel: an edit schedules its own sync through
  /// `WorkspaceController.queueCloudSync`, and `sync()` still runs the local
  /// check on every startup, resume and manual run. What this gives up is
  /// noticing a local change made by *another app* during a poll — that now
  /// waits for the next full scan (at most ten minutes) instead.

  // Nextcloud quotes the etag in PROPFIND (getetag) but not in the PUT `oc-etag`
  // header, so a stored upload etag never string-matches the next PROPFIND and
  // every upload looks like a remote change → spurious download (ping-pong).
  // Apache also adds `-gzip` to GET etags for compressed representations.
  // Canonicalize those, surrounding quotes and a weak `W/` prefix for compares
  // and cursor storage; the raw etag is still sent verbatim in If-Match.
  static String? _normEtag(String? etag) {
    if (etag == null) return null;
    var value = etag.trim();
    if (value.toLowerCase().startsWith('w/')) value = value.substring(2);
    return value.replaceAll('"', '').replaceFirst(RegExp(r'-gzip$'), '');
  }

  Future<bool> pollIsUnchanged(
    Vault vault, {
    required bool dirty,
    Future<void> Function(bool changed)? onProbe,
  }) async {
    try {
      if (dirty || vault.hasPendingSyncWrites || !vault.syncScanIsFresh) {
        return false;
      }
      final state = await _loadSyncState(vault);
      if (config.isWebDav ||
          state.recovered ||
          state.remoteMismatch ||
          state.rootEtag == null ||
          state.folders[''] == null ||
          state.cursors.values.any((cursor) => !cursor.remoteConfirmed) ||
          (await loadSyncConflicts(vault)).isNotEmpty) {
        return false;
      }
      final currentEtag = await _retryTransient(_rootEtag);
      final unchanged = canSkipPoll(
        dirty: dirty,
        lastEtag: state.rootEtag,
        currentEtag: currentEtag,
      );
      await onProbe?.call(!unchanged);
      return unchanged;
    } catch (_) {
      vault.lastFullSyncScan = null;
      return false;
    } finally {
      await _finish();
    }
  }

  Future<RemoteVaultInspection> inspectRemoteVault() async {
    try {
      final result = await _remoteFiles(
        allowMissing: true,
        includeNonSyncable: true,
      );
      if (result == null) {
        return const RemoteVaultInspection(RemoteVaultKind.missing);
      }
      final remote = result.files;
      if (remote.isEmpty) {
        return const RemoteVaultInspection(RemoteVaultKind.empty);
      }
      final userFiles = remote.keys
          .where(
            (path) => isSyncableVaultPath(path) && !path.startsWith('_system/'),
          )
          .length;
      return RemoteVaultInspection(
        remote.containsKey('_system/tylog.typ')
            ? RemoteVaultKind.validVault
            : RemoteVaultKind.nonVault,
        userFileCount: userFiles,
      );
    } finally {
      await _finish();
    }
  }

  static final _vaultRuns = <Object, Future<void>>{};
  static final _lastWindowsSkipped = <Object, List<String>>{};

  Future<SyncResult> sync(
    Vault vault, {
    String trigger = 'manual',
    InitialSyncMode? initialMode,
    bool pushOnly = false,
    bool remoteChanged = false,
    bool Function()? isCancelled,
  }) async {
    final key = vault.storage.syncIdentity;
    final previous = _vaultRuns[key] ?? Future<void>.value();
    final done = Completer<void>();
    _vaultRuns[key] = done.future;
    await previous;
    _windowsSkippedPaths.clear();
    final storage = vault.storage is CompositeVaultStorage
        ? (vault.storage as CompositeVaultStorage).main
        : vault.storage;
    var acquired = false;
    try {
      await storage.checkVaultFormat(fresh: true);
      if (storage is AndroidTreeVaultStorage) {
        await storage.acquireSync();
        acquired = true;
      }
      return await _sync(
        vault,
        trigger: trigger,
        initialMode: initialMode,
        pushOnly: pushOnly,
        remoteChanged: remoteChanged,
        isCancelled: isCancelled,
      );
    } finally {
      try {
        if (acquired) await (storage as AndroidTreeVaultStorage).releaseSync();
      } finally {
        done.complete();
        if (identical(_vaultRuns[key], done.future)) _vaultRuns.remove(key);
      }
    }
  }

  Future<SyncResult> _sync(
    Vault vault, {
    String trigger = 'manual',
    InitialSyncMode? initialMode,
    bool pushOnly = false,
    bool remoteChanged = false,
    bool Function()? isCancelled,
  }) async {
    _localContentChanged = false;
    final runId = DateTime.now().toUtc().microsecondsSinceEpoch.toString();
    var stage = 'start';
    String? currentPath;
    var up = 0;
    var upContent = 0;
    var down = 0;
    var downContent = 0;
    var downReading = false;
    var skip = 0;
    var conflict = 0;
    var repaired = 0;
    var renamed = 0;
    var deletedLocal = 0;
    var deletedRemote = 0;
    var remoteCount = 0;
    var cursorsDirty = false;
    String? freshRootEtag;
    Map<String, String?>? freshFolders;
    var pushRaced = false;
    Map<String, SyncCursor>? syncState;
    RemoteArchiveSnapshot? archiveSnapshot;
    var pristineStarterPaths = const <String>[];
    final decisions = <SyncDecision>[];
    // Files really moved so far, for the history, whatever ends the run.
    final changes = <SyncChange>[];
    void moved(String path, SyncChangeKind kind, {required bool incoming}) {
      changes.add(
        SyncChange(
          at: DateTime.now().toUtc(),
          path: path,
          kind: kind,
          incoming: incoming,
          remote: config.peerId,
        ),
      );
    }

    // Per-stage wall time, accumulated through the hook every stage already
    // calls. Measured on a real device, a pass that transferred nothing still
    // took 30-57s and even the no-change shortcut cost 21-25s — with no way to
    // tell which stage that was. The trace is buffered and written once per
    // run, so this costs nothing extra in I/O.
    //
    // Keyed on the stage *name* with the per-file suffix stripped, or the
    // 11,604 `sync-file i/N` transitions would each be their own bucket.
    final stageMillis = <String, int>{};
    final stageWatch = Stopwatch()..start();
    var stageStartedAt = 0;
    void progress(String next, [String? path]) {
      final bucket = stage.startsWith('sync-file')
          ? 'sync-file'
          : stage.startsWith('verify-remote-writes')
          ? 'verify-remote-writes'
          : stage.startsWith('download-archive')
          ? 'download-archive'
          : stage;
      stageMillis[bucket] =
          (stageMillis[bucket] ?? 0) +
          (stageWatch.elapsedMilliseconds - stageStartedAt);
      stageStartedAt = stageWatch.elapsedMilliseconds;
      stage = next;
      currentPath = path;
      onProgress?.call(next, path);
    }

    /// Closes out the stage in flight so the last one is not lost.
    Map<String, int> stageProfile() {
      progress(stage);
      return {
        for (final entry in stageMillis.entries)
          if (entry.value > 0) entry.key: entry.value,
      };
    }

    // ponytail: trace events are buffered and written once per sync (one SAF
    // write instead of a full read+rewrite per event); a hard process kill
    // loses that run's trace, acceptable for diagnostics.
    // Local writes this pass will have accounted for by the time it completes.
    // Snapshotted before any work so a save landing mid-pass is not cleared
    // unseen.
    final coveredWrites = vault.pendingSyncWritesFor(config.pendingKey);
    final hadLocalWrites = coveredWrites.isNotEmpty;
    var skippedLocalScan = false;
    final deferredLocalPaths = <String>{};

    /// The push/shortcut local listing, reused by the full path.
    ({List<VaultStorageEntry> raw, Map<String, VaultStorageEntry> syncable})?
    scannedListing;

    final traceEvents = <Map<String, Object?>>[];
    progress(stage);
    traceEvents.add({
      'timestamp': DateTime.now().toUtc().toIso8601String(),
      'runId': runId,
      'event': 'started',
      'trigger': trigger,
    });
    void checkCancellation() {
      if (isCancelled?.call() == true) throw SyncCancelled();
    }

    /// Confirms what this run sent. After a big upload that takes a while, so
    /// the cursors are on disk before it starts: a quit loses none of them.
    Future<void> verifyWrites(
      Map<String, SyncCursor> cursors,
      Map<String, String?> folders,
      String? rootEtag,
    ) async {
      if (_remoteWrites.length > readBackLimit) {
        await _saveSyncState(vault, cursors, rootEtag: rootEtag);
      }
      final left = await _refreshWrittenFolders(cursors, folders, (done, all) {
        checkCancellation();
        progress('verify-remote-writes $done/$all');
      });
      if (left == 0) return;
      traceEvents.add({
        'timestamp': DateTime.now().toUtc().toIso8601String(),
        'runId': runId,
        'event': 'uploads-left-to-confirm',
        'trigger': trigger,
        'files': left,
        'written': _remoteWrites.length,
      });
    }

    try {
      if (!config.isReady) throw StateError('Nextcloud settings are empty');
      progress('load-local-state');
      final loadedState = await _loadSyncState(vault);
      // A state file predating `schema`/`remoteKey` is trusted, and an audit
      // was right to call that "absent read as current". The answer is not to
      // reject it — that discards a tested migration — nor to treat it as
      // recovered, which hands the user a comparison per file on their first
      // sync after upgrading. It is to end the ambiguity immediately: force
      // the rewrite, so the cursors are bound to this server from the next
      // pass onward and the window is provably one pass wide.
      cursorsDirty = loadedState.legacy;
      // A re-connect to the same server and folder (a sign-in again after a
      // lost password) keeps its cursors: they prove exactly which files are
      // unchanged on both sides, so a safe merge compares only the rest
      // instead of hashing and downloading the whole vault again. A cursor
      // only skips a path whose local hash and remote etag both still match.
      final keepCursors =
          initialMode == null ||
          (initialMode == InitialSyncMode.safeMerge &&
              !loadedState.recovered &&
              !loadedState.remoteMismatch &&
              !loadedState.legacy);
      syncState = keepCursors ? loadedState.cursors : <String, SyncCursor>{};
      checkCancellation();
      final stateRecovered = initialMode == null && loadedState.recovered;
      final canSkipLocalScan =
          (trigger == 'poll' || trigger == 'autosave') &&
          initialMode == null &&
          !hadLocalWrites &&
          vault.syncScanIsFresh &&
          !stateRecovered &&
          !loadedState.remoteMismatch &&
          !loadedState.legacy;
      if (loadedState.remoteMismatch) {
        traceEvents.add({
          'timestamp': DateTime.now().toUtc().toIso8601String(),
          'runId': runId,
          'event': 'state-reset-remote',
          'trigger': trigger,
        });
      }
      if (stateRecovered) {
        traceEvents.add({
          'timestamp': DateTime.now().toUtc().toIso8601String(),
          'runId': runId,
          'event': 'state-recovered',
          'trigger': trigger,
        });
      }
      if (initialMode == null &&
          !stateRecovered &&
          !loadedState.remoteMismatch &&
          !loadedState.legacy &&
          syncState.isNotEmpty) {
        final conflicted = {
          for (final conflict in await loadSyncConflicts(vault))
            nfcPath(conflict.path),
        };
        progress('push-local');
        if (coveredWrites.isNotEmpty) {
          // Reject NFC collisions before any upload can overwrite another note.
          scannedListing = await _localFiles(vault.storage);
        }
        var answered = false;
        for (final path in coveredWrites.toList()) {
          checkCancellation();
          if (_isSyncInternal(path) || conflicted.contains(nfcPath(path))) {
            continue;
          }
          final previous = syncState[nfcPath(path)];
          if (previous != null && previous.remoteEtag == null) continue;
          // The receipt certifies the bytes as of the read, not the PUT's end:
          // an autosave landing during a slow upload must not look synced.
          final readAt = DateTime.now().millisecondsSinceEpoch;
          final stat = await vault.storage.stat(path);
          if (stat == null) continue; // Deletions need the normal sync guards.
          final large = (stat.size ?? 0) > 10 * 1024 * 1024;
          final bytes = large ? null : await vault.storage.readBytes(path);
          final hash = bytes == null
              ? await vault.storage.hash(path)
              : sha256.convert(bytes).toString();
          if (hash != previous?.localSha256) {
            // Until the server has answered once, a small file that hangs means
            // no server. A large one can take that long by itself.
            if (!answered && (stat.size ?? 0) <= 256 * 1024) {
              progress('push-first');
            }
            try {
              final etag = await _retryTransient(
                () => _uploadStorage(
                  path,
                  vault.storage,
                  bytes: bytes,
                  localHash: hash,
                  remote: previous == null
                      ? null
                      : _RemoteFile(
                          modified: DateTime.fromMillisecondsSinceEpoch(
                            previous.remoteMillis ?? 0,
                            isUtc: true,
                          ),
                          etag: '"${_normEtag(previous.remoteEtag)}"',
                        ),
                ),
              );
              if (!answered) progress('push-local');
              answered = true;
              syncState[nfcPath(path)] = SyncCursor(
                remoteConfirmed: false,
                recordedAt: readAt,
                localMillis: stat.modified?.millisecondsSinceEpoch,
                localSize: bytes?.length ?? stat.size,
                localSha256: hash,
                uploadedSha256: hash,
                remoteMillis: DateTime.now().millisecondsSinceEpoch,
                // A later probe may describe a peer edit, not these bytes.
                remoteEtag: _normEtag(etag),
              );
              cursorsDirty = true;
              up++;
              moved(path, SyncChangeKind.changed, incoming: false);
              if (!isDeviceScopedVaultPath(path)) upContent++;
            } on _RemoteChanged {
              progress('push-local');
              answered = true;
              pushRaced = true;
              continue; // Re-list and let the existing conflict path decide.
            }
          }
          // A save of this same path may have landed during the PUT.
          if (await vault.storage.hash(path) == hash) {
            vault.clearPendingSyncWrites([path], remote: config.pendingKey);
          }
          coveredWrites.remove(path);
        }
        checkCancellation();
        if (pushOnly && !pushRaced) {
          if (_remoteWrites.isNotEmpty) {
            await verifyWrites(
              syncState,
              loadedState.folders,
              loadedState.folders[''],
            );
          }
          if (cursorsDirty) {
            await _saveSyncState(
              vault,
              syncState,
              rootEtag: loadedState.folders[''],
              folders: loadedState.folders,
            );
          }
          traceEvents.add({
            'timestamp': DateTime.now().toUtc().toIso8601String(),
            'runId': runId,
            'event': 'completed',
            'trigger': trigger,
            'stageMillis': stageProfile(),
            'listedFolders': _listedFolders,
            'listedEntries': _listedEntries,
            'propfindMillis': Map.of(_propfindMillis),
            'uploaded': up,
            'downloaded': 0,
            'remoteCount': syncState.length,
          });
          await _pruneSyncSnapshots(vault.storage);
          if (!loadedState.recovered) {
            await vault.pruneLocalRevisions(
              syncState.keys,
              knownPaths: loadedState.cursors.keys,
            );
          }
          return SyncResult(
            trigger: trigger,
            uploaded: up,
            uploadedContent: upContent,
            downloaded: 0,
            skipped: 0,
            conflicts: 0,
            remoteCount: syncState.length,
            skippedPaths:
                _lastWindowsSkipped[vault.storage.syncIdentity] ?? const [],
          );
        }
      }
      // An unchanged remote root needs no pull. Clean polls reuse a recent
      // full scan; startup/resume/manual and expired polls verify the tree.
      // A changed root falls through to the folder listing below.
      // `!vault.hasPendingSyncWrites` is load-bearing, not belt-and-braces.
      // The shortcut's local check is mtime+size, and SAF reports mtime at
      // second granularity, so a same-size edit landing in the same second as
      // the cursor's recorded mtime looks identical to it. Worse, the failure
      // is permanent rather than transient: the shortcut writes nothing, so the
      // cursor is never updated and every later pass makes the same mistake
      // until something unrelated moves the file's mtime. The scanner has
      // carried a set for this hazard from the start; sync had none.
      if (!remoteChanged &&
          initialMode == null &&
          !stateRecovered &&
          !loadedState.remoteMismatch &&
          !loadedState.legacy &&
          !vault.hasPendingSyncWrites &&
          !pushRaced &&
          syncState.values.every((cursor) => cursor.remoteConfirmed) &&
          loadedState.folders[''] != null &&
          loadedState.rootEtag != null &&
          !config.isWebDav &&
          // First Windows run of this process lists once to find skipped names.
          (!isWindows ||
              _lastWindowsSkipped.containsKey(vault.storage.syncIdentity))) {
        progress('probe-root');
        final unresolvedForShortcut = await loadSyncConflicts(vault);
        if (unresolvedForShortcut.isEmpty ||
            (trigger == 'poll' &&
                !unresolvedForShortcut.any(
                  (c) =>
                      c.path.startsWith('_system/jobs/') ||
                      isRegenerableCachePath(c.path) ||
                      c.path.startsWith('_system/revisions/note-'),
                ))) {
          final probedEtag = await _retryTransient(_rootEtag);
          checkCancellation();
          if (canSkipPoll(
            dirty: false,
            lastEtag: loadedState.rootEtag,
            currentEtag: probedEtag,
          )) {
            progress('scan-local-shortcut');
            // Startup: the remote is unchanged and a local-only change can
            // wait for the first poll. Walking 19.5k files here (~4 s on a
            // P30) ran alongside the worker's own walk and slowed both.
            // lastFullSyncScan stays unset, so that poll does the full check.
            final useCachedLocal =
                (canSkipLocalScan || trigger == 'startup') &&
                !vault.hasPendingSyncWrites;
            if (!useCachedLocal) {
              scannedListing ??= await _localFiles(vault.storage);
              vault.lastFullSyncScan = DateTime.now();
            }
            checkCancellation();
            if (useCachedLocal ||
                _matchesLocalCursorSnapshot(
                  scannedListing!.syncable,
                  syncState,
                  pendingPaths: {
                    for (final c in unresolvedForShortcut) nfcPath(c.path),
                  },
                )) {
              remoteCount = syncState.length;
              traceEvents.add({
                'timestamp': DateTime.now().toUtc().toIso8601String(),
                'runId': runId,
                'event': 'no-change-shortcut',
                'stageMillis': stageProfile(),
                'listedFolders': _listedFolders,
                'listedEntries': scannedListing == null
                    ? _listedEntries
                    : '${scannedListing.syncable.length}/${scannedListing.raw.length} local '
                          '(${_topCounts(scannedListing.raw)})',
                'propfindMillis': Map.of(_propfindMillis),
                'trigger': trigger,
                'uploaded': 0,
                'downloaded': 0,
                'skipped': 0,
                'conflicts': 0,
                'repaired': 0,
                'renamed': 0,
                'deletedLocal': 0,
                'deletedRemote': 0,
                'remoteCount': remoteCount,
              });
              await _pruneSyncSnapshots(vault.storage);
              return SyncResult(
                trigger: trigger,
                uploaded: 0,
                downloaded: 0,
                skipped: 0,
                conflicts: 0,
                remoteCount: remoteCount,
                // Root unchanged: the last full listing's Windows skips still hold.
                skippedPaths:
                    _lastWindowsSkipped[vault.storage.syncIdentity] ?? const [],
              );
            }
          }
        }
      }
      progress('prepare-remote-folder');
      // MKCOLs the configured folder; it answers 405 every run after the
      // first, so it is deliberately below the shortcut rather than above it.
      // The pre-loop stages need the same transient-error protection as the
      // per-file loop: a socket abort here otherwise kills every run at start.
      await _retryTransient(_ensureConfiguredFolder);
      progress('list-remote');
      final pendingConflicts = {
        for (final c in await loadSyncConflicts(vault)) nfcPath(c.path): c,
      };
      // Windows lists fully: the incremental listing rebuilds unchanged folders
      // from cursors, and a skipped name has none, so it would drop off the report.
      final remoteResult = initialMode != null || pushRaced || isWindows
          ? (await _retryTransient(_remoteFiles))!
          : await _retryTransient(
              () => _changedRemoteFiles(
                syncState!,
                loadedState.folders,
                pendingConflicts,
              ),
            );
      final remote = remoteResult.files;
      if (isWindows) {
        for (final path in remote.keys.toList()) {
          if (windowsInvalidPath(path)) {
            _windowsSkippedPaths.add(path);
            remote.remove(path);
          }
        }
        for (final path in _windowsSkippedPaths) {
          if (syncState.remove(path) != null) cursorsDirty = true;
        }
      }
      freshRootEtag = remoteResult.rootEtag;
      freshFolders = remoteResult.folders;
      remoteCount = remote.length;
      checkCancellation();
      final remoteUserCount = remote.keys
          .where((path) => !path.startsWith('_system/'))
          .length;
      // Mirror of the "refusing to propagate deletions" guard below, for the
      // other direction: a remote listing that no longer looks like a Anthorum
      // vault, or that lost most of what our cursors remember, is a server
      // incident (wiped folder, wrong mount) — restore it, never mirror the
      // wipe locally. Individual remote deletions pass this easily.
      final allowLocalDeletes =
          remote.containsKey('_system/tylog.typ') &&
          remote.length >= (syncState.length * 0.5).ceil();
      if (initialMode == InitialSyncMode.uploadLocal &&
          (remoteUserCount > 0 ||
              remote.isNotEmpty && !remote.containsKey('_system/tylog.typ'))) {
        throw StateError(
          'The cloud folder changed and is no longer an empty Anthorum vault.',
        );
      }
      if (initialMode == InitialSyncMode.downloadRemote &&
          (!remote.containsKey('_system/tylog.typ') || remoteUserCount == 0)) {
        throw StateError(
          'The cloud folder changed and is not a populated Anthorum vault.',
        );
      }
      if (initialMode == InitialSyncMode.safeMerge &&
          remote.isNotEmpty &&
          !remote.containsKey('_system/tylog.typ')) {
        throw StateError('The cloud folder is not an Anthorum vault.');
      }
      if (initialMode == InitialSyncMode.downloadRemote) {
        final local = await inspectLocalSync(vault);
        if (local.hasUserContent) {
          throw StateError('The local vault changed and is no longer empty.');
        }
        pristineStarterPaths = local.pristineStarterPaths;
      }
      // The shortcut above already walked the tree; on a pass where it found a
      // local change, re-walking cost a second full SAF listing (9.3s of an
      // 18.1s pass on the P30's 11,610 files). Nothing local is written
      // between the two points, so the snapshot is the same one either way.
      progress('scan-local');
      skippedLocalScan =
          canSkipLocalScan &&
          !vault.hasPendingSyncWrites &&
          !pushRaced &&
          scannedListing == null;
      final Map<String, VaultStorageEntry> localEntries;
      if (skippedLocalScan) {
        localEntries = {
          for (final entry in syncState.entries)
            entry.key: VaultStorageEntry(
              path: entry.key,
              isDirectory: false,
              size: entry.value.localSize,
              modified: entry.value.localMillis == null
                  ? null
                  : DateTime.fromMillisecondsSinceEpoch(
                      entry.value.localMillis!,
                    ),
            ),
        };
        final conflictedPaths = {
          for (final c in await loadSyncConflicts(vault)) c.path,
        };
        for (final path in {...syncState.keys, ...remote.keys}) {
          final previous = syncState[path];
          final file = remote[path];
          if (previous != null &&
              file != null &&
              previous.remoteEtag != null &&
              _normEtag(file.etag) == _normEtag(previous.remoteEtag) &&
              !conflictedPaths.contains(path)) {
            continue;
          }
          final stat = await vault.storage.stat(path);
          if (stat != null) {
            localEntries[path] = stat;
          } else if (isRegenerableCachePath(path)) {
            localEntries.remove(path);
          } else if (previous != null) {
            // A partial view cannot prove a local deletion. Defer until full scan.
            deferredLocalPaths.add(path);
          }
        }
      } else {
        final localListing = scannedListing ?? await _localFiles(vault.storage);
        vault.lastFullSyncScan = DateTime.now();
        localEntries = localListing.syncable;
        repaired = await _cleanResolvedConflictCopies(vault, localListing.raw);
      }
      checkCancellation();
      if (syncState.isNotEmpty && remote.isNotEmpty && localEntries.isEmpty) {
        throw StateError(
          'Local vault listed no syncable files; refusing to propagate deletions.',
        );
      }
      progress('detect-renames');
      final conflicted = {
        for (final conflict in await loadSyncConflicts(vault))
          nfcPath(conflict.path),
      };
      final renameDetection = deferredLocalPaths.isNotEmpty
          ? const _RenameDetection(
              decisions: [],
              protectedLocalDeletions: <String>{},
            )
          : await _detectRenames(
              vault,
              localEntries,
              remote,
              syncState,
              progress,
              rootEtag: freshRootEtag,
              conflicted: conflicted,
              onRenamed: (path, {required incoming}) =>
                  moved(path, SyncChangeKind.renamed, incoming: incoming),
            );
      renamed = renameDetection.decisions.length;
      decisions.addAll(renameDetection.decisions);
      // ponytail: proportional guard against a flaky DocumentsProvider dropping
      // listing entries; threshold max(10, 25%), add a confirmation flow if it
      // ever fires on legitimate bulk deletes.
      final plannedDeletions = syncState.keys
          .where(
            (path) =>
                !localEntries.containsKey(path) && remote.containsKey(path),
          )
          .length;
      final deletionLimit = math.max(10, syncState.length ~/ 4);
      if (plannedDeletions > deletionLimit) {
        throw StateError(
          'Refusing to propagate $plannedDeletions deletions '
          '(limit $deletionLimit); local listing may be incomplete.',
        );
      }
      // Save the bootstrap/reset marker before the first transfer. A retry can
      // then resume even if Android kills the process before the first batch.
      // Only a genuine reset/bootstrap needs this write — a plain steady-state
      // run hasn't changed anything relative to what's already on disk.
      if (stateRecovered || loadedState.remoteMismatch || initialMode != null) {
        await _saveSyncState(vault, syncState, rootEtag: freshRootEtag);
      }
      if (_shouldUseArchive(
        initialMode: initialMode,
        stateRecovered: stateRecovered,
        local: localEntries,
        remote: remote,
        state: syncState,
      )) {
        try {
          archiveSnapshot = await _downloadArchive(remote, progress);
        } on IOException {
          archiveSnapshot = null; // fall back to per-file transfers
        } on TimeoutException {
          archiveSnapshot = null;
        }
      }
      if (archiveSnapshot != null) progress('extract-archive');
      for (final path in pristineStarterPaths) {
        final actualPath = localEntries[path]?.path ?? path;
        await inWriteTurn(vault.storage, actualPath, () async {
          if (!await vault.storage.exists(actualPath)) return;
          // Something was written on it since: it goes up like any note.
          if (!isPristineStarterNote(
            actualPath,
            await vault.storage.readText(actualPath),
          )) {
            throw const SyncDeferred();
          }
          await _snapshotBeforeReplacement(vault.storage, actualPath);
          await vault.storage.delete(actualPath);
        });
        _recordLocalContentChange(actualPath);
        localEntries.remove(path);
      }
      final unresolved = {
        for (final conflict in await loadSyncConflicts(vault))
          nfcPath(conflict.path): conflict,
      };
      final allPaths = <String>{
        ...localEntries.keys,
        ...remote.keys,
        ...syncState.keys,
        ...unresolved.keys,
      }.difference(_windowsSkippedPaths).toList();
      allPaths.sort((a, b) {
        if (a == vaultFormatPath) return -1;
        if (b == vaultFormatPath) return 1;
        // Apply proven absences before transfers; _syncPath keeps the wipe and
        // local-change guards. No second confirmation pull is needed.
        final aMissing = syncState!.containsKey(a) && !remote.containsKey(a);
        final bMissing = syncState.containsKey(b) && !remote.containsKey(b);
        return aMissing == bMissing ? a.compareTo(b) : (aMissing ? -1 : 1);
      });
      checkCancellation();
      final cursors = syncState;
      var completed = 0;
      var nextPath = 0;
      Object? firstError;
      StackTrace? firstStack;
      // A file that fails is skipped and retried next run; the rest of the
      // run goes on (2026-12-18: one bad file stopped a first P2P sync of
      // 33,612 files after 13,059, before notes/). A run stops only on an
      // error every file would hit: sign-in, full server, or many failures.
      final failedPaths = <String>[];
      Object? fileError;
      StackTrace? fileStack;
      Future<void> checkpointTail = Future.value();
      var lastCheckpoint = DateTime.now();
      var cancelled = false;
      Future<void> worker(int end) async {
        while (firstError == null) {
          // Finish in-flight files before saving the partial checkpoint.
          if (cancelled || isCancelled?.call() == true) {
            cancelled = true;
            return;
          }
          if (nextPath >= end) return;
          final path = allPaths[nextPath++];
          if (deferredLocalPaths.contains(path)) continue;
          progress('sync-file $completed/${allPaths.length}', path);
          try {
            // Android drops sockets mid-request (power save, network switch);
            // one blip must not abort a multi-minute run.
            final result = await _retryTransient(
              () => _syncPath(
                vault: vault,
                path: localEntries[path]?.path ?? path,
                localStat: localEntries[path],
                remoteFile: remote[path],
                previous: cursors[path],
                stateRecovered: stateRecovered,
                initialMode: initialMode,
                unresolvedConflict: unresolved[path],
                possibleRename: renameDetection.protectedLocalDeletions
                    .contains(path),
                allowLocalDeletes: allowLocalDeletes,
                archive: archiveSnapshot,
              ),
            );
            if (result.updateCursor) {
              if (result.cursor == null) {
                if (cursors.remove(path) != null) cursorsDirty = true;
              } else {
                final previousCursor = cursors[path];
                cursors[path] = result.cursor!;
                if (_cursorNeedsPersist(previousCursor, result.cursor!)) {
                  cursorsDirty = true;
                }
              }
            }
            up += result.uploaded;
            down += result.downloaded;
            if (!isDeviceScopedVaultPath(path)) {
              upContent += result.uploaded;
              downContent += result.downloaded;
            } else if (result.downloaded > 0 &&
                path.startsWith('_system/reading/')) {
              downReading = true;
            }
            skip += result.skipped;
            conflict += result.conflicts;
            repaired += result.repaired;
            deletedRemote += result.deletedRemote;
            deletedLocal += result.deletedLocal;
            final file = result.decision.path;
            if (result.conflicts > 0) {
              moved(file, SyncChangeKind.conflict, incoming: true);
            }
            if (result.deletedLocal > 0) {
              moved(file, SyncChangeKind.deleted, incoming: true);
            }
            if (result.deletedRemote > 0) {
              moved(file, SyncChangeKind.deleted, incoming: false);
            }
            // Merged lines were written here even if the upload then raced.
            if (result.downloaded > 0 && !result.sameContent ||
                result.decision.reason.startsWith('auto-merged-lines')) {
              moved(file, SyncChangeKind.changed, incoming: true);
            }
            if (result.uploaded > 0) {
              moved(file, SyncChangeKind.changed, incoming: false);
            }
            // "skip / no-change" is the one decision that carries no
            // information: nothing was transferred and nothing was compared
            // beyond fingerprints, and the same trace event already reports the
            // count as `skipped`. Recording it per path is what makes a
            // steady-state run write ~400 KB of JSON inside a single trace line
            // — enough to push sync_trace.jsonl past its own 512 KB trim
            // threshold on every run — and what makes the sync dashboard build
            // one ListTile per note, eagerly, in a Column. Every other reason,
            // including the other `skip` ones like unresolved-conflict, is kept.
            if (result.decision.action != SyncAction.skip ||
                result.decision.reason != 'no-change') {
              decisions.add(result.decision);
            }
            completed++;
            progress('sync-file $completed/${allPaths.length}', path);
            // Time-based, not every-N-files. A checkpoint re-encodes *every*
            // cursor, not just the ones that changed, so triggering it per N
            // files makes a run scale with vault size squared: measured on a
            // 2061-path vault, one checkpoint is 38 ms of blocked isolate on a
            // P30 and the old `% 10` gate fired 206 times — 2.75 s of encoding,
            // and ~110 MB written through SafBridge's single write thread, whose
            // fair lock blocks every concurrent read while it runs.
            //
            // The trade is what a mid-sync process kill costs, and it is small:
            // the cursors it would lose only save the *next* run from
            // re-comparing those paths, not from re-transferring them, and the
            // post-loop save at the end of this method still persists everything
            // on a clean finish.
            if (cursorsDirty &&
                DateTime.now().difference(lastCheckpoint) >=
                    checkpointInterval) {
              final snapshot = Map<String, SyncCursor>.of(cursors);
              final write = checkpointTail.then(
                (_) => _saveSyncState(vault, snapshot, rootEtag: freshRootEtag),
              );
              checkpointTail = write.catchError((_) {});
              await write;
              cursorsDirty = false;
              lastCheckpoint = DateTime.now();
            }
          } catch (error, stack) {
            if (_stopsWholeRun(error) ||
                failedPaths.length + 1 >= maxFailedPathsPerRun) {
              firstError ??= error;
              firstStack ??= stack;
            } else {
              failedPaths.add(path);
              fileError ??= error;
              fileStack ??= stack;
            }
          }
        }
      }

      // The format alone and first: when another device converted the vault,
      // a version that does not know it must send and write nothing more.
      if (allPaths.firstOrNull == vaultFormatPath) {
        await worker(1);
        await vault.storage.checkVaultFormat(fresh: true);
      }
      // 8 in-flight requests: local I/O behind these is capped lower anyway
      // (SafBridge runs 4 read threads and 1 write thread), so this mainly
      // buys overlap on network latency. Archive bootstrap stays serial.
      await Future.wait(
        List.generate(
          math.min(archiveSnapshot == null ? 8 : 1, allPaths.length),
          (_) => worker(allPaths.length),
        ),
      );
      await checkpointTail;
      if (firstError == null && failedPaths.isNotEmpty) {
        // Keep what the run did, then report the first failure as before;
        // the failed files are retried next run.
        await _saveSyncState(vault, cursors, rootEtag: freshRootEtag);
        progress('sync-failed-files ${failedPaths.length}', failedPaths.first);
        firstError = fileError;
        firstStack = fileStack;
      }
      if (firstError != null) {
        Error.throwWithStackTrace(firstError!, firstStack!);
      }

      if (cancelled) throw SyncCancelled();
      checkCancellation();

      if (_remoteWrites.isNotEmpty) {
        await verifyWrites(syncState, freshFolders, freshRootEtag);
        freshRootEtag = freshFolders[''];
      }
      await _pruneSyncSnapshots(vault.storage);
      progress('save-local-state');
      if (deferredLocalPaths.isNotEmpty) {
        // Re-list and fully scan next time; these cursors do not describe the
        // freshly listed folder, so its etag cannot safely be cached yet.
        freshFolders = null;
        vault.lastFullSyncScan = null;
      }
      // Folder skips are safe only after every listed file has a cursor.
      // Partial checkpoints deliberately omit folders so a retry re-lists.
      await _saveSyncState(
        vault,
        syncState,
        rootEtag: freshRootEtag,
        folders: freshFolders,
      );
      // Housekeeping: hashes every path and lists every history folder
      // (~10 s on a 19.5k-file vault), so not on every 60 s poll.
      // The background worker builds a fresh Vault per run, so the time is
      // also kept in a device-local marker (.tylog never syncs).
      const pruneMarker = '.anthorum/revision_prune.stamp';
      var pruned = vault.lastRevisionPrune;
      if (pruned == null) {
        try {
          pruned = (await vault.storage.stat(pruneMarker))?.modified;
        } catch (_) {}
      }
      if (pruned == null ||
          DateTime.now().difference(pruned) > const Duration(hours: 6)) {
        progress('prune-revisions');
        await vault.pruneLocalRevisions(syncState.keys, knownPaths: allPaths);
        vault.lastRevisionPrune = DateTime.now();
        try {
          await vault.storage.writeText(pruneMarker, '');
        } catch (_) {}
      } else {
        vault.lastRevisionPrune = pruned;
      }
      // Only what this pass actually looked at. A save landing mid-pass stays
      // queued for the next one — the same contract the scan cache uses for
      // its own stale set, and the reason both take a snapshot up front rather
      // than clearing wholesale at the end.
      vault.clearPendingSyncWrites(coveredWrites, remote: config.pendingKey);
      traceEvents.add({
        'timestamp': DateTime.now().toUtc().toIso8601String(),
        'runId': runId,
        'event': 'completed',
        'stageMillis': stageProfile(),
        'listedFolders': _listedFolders,
        'listedEntries': _listedEntries,
        'propfindMillis': Map.of(_propfindMillis),
        'trigger': trigger,
        'uploaded': up,
        'downloaded': down,
        'skipped': skip,
        'conflicts': conflict,
        'repaired': repaired,
        'renamed': renamed,
        'deletedLocal': deletedLocal,
        'deletedRemote': deletedRemote,
        'remoteCount': remoteCount,
        'decisions': decisions.map((decision) => decision.toJson()).toList(),
      });
      return SyncResult(
        trigger: trigger,
        uploaded: up,
        uploadedContent: upContent,
        downloaded: down,
        downloadedContent: downContent,
        localContentChanged: _localContentChanged,
        downloadedReadingState: downReading,
        skipped: skip,
        conflicts: conflict,
        remoteCount: remoteCount,
        repaired: repaired,
        renamed: renamed,
        deletedLocal: deletedLocal,
        deletedRemote: deletedRemote,
        skippedPaths: _lastWindowsSkipped[vault.storage.syncIdentity] =
            _windowsSkippedPaths.toList()..sort(),
      );
    } catch (error) {
      vault.lastFullSyncScan = null;
      final checkpoint = syncState;
      if (checkpoint != null) {
        try {
          await _saveSyncState(vault, checkpoint, rootEtag: freshRootEtag);
        } catch (checkpointError) {
          traceEvents.add({
            'timestamp': DateTime.now().toUtc().toIso8601String(),
            'runId': runId,
            'event': 'checkpoint-failed',
            'errorType': checkpointError.runtimeType.toString(),
            'errorMessage': _safeErrorMessage(checkpointError),
          });
        }
      }
      traceEvents.add({
        'timestamp': DateTime.now().toUtc().toIso8601String(),
        'runId': runId,
        'event': error is SyncCancelled ? 'cancelled' : 'failed',
        'stageMillis': stageProfile(),
        'listedFolders': _listedFolders,
        'listedEntries': _listedEntries,
        'propfindMillis': Map.of(_propfindMillis),
        'trigger': trigger,
        'stage': stage,
        'path': ?currentPath,
        'errorType': error.runtimeType.toString(),
        'errorMessage': _safeErrorMessage(error),
        'uploaded': up,
        'downloaded': down,
        'skipped': skip,
        'conflicts': conflict,
        'repaired': repaired,
        'renamed': renamed,
        'deletedLocal': deletedLocal,
        'deletedRemote': deletedRemote,
        'remoteCount': remoteCount,
        'decisions': decisions.map((decision) => decision.toJson()).toList(),
      });
      rethrow;
    } finally {
      if (archiveSnapshot != null) await archiveSnapshot.close();
      await _trace(vault, traceEvents);
      await appendSyncHistory(vault, changes);
      await _finish();
    }
  }

  Future<void> resolveConflict(
    Vault vault,
    // Reassigned when the record is refreshed against a moved remote.
    // ignore: parameter_assignments
    SyncConflict conflict,
    SyncConflictResolution resolution, {
    String? mergedText,
    // The other side's bytes as the person saw them. A sync that runs while
    // they decide rewrites the snapshot, so the file alone can't tell.
    List<int>? shown,
  }) async {
    _personWaits = true;
    _client.connectionTimeout = const Duration(seconds: 5);
    try {
      // Self-heal (loadSyncConflicts) may have already deleted this record's
      // snapshot(s) on disk between when the UI loaded it and now — e.g. the
      // dashboard held a stale in-memory copy. There's nothing left to apply
      // in that case; treat it as already resolved instead of crashing on
      // the missing file.
      if (resolution == SyncConflictResolution.keepRemote &&
          conflict.remoteExists &&
          (conflict.remoteSnapshot == null ||
              !await vault.storage.exists(conflict.remoteSnapshot!))) {
        for (final snapshot in [
          conflict.localSnapshot,
          conflict.remoteSnapshot,
          conflict.recordPath,
        ]) {
          if (snapshot != null) await vault.storage.delete(snapshot);
        }
        return;
      }
      // A single-resource Depth:0 probe instead of a whole-tree PROPFIND —
      // resolving one conflict shouldn't cost a full remote crawl.
      //
      // The record's etag is frozen at write time, so on a vault with a live
      // producer it goes stale constantly — and this used to *throw* whenever
      // it had, which made the common case an error the user could do nothing
      // about. The guard is right to exist; refusing to re-decide was the bug.
      // Refresh the record against the live remote, then compare the bytes the
      // user was actually shown: identical means the file was merely
      // re-uploaded and their choice still applies. Genuinely different means
      // they were deciding about something else, and that has to be said.
      var active = conflict;
      final shownRemote = await _conflictRemoteBytes(vault, active);
      if (shown != null && !listEquals(shown, shownRemote)) {
        throw StateError(NextcloudSync.remoteMovedDuringResolve);
      }
      var currentRemote = await _probeRemoteFile(active.path);
      var refreshed = false;
      // A paired device's question, settled here because that device is off.
      // This remote usually holds one of the two sides already: then there is
      // nothing new to show, and a refresh would put that side in place of the
      // device's text and drop the choice.
      final settlesElsewhere =
          _conflictFromElsewhere(active) &&
          (currentRemote == null ||
              !await _isThirdText(vault, active, currentRemote, shownRemote));
      while (!settlesElsewhere && _conflictRemoteMoved(active, currentRemote)) {
        // One refresh, not a loop: a file being rewritten faster than we can
        // read it must surface rather than spin.
        if (refreshed || currentRemote == null) {
          throw StateError(NextcloudSync.remoteMovedDuringResolve);
        }
        refreshed = true;
        // The refresh replaces the paired device's text with this remote's.
        if (_conflictFromElsewhere(active) &&
            shownRemote != null &&
            !active.path.startsWith('_system/')) {
          await keepSyncVersion(vault.storage, active.path, shownRemote);
        }
        await _refreshConflictRemote(vault, active, currentRemote, null);
        final reloaded = await _readConflictRecord(vault, active);
        // The record can only be gone if something outside this resolve
        // removed it, which means there is nothing left to apply.
        if (reloaded == null) return;
        active = reloaded;
        if (!listEquals(
          shownRemote,
          await _conflictRemoteBytes(vault, active),
        )) {
          throw StateError(NextcloudSync.remoteMovedDuringResolve);
        }
        currentRemote = await _probeRemoteFile(active.path);
      }
      conflict = active;

      final state = await _loadSyncState(vault);
      final previous = state.cursors[nfcPath(conflict.path)];
      String? remoteEtag;
      String? resolvedHash;
      VaultStorageEntry? resolvedStat;
      // This remote still has to get the paired device's side that was taken.
      final sendsTaken = settlesElsewhere && currentRemote != null;
      if (resolution == SyncConflictResolution.keepRemote) {
        // Always a copy: a pass that ran while the conflict waited recorded this
        // text as synced, though the other side never took it.
        if (conflict.remoteExists) {
          final bytes = await vault.storage.readBytes(conflict.remoteSnapshot!);
          resolvedHash = sha256.convert(bytes).toString();
          final path = conflict.path;
          await inWriteTurn(vault.storage, path, () async {
            await _snapshotBeforeReplacement(vault.storage, path);
            await vault.storage.writeBytes(path, bytes);
          });
          if (sendsTaken) {
            resolvedStat = await vault.storage.stat(conflict.path);
            remoteEtag = await _uploadStorage(
              conflict.path,
              vault.storage,
              localHash: resolvedHash,
              remote: currentRemote,
              bytes: bytes,
            );
          } else {
            remoteEtag = currentRemote?.etag;
          }
        } else {
          if (sendsTaken) {
            await _deleteRemote(conflict.path, currentRemote.etag);
          }
          final path = conflict.path;
          await inWriteTurn(vault.storage, path, () async {
            await _snapshotBeforeReplacement(vault.storage, path);
            await vault.storage.delete(path);
          });
        }
      } else {
        if (resolution == SyncConflictResolution.merge) {
          if (mergedText == null || mergedText.trim().isEmpty) {
            throw ArgumentError('Merged text cannot be empty');
          }
          final path = conflict.path;
          await inWriteTurn(vault.storage, path, () async {
            await _snapshotBeforeReplacement(vault.storage, path);
            await vault.storage.writeText(path, mergedText);
          });
        }
        if (await vault.storage.exists(conflict.path)) {
          resolvedStat = await vault.storage.stat(conflict.path);
          resolvedHash = await vault.storage.hash(conflict.path);
          remoteEtag = await _uploadStorage(
            conflict.path,
            vault.storage,
            localHash: resolvedHash,
            remote: currentRemote,
          );
        } else if (currentRemote != null) {
          await _deleteRemote(conflict.path, currentRemote.etag);
        }
      }

      final localExists = await vault.storage.exists(conflict.path);
      final remoteExists = resolution == SyncConflictResolution.keepRemote
          ? conflict.remoteExists
          : localExists;
      // The paired device's text was taken and this remote has no such file. A
      // cursor would call the file synced, and the next pass would read "not on
      // the server" as "deleted there". Without one it uploads the file.
      final neverHere =
          resolution == SyncConflictResolution.keepRemote &&
          currentRemote == null;
      if (localExists && remoteExists && !neverHere) {
        final local = resolvedStat ?? await vault.storage.stat(conflict.path);
        state.cursors[nfcPath(conflict.path)] = SyncCursor(
          remoteConfirmed:
              resolution == SyncConflictResolution.keepRemote && !sendsTaken,
          localSize: local?.size,
          localMillis: local?.modified?.millisecondsSinceEpoch,
          remoteMillis: currentRemote?.modified.millisecondsSinceEpoch,
          // Certify the transferred version, even if autosave has since landed.
          localSha256: resolvedHash,
          uploadedSha256:
              resolution == SyncConflictResolution.keepRemote && !sendsTaken
              ? previous?.uploadedSha256
              : resolvedHash,
          remoteEtag: NextcloudSync._normEtag(
            remoteEtag ?? currentRemote?.etag,
          ),
        );
      } else {
        state.cursors.remove(nfcPath(conflict.path));
      }
      await _saveSyncState(vault, state.cursors, rootEtag: state.rootEtag);
      for (final snapshot in [
        conflict.localSnapshot,
        conflict.remoteSnapshot,
        conflict.recordPath,
      ]) {
        if (snapshot != null) await vault.storage.delete(snapshot);
      }
    } finally {
      await _finish();
    }
  }
}
