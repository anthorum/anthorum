import 'removed_by_hand.dart';
import 'dart:async';

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart'
    show
        GroupSide,
        commentersOf,
        groupRolesPath,
        groupSideOf,
        groupSpacePath,
        isCommentPath,
        loadProgramTexts,
        mergeGroupRecords,
        programWritesDir,
        readGroupSpace;
import 'package:anthorum_core/image_identity.dart';
import 'package:anthorum_core/safe_file_name.dart';
import 'package:anthorum_core/scanner.dart' show recoverStrandedWrites;
import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart'
    show compute, listEquals, mapEquals, visibleForTesting;
import 'package:anthorum_ui/secure_storage.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
// ignore: depend_on_referenced_packages
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:anthorum_ui/http_limits.dart';
import 'nextcloud_sync/chunked_upload.dart';
import 'nextcloud_sync/conflict_merge.dart';
import 'nextcloud_sync/day_join.dart';
import 'nextcloud_sync/dav_xml.dart';
import 'nextcloud_sync/line_merge.dart';
import 'nfc.dart';
import 'p2p/partial_files.dart';
import 'p2p/reader_guard.dart' show joinPeople, peopleListFits;
import 'p2p/sync_history.dart';
import 'p2p/sync_record.dart' show syncRecordPath;
import 'p2p/vault_dav_server.dart' show VaultDavServer;
import 'server_steps.dart';
import 'sync_paths.dart';
import 'sync_review.dart';
import 'sync_versions.dart' show keepSyncVersion, keptOnDelete;
import 'vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'vault_trace.dart';
import 'write_turns.dart';
import 'settled_pages.dart';
import 'stay_awake.dart';

export 'package:anthorum_core/maintenance.dart'
    show
        isForkedVaultLockPath,
        isOrphanedTempPath,
        isSafBackupPath,
        orphanTempGrace,
        sweepVaultLeftovers;
export 'sync_paths.dart';
export 'vault_trace.dart';

part 'nextcloud_sync/big_sync.dart';
part 'nextcloud_sync/capitals.dart';
part 'nextcloud_sync/conflicts.dart';
part 'nextcloud_sync/path_sync.dart';
part 'nextcloud_sync/readers_people.dart';
part 'nextcloud_sync/sync_run.dart';
part 'nextcloud_sync/sync_state.dart';
part 'nextcloud_sync/webdav_client.dart';
part 'nextcloud_sync/remote_listing.dart';
part 'nextcloud_sync/conflict_store.dart';
part 'nextcloud_sync/sync_result.dart';
part 'nextcloud_sync/untyped.dart';

class NextcloudConfig {
  const NextcloudConfig({
    required this.serverUrl,
    required this.username,
    required this.password,
    this.remoteFolder = earlierRemoteFolder,
    this.kind = 'nextcloud',
    this.peerId,
    this.inFile = false,
    this.largestFile,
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

  /// The password came from the settings file and is in no keychain yet.
  final bool inFile;

  /// `nextcloud`, `webdav`, or `peer`: a paired device's vault served as plain
  /// WebDAV through the local P2P tunnel (`serverUrl` is a loopback port that
  /// changes every run, so its sync state is keyed by [peerId] instead).
  final String kind;
  final String? peerId;

  /// On a slow line (Bluetooth) the largest file, in bytes, that goes over it.
  /// Larger ones stay as they are on both sides and wait for a faster line.
  /// Null: the line is fast.
  final int? largestFile;
  bool get slowLine => largestFile != null;

  NextcloudConfig overSlowLine(int largestFile) => NextcloudConfig(
    serverUrl: serverUrl,
    username: username,
    password: password,
    remoteFolder: remoteFolder,
    kind: kind,
    peerId: peerId,
    inFile: inFile,
    largestFile: largestFile,
  );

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

  /// The password lives in the keychain. Only one from an old file that no
  /// keychain has taken yet stays in the file, its only place ([inFile]).
  Map<String, Object?> toJson() => {
    'serverUrl': serverUrl,
    'username': username,
    'remoteFolder': remoteFolder,
    if (inFile && password.isNotEmpty) 'password': password,
    if (kind != 'nextcloud') 'kind': kind,
    if (peerId != null) 'peerId': peerId,
  };

  static NextcloudConfig fromJson(Map<String, Object?> json) => NextcloudConfig(
    serverUrl: json['serverUrl'] as String? ?? json['url'] as String? ?? '',
    username: json['username'] as String? ?? '',
    // Legacy inline password (pre-keystore files); migrated out on next load/save.
    password: json['password'] as String? ?? '',
    inFile: json['password'] is String,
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
    if (config.password.isNotEmpty) {
      try {
        await config.save(vaultId: vaultId);
      } on SecretNotKept catch (error, stack) {
        // It stays in the file, the only place that has it.
        unawaited(
          AppLog.instance?.record('move the sync password', error, stack),
        );
      }
    }
    return config;
  }

  Future<void> save({String? vaultId}) async {
    await saveSecret(vaultId: vaultId);
    final file = await settingsFile(vaultId: vaultId);
    await writeFileAtomic(
      file,
      utf8.encode(jsonEncode(withPassword(password).toJson())),
    );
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
    this.onRespelled,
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

  /// The same for this device's side.
  static const localMovedDuringResolve =
      'This file changed on this device while you were deciding. '
      'Reopen the conflict to see the new version.';

  final NextcloudConfig config;
  final void Function(String stage, String? path)? onProgress;
  final bool Function(String path)? canReplaceLocal;
  final void Function(String path)? onLocalContentChanged;

  /// A file here got the other side's capitals.
  final void Function(String from, String to)? onRespelled;
  final bool isWindows;
  final _windowsSkippedPaths = <String>{};
  final _settled = <SettledPage>[];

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

  /// Who of a shared vault's two devices only reads, for this run.
  GroupSide _groupSide = GroupSide.both;

  /// Which of the two also comments: their comment notes do count.
  ({String? mine, String? theirs}) _commenters = (mine: null, theirs: null);

  /// Whether what this device changed at [path] stays here.
  bool _mineOnlyReads(String path) =>
      (_groupSide == GroupSide.mineReads || _groupSide == GroupSide.neither) &&
      !_isCommentOf(_commenters.mine, path);

  /// Whether what the other device changed at [path] stays there.
  bool _theirsOnlyReads(String path) =>
      (_groupSide == GroupSide.theirsReads ||
          _groupSide == GroupSide.neither) &&
      !_isCommentOf(_commenters.theirs, path);

  static bool _isCommentOf(String? member, String path) =>
      member != null && isCommentPath(member, path);

  var _listedFolders = 0;
  var _listedEntries = 0;
  // Where PROPFIND time goes (connect, server wait, body, parse), summed per
  // run. It separates a slow server from a lossy phone link.
  final _propfindMillis = <String, int>{};
  // Concurrent uploads into a new folder wait for the same MKCOL.
  final _ensuredParents = <String, Future<void>>{};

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

  /// How long an answer may take: over a slow line a note waits its turn
  /// behind others.
  static const _answerWait = Duration(seconds: 60);
  static const _slowAnswerWait = Duration(minutes: 5);
  Duration get _wait => config.slowLine ? _slowAnswerWait : _answerWait;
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

  /// The vaults that are being deleted: no sync may write there any more.
  static final _stopped = <Object>{};

  /// Ends the running sync of the vault in [storage] at its next step and lets
  /// no other begin, until [allowAgain].
  static void stopFor(VaultStorage storage) =>
      _stopped.add(storage.syncIdentity);

  static void allowAgain(VaultStorage storage) =>
      _stopped.remove(storage.syncIdentity);

  static bool isStopped(VaultStorage storage) =>
      _stopped.contains(storage.syncIdentity);

  static bool isRunning(VaultStorage storage) =>
      _vaultRuns.containsKey(storage.syncIdentity);

  /// Before the deleted [paths] are written back: a sync that finds one gone on
  /// the other side must send it there, not take it for a deletion made there.
  /// Their cursors then count as not confirmed by any remote. A sync that runs
  /// now saves its own cursors at its end, so this follows it, unawaited.
  static Future<void> expectBack(Vault vault, Iterable<String> paths) async {
    final keys = {for (final path in paths) nfcPath(path)};
    if (keys.isEmpty) return;
    final key = vault.storage.syncIdentity;
    final running = _vaultRuns[key];
    final done = Completer<void>();
    _vaultRuns[key] = done.future;
    Future<void> change() async {
      try {
        await running;
        await _unconfirm(vault.storage, keys);
      } catch (error, stack) {
        unawaited(AppLog.instance?.record('expect files back', error, stack));
      } finally {
        done.complete();
        if (identical(_vaultRuns[key], done.future)) _vaultRuns.remove(key);
      }
    }

    final changed = change();
    if (running == null) await changed;
  }

  static Future<void> _unconfirm(VaultStorage storage, Set<String> keys) async {
    if (!await storage.exists('.anthorum')) return;
    for (final entry in await storage.listNow(path: '.anthorum')) {
      if (entry.isDirectory || !syncRecordPath.hasMatch(entry.path)) continue;
      final state = jsonDecode(await storage.readText(entry.path));
      if (state is! Map || state['cursors'] is! Map) continue;
      var changed = false;
      for (final MapEntry(key: path, value: cursor)
          in (state['cursors'] as Map).entries) {
        if (cursor is! Map || !keys.contains(nfcPath('$path'))) continue;
        cursor['remoteConfirmed'] = false;
        changed = true;
      }
      if (changed) await storage.writeText(entry.path, jsonEncode(state));
    }
  }

  Future<SyncResult> sync(
    Vault vault, {
    String trigger = 'manual',
    InitialSyncMode? initialMode,
    bool pushOnly = false,
    bool remoteChanged = false,
    bool Function()? isCancelled,
  }) => StayAwake.during(
    'Syncing',
    () => _syncInTurn(
      vault,
      trigger: trigger,
      initialMode: initialMode,
      pushOnly: pushOnly,
      remoteChanged: remoteChanged,
      isCancelled: isCancelled,
    ),
  );

  Future<SyncResult> _syncInTurn(
    Vault vault, {
    required String trigger,
    required InitialSyncMode? initialMode,
    required bool pushOnly,
    required bool remoteChanged,
    required bool Function()? isCancelled,
  }) async {
    final key = vault.storage.syncIdentity;
    final previous = _vaultRuns[key] ?? Future<void>.value();
    final done = Completer<void>();
    _vaultRuns[key] = done.future;
    await previous;
    _windowsSkippedPaths.clear();
    _settled.clear();
    final storage = vault.storage is CompositeVaultStorage
        ? (vault.storage as CompositeVaultStorage).main
        : vault.storage;
    var acquired = false;
    bool stopped() =>
        isStopped(vault.storage) || (isCancelled?.call() ?? false);
    try {
      if (stopped()) throw SyncCancelled();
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
        isCancelled: stopped,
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
  }) {
    _localContentChanged = false;
    return _SyncRun(
      this,
      vault,
      trigger: trigger,
      initialMode: initialMode,
      pushOnly: pushOnly,
      remoteChanged: remoteChanged,
      isCancelled: isCancelled,
    ).run();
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
    // This device's side as the person saw it; else as it is now.
    ShownCopy? here,
  }) async {
    _personWaits = true;
    _client.connectionTimeout = const Duration(seconds: 5);
    try {
      final storage = vault.storage;
      Future<Uint8List?> onDisk() async => await storage.exists(conflict.path)
          ? await storage.readBytes(conflict.path)
          : null;
      final seen = here ?? (bytes: await onDisk());
      // An edit saved since then is in neither side the person chose from.
      Future<void> stillAsSeen() async {
        if (!listEquals(await onDisk(), seen.bytes)) {
          throw StateError(NextcloudSync.localMovedDuringResolve);
        }
      }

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
            !isMachineRevisionPath(active.path)) {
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
            await stillAsSeen();
            await _snapshotBeforeReplacement(vault.storage, path, asked: true);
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
            await stillAsSeen();
            await _deleteRemote(conflict.path, currentRemote.etag);
          }
          final path = conflict.path;
          await inWriteTurn(vault.storage, path, () async {
            await stillAsSeen();
            await _snapshotBeforeReplacement(vault.storage, path, asked: true);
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
            await stillAsSeen();
            await _snapshotBeforeReplacement(vault.storage, path, asked: true);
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
