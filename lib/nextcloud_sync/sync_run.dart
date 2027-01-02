part of '../nextcloud_sync.dart';

/// One pass of [NextcloudSync]: what it has found and done so far, and its
/// steps in the order [run] takes them. The caller holds the vault's turn.
class _SyncRun {
  _SyncRun(
    this.sync,
    this.vault, {
    required this.trigger,
    required this.initialMode,
    required this.pushOnly,
    required this.remoteChanged,
    required this.isCancelled,
  }) : coveredWrites = vault.pendingSyncWritesFor(sync.config.pendingKey);

  final NextcloudSync sync;
  final Vault vault;
  final String trigger;
  final InitialSyncMode? initialMode;
  final bool pushOnly;
  final bool remoteChanged;
  final bool Function()? isCancelled;
  final runId = DateTime.now().toUtc().microsecondsSinceEpoch.toString();

  // What the run did.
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
  final decisions = <SyncDecision>[];
  // Files really moved so far, for the history, whatever ends the run.
  final changes = <SyncChange>[];

  // Its cursors: null until they are read, so that a run that fails before
  // that saves none.
  Map<String, SyncCursor>? cursors;
  Map<String, SyncCursor> get syncState => cursors!;
  var cursorsDirty = false;

  /// The server steps of earlier runs ([loadServerSteps]).
  late final List<ServerStep> steps;

  /// By path, the server versions this run replaced or took over.
  final _replaced = <String, Set<String?>>{};
  var _stepsTail = Future<void>.value();

  /// By path, the text that went to or came from a paired device in this run.
  final _shared = <String, String>{};
  late final _SyncState loadedState;
  late final bool stateRecovered;

  // What it knows of this device.

  // Local writes this pass will have accounted for by the time it completes.
  // Snapshotted before any work so a save landing mid-pass is not cleared
  // unseen.
  final Set<String> coveredWrites;
  late final bool canSkipLocalScan;
  final deferredLocalPaths = <String>{};
  var pristineStarterPaths = const <String>[];

  /// The push/shortcut local listing, reused by the full path.
  ({List<VaultStorageEntry> raw, Map<String, VaultStorageEntry> syncable})?
  scannedListing;
  late final Map<String, VaultStorageEntry> localEntries;

  // What it knows of the server.
  late final Map<String, _RemoteFile> remote;
  String? freshRootEtag;
  Map<String, String?>? freshFolders;
  var pushRaced = false;
  late final bool allowLocalDeletes;
  RemoteArchiveSnapshot? archiveSnapshot;

  /// Pages with an open question, which this run leaves alone.
  var unresolvedPaths = const <String>{};

  /// The person has seen the deletions of this run and said yes.
  var deletionsSeen = false;

  /// Deleted files that the person chose to put back ([reviewBigSync]), also
  /// in an earlier run that did not come to all of them.
  var putBack = <String>{};

  // The transfers.

  late final _RenameDetection renameDetection;
  late final Map<String, SyncConflict> unresolved;
  late final List<String> allPaths;
  var completed = 0;
  var nextPath = 0;
  var cancelled = false;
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
  late DateTime lastCheckpoint;

  // Its trace.

  var stage = 'start';
  String? currentPath;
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
  // ponytail: trace events are buffered and written once per sync (one SAF
  // write instead of a full read+rewrite per event); a hard process kill
  // loses that run's trace, acceptable for diagnostics.
  final traceEvents = <Map<String, Object?>>[];

  void moved(String path, SyncChangeKind kind, {required bool incoming}) {
    changes.add(
      SyncChange(
        at: DateTime.now().toUtc(),
        path: path,
        kind: kind,
        incoming: incoming,
        remote: sync.config.peerId,
      ),
    );
  }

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
    sync.onProgress?.call(next, path);
  }

  /// Closes out the stage in flight so the last one is not lost.
  Map<String, int> stageProfile() {
    progress(stage);
    return {
      for (final entry in stageMillis.entries)
        if (entry.value > 0) entry.key: entry.value,
    };
  }

  void event(String name, [Map<String, Object?> details = const {}]) =>
      traceEvents.add({
        'timestamp': DateTime.now().toUtc().toIso8601String(),
        'runId': runId,
        'event': name,
        'trigger': trigger,
        ...details,
      });

  Map<String, Object?> profile() => {
    'stageMillis': stageProfile(),
    'listedFolders': sync._listedFolders,
    'listedEntries': sync._listedEntries,
    'propfindMillis': Map.of(sync._propfindMillis),
  };

  Map<String, Object?> counts() => {
    'uploaded': up,
    'downloaded': down,
    'skipped': skip,
    'conflicts': conflict,
    'repaired': repaired,
    'renamed': renamed,
    'deletedLocal': deletedLocal,
    'deletedRemote': deletedRemote,
    'remoteCount': remoteCount,
  };

  void checkCancellation() {
    if (isCancelled?.call() == true) throw SyncCancelled();
  }

  Future<SyncResult> run() async {
    progress(stage);
    event('started');
    try {
      if (!sync.config.isReady) {
        throw StateError('Nextcloud settings are empty');
      }
      progress('load-local-state');
      await loadState();
      return await pushLocal() ?? await finishUnchanged() ?? await syncAll();
    } catch (error) {
      await recordFailure(error);
      rethrow;
    } finally {
      if (archiveSnapshot != null) await archiveSnapshot!.close();
      await sync._trace(vault, traceEvents);
      await appendSyncHistory(vault, changes);
      await sync._finish();
    }
  }

  /// The full pass: lists both sides, compares every path and moves files.
  Future<SyncResult> syncAll() async {
    await stopWhileWaiting();
    await listRemote();
    await checkRemote();
    await scanLocal();
    await reviewBigSync();
    await findRenames();
    await prepareTransfers();
    await removeStarterNotes();
    await orderPaths();
    checkCancellation();
    await transferAll();
    return finish();
  }

  /// Reads the cursors of the last run and decides how far to trust them.
  Future<void> loadState() async {
    loadedState = await sync._loadSyncState(vault);
    steps = await loadServerSteps(vault.storage);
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
    cursors = keepCursors ? loadedState.cursors : <String, SyncCursor>{};
    if (sync.config.isPeer) {
      sync._groupSide = await groupSideOf(vault.storage, sync.config.peerId!);
      sync._commenters = await commentersOf(vault.storage, sync.config.peerId!);
    }
    // Older versions sent files that stay here now (up to 0.51.0 to a paired
    // device, up to 0.55.1 to a server): no longer listed is not deleted.
    final kept = {
      for (final MapEntry(:key, :value) in cursors!.entries)
        if (!sync._isSyncInternal(key)) key: value,
    };
    if (kept.length != cursors!.length) cursorsDirty = true;
    cursors = kept;
    checkCancellation();
    stateRecovered = initialMode == null && loadedState.recovered;
    canSkipLocalScan =
        (trigger == 'poll' || trigger == 'autosave') &&
        initialMode == null &&
        coveredWrites.isEmpty &&
        vault.syncScanIsFresh &&
        !stateRecovered &&
        !loadedState.remoteMismatch &&
        !loadedState.legacy;
    if (loadedState.remoteMismatch) {
      event('state-reset-remote');
    }
    if (stateRecovered) {
      event('state-recovered');
    }
  }

  /// Sends the notes saved here since the last run before anything is listed.
  /// Returns the result when that was all to do.
  Future<SyncResult?> pushLocal() async {
    if (initialMode != null ||
        stateRecovered ||
        loadedState.remoteMismatch ||
        loadedState.legacy ||
        syncState.isEmpty) {
      return null;
    }
    final conflicted = {
      for (final conflict in await loadSyncConflicts(vault))
        nfcPath(conflict.path),
    };
    progress('push-local');
    if (coveredWrites.isNotEmpty) {
      // Reject NFC collisions before any upload can overwrite another note.
      scannedListing = await sync._localFiles(vault.storage);
    }
    for (final path in coveredWrites.toList()) {
      checkCancellation();
      if (sync._isSyncInternal(path) || conflicted.contains(nfcPath(path))) {
        continue;
      }
      try {
        await pushOne(path);
      } catch (error) {
        // Deleted while it was being sent: like one that was gone before.
        if (_stopsWholeRun(error) || !await _isGone(path)) rethrow;
      }
    }
    checkCancellation();
    return pushOnly && !pushRaced ? finishPush() : null;
  }

  /// The paired device takes no change of this person, who only reads the vault
  /// and may not have heard it yet.
  bool _refused(Object error) =>
      sync.config.isPeer &&
      error is WebDavStatusException &&
      error.statusCode == VaultDavServer.refusedStatus;

  /// Until the server has answered once, a push that hangs means no server.
  var answered = false;

  Future<void> pushOne(String path) async {
    if (sync._mineOnlyReads(path) && path != groupSpacePath) return;
    final previous = syncState[nfcPath(path)];
    if (previous != null && previous.remoteEtag == null) return;
    // The receipt certifies the bytes as of the read, not the PUT's end:
    // an autosave landing during a slow upload must not look synced.
    final readAt = DateTime.now().millisecondsSinceEpoch;
    final stat = await vault.storage.stat(path);
    if (stat == null) return; // Deletions need the normal sync guards.
    if (sync._tooLarge(stat.size)) return; // The full pass holds it back.
    final large =
        (stat.size ?? 0) >=
        (sync.config.isPeer ? PartialFiles.minBytes : 10 * 1024 * 1024 + 1);
    final bytes = large ? null : await vault.storage.readBytes(path);
    final hash = bytes == null
        ? await vault.storage.hash(path)
        : sha256.convert(bytes).toString();
    if (hash != previous?.localSha256) {
      // An unchanged version from the server may be older than the paired
      // device's: the full pass asks it first.
      final mine = sync.config.isPeer ? standing(steps, path) : null;
      if (mine?.to != null && mine!.hash == hash) {
        pushRaced = true;
        return;
      }
      // Until the server has answered once, a push that hangs means no server.
      // A large file can take that long by itself: a short question goes first.
      if (!answered) {
        progress('push-first');
        if ((stat.size ?? 0) > 256 * 1024) {
          try {
            await sync._probeRemoteFile(path);
          } on WebDavStatusException catch (error) {
            // A refusal is an answer too: the upload says what is wrong.
            if (error.statusCode >= 500) rethrow;
          }
          progress('push-local');
          answered = true;
        }
      }
      try {
        final etag = await sync._retryTransient(
          () => sync._uploadStorage(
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
                    etag: '"${NextcloudSync._normEtag(previous.remoteEtag)}"',
                  ),
          ),
        );
        if (!answered) progress('push-local');
        answered = true;
        if (bytes != null) {
          await sync._keepShared(
            vault,
            path,
            bytes,
            after: previous?.localSha256,
          );
        }
        syncState[nfcPath(path)] = SyncCursor(
          remoteConfirmed: false,
          recordedAt: readAt,
          localMillis: stat.modified?.millisecondsSinceEpoch,
          localSize: bytes?.length ?? stat.size,
          localSha256: hash,
          uploadedSha256: hash,
          remoteMillis: DateTime.now().millisecondsSinceEpoch,
          // A later probe may describe a peer edit, not these bytes.
          remoteEtag: NextcloudSync._normEtag(etag),
        );
        cursorsDirty = true;
        if (sync.config.isPeer) {
          _shared[path] = hash;
        } else {
          (_replaced[nfcPath(path)] ??= {}).add(previous?.remoteEtag);
        }
        up++;
        moved(path, SyncChangeKind.changed, incoming: false);
        if (!isDeviceScopedVaultPath(path)) upContent++;
      } on _RemoteChanged {
        progress('push-local');
        answered = true;
        pushRaced = true;
        return; // Re-list and let the existing conflict path decide.
      } on WebDavStatusException catch (error) {
        // The full pass brings the list that says so.
        if (!_refused(error)) rethrow;
        answered = true;
        pushRaced = true;
        return;
      }
    }
    // A save of this same path may have landed during the PUT.
    if (await vault.storage.hash(path) == hash) {
      vault.clearPendingSyncWrites([path], remote: sync.config.pendingKey);
    }
    coveredWrites.remove(path);
  }

  Future<SyncResult> finishPush() async {
    if (sync._remoteWrites.isNotEmpty) {
      await verifyWrites(
        syncState,
        loadedState.folders,
        loadedState.folders[''],
      );
    }
    await saveSteps();
    if (cursorsDirty) {
      await sync._saveSyncState(
        vault,
        syncState,
        rootEtag: loadedState.folders[''],
        folders: loadedState.folders,
      );
    }
    event('completed', {
      ...profile(),
      'uploaded': up,
      'downloaded': 0,
      'remoteCount': syncState.length,
    });
    await sync._pruneSyncSnapshots(vault.storage);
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
          NextcloudSync._lastWindowsSkipped[vault.storage.syncIdentity] ??
          const [],
    );
  }

  /// Confirms what this run sent. After a big upload that takes a while, so
  /// the cursors are on disk before it starts: a quit loses none of them.
  Future<void> verifyWrites(
    Map<String, SyncCursor> cursors,
    Map<String, String?> folders,
    String? rootEtag,
  ) async {
    if (sync._remoteWrites.length > NextcloudSync.readBackLimit) {
      await sync._saveSyncState(vault, cursors, rootEtag: rootEtag);
    }
    final left = await sync._refreshWrittenFolders(cursors, folders, (
      done,
      all,
    ) {
      checkCancellation();
      progress('verify-remote-writes $done/$all');
    });
    if (left == 0) return;
    event('uploads-left-to-confirm', {
      'files': left,
      'written': sync._remoteWrites.length,
    });
  }

  /// The result when neither side changed since the last run, else null.
  Future<SyncResult?> finishUnchanged() async {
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
        !sync.config.isWebDav &&
        // First Windows run of this process lists once to find skipped names.
        (!sync.isWindows ||
            NextcloudSync._lastWindowsSkipped.containsKey(
              vault.storage.syncIdentity,
            ))) {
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
        final probedEtag = await sync._retryTransient(sync._rootEtag);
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
            scannedListing ??= await sync._localFiles(vault.storage);
            vault.lastFullSyncScan = DateTime.now();
          }
          checkCancellation();
          if (useCachedLocal ||
              sync._matchesLocalCursorSnapshot(
                scannedListing!.syncable,
                syncState,
                pendingPaths: {
                  for (final c in unresolvedForShortcut) nfcPath(c.path),
                },
              )) {
            remoteCount = syncState.length;
            event('no-change-shortcut', {
              ...profile(),
              if (scannedListing case final listing?)
                'listedEntries':
                    '${listing.syncable.length}/${listing.raw.length} local '
                    '(${sync._topCounts(listing.raw)})',
              ...counts(),
            });
            await sync._pruneSyncSnapshots(vault.storage);
            return SyncResult(
              trigger: trigger,
              uploaded: 0,
              downloaded: 0,
              skipped: 0,
              conflicts: 0,
              remoteCount: remoteCount,
              // Root unchanged: the last full listing's Windows skips still hold.
              skippedPaths:
                  NextcloudSync._lastWindowsSkipped[vault
                      .storage
                      .syncIdentity] ??
                  const [],
            );
          }
        }
      }
    }
    return null;
  }

  Future<void> listRemote() async {
    progress('prepare-remote-folder');
    // MKCOLs the configured folder; it answers 405 every run after the
    // first, so it is deliberately below the shortcut rather than above it.
    // The pre-loop stages need the same transient-error protection as the
    // per-file loop: a socket abort here otherwise kills every run at start.
    await sync._retryTransient(sync._ensureConfiguredFolder);
    progress('list-remote');
    final pendingConflicts = {
      for (final c in await loadSyncConflicts(vault)) nfcPath(c.path): c,
    };
    // Windows lists fully: the incremental listing rebuilds unchanged folders
    // from cursors, and a skipped name has none, so it would drop off the report.
    final remoteResult = initialMode != null || pushRaced || sync.isWindows
        ? (await sync._retryTransient(sync._remoteFiles))!
        : await sync._retryTransient(
            () => sync._changedRemoteFiles(
              syncState,
              loadedState.folders,
              pendingConflicts,
            ),
          );
    remote = remoteResult.files;
    if (sync.isWindows) {
      for (final path in remote.keys.toList()) {
        if (windowsInvalidPath(path)) {
          sync._windowsSkippedPaths.add(path);
          remote.remove(path);
        }
      }
      for (final path in sync._windowsSkippedPaths) {
        if (syncState.remove(path) != null) cursorsDirty = true;
      }
    }
    freshRootEtag = remoteResult.rootEtag;
    freshFolders = remoteResult.folders;
    remoteCount = remote.length;
    checkCancellation();
  }

  /// Stops when the server's folder is not what this run was started for.
  Future<void> checkRemote() async {
    final remoteUserCount = remote.keys
        .where((path) => !path.startsWith('_system/'))
        .length;
    // Mirror of the "refusing to propagate deletions" guard below, for the
    // other direction: a remote listing that no longer looks like a Anthorum
    // vault, or that lost most of what our cursors remember, is a server
    // incident (wiped folder, wrong mount) — restore it, never mirror the
    // wipe locally. Individual remote deletions pass this easily.
    final marked = remote.containsKey('_system/tylog.typ');
    var whole = remote.length >= (syncState.length * 0.5).ceil();
    // Unless what is missing is what a person deleted there (a whole trip or
    // book): the other device says which files that are.
    if (marked && !whole) {
      final said = await _removedThere();
      whole =
          remote.length + _excused(said, (p) => !remote.containsKey(p)) >=
          (syncState.length * 0.5).ceil();
    }
    allowLocalDeletes = marked && whole;
    if (initialMode == InitialSyncMode.uploadLocal &&
        (remoteUserCount > 0 ||
            remote.isNotEmpty && !remote.containsKey('_system/tylog.typ'))) {
      throw StateError(
        'The cloud folder changed and is no longer an empty Anthorum box.',
      );
    }
    if (initialMode == InitialSyncMode.downloadRemote &&
        (!remote.containsKey('_system/tylog.typ') || remoteUserCount == 0)) {
      throw StateError(
        'The cloud folder changed and is not a populated Anthorum box.',
      );
    }
    if (initialMode == InitialSyncMode.safeMerge &&
        remote.isNotEmpty &&
        !remote.containsKey('_system/tylog.typ')) {
      throw StateError('The cloud folder is not an Anthorum box.');
    }
    if (initialMode == InitialSyncMode.downloadRemote) {
      final local = await inspectLocalSync(vault);
      if (local.hasUserContent) {
        throw StateError('The local box changed and is no longer empty.');
      }
      pristineStarterPaths = local.pristineStarterPaths;
    }
  }

  Future<Set<String>> _removedThere() async {
    final said = <String>{};
    for (final path in remote.keys) {
      if (!path.startsWith('$removedByHandDir/')) continue;
      final captured = await sync._captureRemote(
        path,
        remoteFile: remote[path],
      );
      try {
        said.addAll(parseRemoved(await captured.file.readAsString()));
      } finally {
        await captured.file.delete();
      }
    }
    return said;
  }

  /// How many of the files that are [gone] were deleted by hand, with the
  /// content both sides last had.
  int _excused(Set<String> removed, bool Function(String path) gone) =>
      syncState.entries
          .where(
            (e) =>
                gone(e.key) &&
                removed.contains(removedKey(e.key, e.value.localSha256 ?? '')),
          )
          .length;

  Future<void> scanLocal() async {
    // The shortcut above already walked the tree; on a pass where it found a
    // local change, re-walking cost a second full SAF listing (9.3s of an
    // 18.1s pass on the P30's 11,610 files). Nothing local is written
    // between the two points, so the snapshot is the same one either way.
    progress('scan-local');
    final skippedLocalScan =
        canSkipLocalScan &&
        !vault.hasPendingSyncWrites &&
        !pushRaced &&
        scannedListing == null &&
        !listsOtherCapitals;
    if (skippedLocalScan) {
      localEntries = {
        for (final entry in syncState.entries)
          entry.key: VaultStorageEntry(
            path: entry.key,
            isDirectory: false,
            size: entry.value.localSize,
            modified: entry.value.localMillis == null
                ? null
                : DateTime.fromMillisecondsSinceEpoch(entry.value.localMillis!),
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
            NextcloudSync._normEtag(file.etag) ==
                NextcloudSync._normEtag(previous.remoteEtag) &&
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
      final localListing =
          scannedListing ?? await sync._localFiles(vault.storage);
      vault.lastFullSyncScan = DateTime.now();
      localEntries = localListing.syncable;
      repaired = await sync._cleanResolvedConflictCopies(
        vault,
        localListing.raw,
      );
    }
    checkCancellation();
    if (!skippedLocalScan) {
      final list = await forgetReturned(
        vault.storage,
        () => {
          // As the disk spells it: it is looked up there.
          for (final MapEntry(key: path, value: entry) in localEntries.entries)
            entry.path: ?syncState[path]?.localSha256,
        },
      );
      final entry = list == null ? null : await vault.storage.stat(list);
      if (entry != null) localEntries[nfcPath(list!)] = entry;
    }
    if (syncState.isNotEmpty && remote.isNotEmpty && localEntries.isEmpty) {
      throw StateError(
        'Local box listed no syncable files; refusing to propagate deletions.',
      );
    }
  }

  Future<void> findRenames() async {
    progress('detect-renames');
    final conflicted = {
      for (final conflict in await loadSyncConflicts(vault))
        nfcPath(conflict.path),
    };
    // Who only reads renames nothing for the others.
    final oneWay = sync._groupSide != GroupSide.both;
    if (!oneWay) await matchCapitals(conflicted);
    var found = const _RenameDetection(
      decisions: [],
      protectedLocalDeletions: <String>{},
    );
    if (!oneWay && deferredLocalPaths.isEmpty) {
      try {
        found = await sync._detectRenames(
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
      } on WebDavStatusException catch (error) {
        // This run brings the list that says who only reads; without it every
        // later run would stop at the same rename.
        if (!_refused(error)) rethrow;
      }
    }
    renameDetection = found;
    renamed += renameDetection.decisions.length;
    decisions.addAll(renameDetection.decisions);
    // ponytail: proportional guard against a flaky DocumentsProvider dropping
    // listing entries; threshold max(10, 25%). The person's own files were
    // asked about before ([reviewBigSync]); this holds for the app's.
    bool gone(String path) =>
        !localEntries.containsKey(path) && remote.containsKey(path);
    var plannedDeletions = syncState.keys.where(gone).length;
    final deletionLimit = math.max(10, syncState.length ~/ 4);
    if (plannedDeletions > deletionLimit) {
      plannedDeletions -= _excused(await readRemoved(vault.storage), gone);
    }
    if (plannedDeletions > deletionLimit && !deletionsSeen) {
      throw StateError(
        'Refusing to propagate $plannedDeletions deletions '
        '(limit $deletionLimit); local listing may be incomplete.',
      );
    }
  }

  Future<void> prepareTransfers() async {
    // Save the bootstrap/reset marker before the first transfer. A retry can
    // then resume even if Android kills the process before the first batch.
    // Only a genuine reset/bootstrap needs this write — a plain steady-state
    // run hasn't changed anything relative to what's already on disk.
    if (stateRecovered || loadedState.remoteMismatch || initialMode != null) {
      await sync._saveSyncState(vault, syncState, rootEtag: freshRootEtag);
    }
    if (sync._shouldUseArchive(
      initialMode: initialMode,
      stateRecovered: stateRecovered,
      local: localEntries,
      remote: remote,
      state: syncState,
    )) {
      try {
        archiveSnapshot = await sync._downloadArchive(remote, progress);
      } on IOException {
        archiveSnapshot = null; // fall back to per-file transfers
      } on TimeoutException {
        archiveSnapshot = null;
      }
    }
    if (archiveSnapshot != null) progress('extract-archive');
  }

  /// Makes room for the vault this device downloads.
  Future<void> removeStarterNotes() async {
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
        await sync._snapshotBeforeReplacement(vault.storage, actualPath);
        await vault.storage.delete(actualPath);
      });
      sync._recordLocalContentChange(actualPath);
      localEntries.remove(path);
    }
  }

  Future<void> orderPaths() async {
    unresolved = {
      for (final conflict in await loadSyncConflicts(vault))
        nfcPath(conflict.path): conflict,
    };
    allPaths = <String>{
      ...localEntries.keys,
      ...remote.keys,
      ...syncState.keys,
      ...unresolved.keys,
    }.difference(sync._windowsSkippedPaths).toList();
    allPaths.sort((a, b) {
      if (a == vaultFormatPath) return -1;
      if (b == vaultFormatPath) return 1;
      // What programs wrote is known before the pages are compared.
      final aProgram = a.startsWith('$programWritesDir/');
      if (aProgram != b.startsWith('$programWritesDir/')) {
        return aProgram ? -1 : 1;
      }
      // Apply proven absences before transfers; _syncPath keeps the wipe and
      // local-change guards. No second confirmation pull is needed.
      final aMissing = syncState.containsKey(a) && !remote.containsKey(a);
      final bMissing = syncState.containsKey(b) && !remote.containsKey(b);
      return aMissing == bMissing ? a.compareTo(b) : (aMissing ? -1 : 1);
    });
  }

  Future<void> transferAll() async {
    lastCheckpoint = DateTime.now();
    // The format alone and first: when another device converted the vault,
    // a version that does not know it must send and write nothing more.
    if (allPaths.firstOrNull == vaultFormatPath) {
      await worker(1);
      await vault.storage.checkVaultFormat(fresh: true);
    }
    final first = allPaths.lastIndexWhere(
      (path) => path.startsWith('$programWritesDir/'),
    );
    if (first >= 0) await worker(first + 1);
    // 8 in-flight requests: local I/O behind these is capped lower anyway
    // (SafBridge runs 4 read threads and 1 write thread), so this mainly
    // buys overlap on network latency. Archive bootstrap stays serial.
    await Future.wait(
      List.generate(
        math.min(
          archiveSnapshot != null
              ? 1
              : sync.config.slowLine
              ? 2
              : 8,
          allPaths.length,
        ),
        (_) => worker(allPaths.length),
      ),
    );
    await checkpointTail;
    if (firstError == null && failedPaths.isNotEmpty) {
      // Keep what the run did, then report the first failure as before;
      // the failed files are retried next run.
      await sync._saveSyncState(vault, syncState, rootEtag: freshRootEtag);
      progress('sync-failed-files ${failedPaths.length}', failedPaths.first);
      firstError = fileError;
      firstStack = fileStack;
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError!, firstStack!);
    }
  }

  /// The files being sent or fetched now, the longest running first: that one
  /// is named on screen, not the small file that just passed it.
  final _inFlight = <String>{};

  /// Takes one path after another until [end], beside the other workers.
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
      _inFlight.add(path);
      progress('sync-file $completed/${allPaths.length}', _inFlight.first);
      try {
        // Android drops sockets mid-request (power save, network switch);
        // one blip must not abort a multi-minute run.
        final result = await sync._retryTransient(
          () => sync._syncPath(
            vault: vault,
            path: localEntries[path]?.path ?? path,
            localStat: localEntries[path],
            remoteFile: remote[path],
            previous: syncState[path],
            stateRecovered: stateRecovered,
            initialMode: initialMode,
            unresolvedConflict: unresolved[path],
            possibleRename: renameDetection.protectedLocalDeletions.contains(
              path,
            ),
            allowLocalDeletes: allowLocalDeletes,
            archive: archiveSnapshot,
            steps: steps,
            putBack: putBack.contains(path),
          ),
        );
        record(path, result);
        completed++;
        _inFlight.remove(path);
        progress(
          'sync-file $completed/${allPaths.length}',
          _inFlight.firstOrNull ?? path,
        );
        await checkpoint();
      } catch (error, stack) {
        if (_refused(error)) {
          skip++;
          completed++;
        } else if (!_stopsWholeRun(error) && await _goneSince(path)) {
          // Deleted, renamed or joined while it was being sent: no fault. The
          // next run sees it gone, so it must not count as covered by this one.
          coveredWrites.removeWhere(
            (covered) => nfcPath(covered) == nfcPath(path),
          );
          skip++;
          completed++;
        } else if (_stopsWholeRun(error) ||
            failedPaths.length + 1 >= maxFailedPathsPerRun) {
          firstError ??= error;
          firstStack ??= stack;
        } else {
          failedPaths.add(path);
          fileError ??= error;
          fileStack ??= stack;
        }
      } finally {
        _inFlight.remove(path);
      }
    }
  }

  /// Whether the file [path] was here at the start of the run and no longer is.
  Future<bool> _goneSince(String path) async {
    final entry = localEntries[path];
    return entry != null && await _isGone(entry.path);
  }

  /// A storage that can't say counts as still having it.
  Future<bool> _isGone(String path) async {
    try {
      return !await vault.storage.exists(path);
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('sync looks for a page', error, stack));
      return false;
    }
  }

  /// Adds what happened to [path] to the cursors, the counts and the history.
  void record(String path, _PathResult result) {
    if (result.decision.reason == _waitsForFastLine) {
      // Still to be sent: it must not count as covered by this run.
      coveredWrites.removeWhere((covered) => nfcPath(covered) == path);
    }
    if (result.updateCursor && !sync.config.isPeer) noteStep(path, result);
    if (sync.config.isPeer &&
        (result.decision.action == SyncAction.download ||
            result.decision.action == SyncAction.upload)) {
      if (result.cursor?.localSha256 case final hash?) _shared[path] = hash;
    }
    if (result.updateCursor) {
      if (result.cursor == null) {
        if (syncState.remove(path) != null) cursorsDirty = true;
      } else {
        final previousCursor = syncState[path];
        syncState[path] = result.cursor!;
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
    } else if (result.downloaded > 0 && path.startsWith('_system/reading/')) {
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
  }

  /// Remembers what [result] replaced on the server; before the new cursor.
  void noteStep(String path, _PathResult result) {
    final moved = const {
      SyncAction.upload,
      SyncAction.download,
      SyncAction.deleteRemote,
      SyncAction.deleteLocal,
    }.contains(result.decision.action);
    // Also a version taken over without a transfer, as the same text is here:
    // else this device still seems to stand at the older one.
    final before = standing(steps, path);
    final to = NextcloudSync._normEtag(result.cursor?.remoteEtag);
    if (!moved && (before == null || before.to == to)) return;
    (_replaced[path] ??= {}).addAll([
      before?.to,
      syncState[path]?.remoteEtag,
      remote[path]?.etag,
      result.observedEtag,
    ]);
  }

  /// Done once every step noted so far is on disk, also one that another
  /// transfer is writing.
  Future<void> saveSteps() {
    final write = _stepsTail.then((_) => _writeSteps());
    _stepsTail = write.catchError((_) {});
    return write;
  }

  Future<void> _writeSteps() async {
    // Taken before the first wait: other files go on meanwhile.
    final shared = Map.of(_shared), replaced = Map.of(_replaced);
    _shared.clear();
    _replaced.clear();
    await leaveServerVersions(vault.storage, shared);
    if (replaced.isEmpty) return;
    final rows = <ServerStep>[];
    for (final MapEntry(key: path, value: from) in replaced.entries) {
      final to = NextcloudSync._normEtag(syncState[path]?.remoteEtag);
      rows.add((
        path: path,
        from: {
          for (final etag in from)
            if (NextcloudSync._normEtag(etag) case final version?
                when version != to)
              version,
        }.toList(),
        to: to,
        hash: syncState[path]?.localSha256,
      ));
    }
    await addServerSteps(vault.storage, rows);
  }

  /// Time-based, not every-N-files. A checkpoint re-encodes *every*
  /// cursor, not just the ones that changed, so triggering it per N
  /// files makes a run scale with vault size squared: measured on a
  /// 2061-path vault, one checkpoint is 38 ms of blocked isolate on a
  /// P30 and the old `% 10` gate fired 206 times — 2.75 s of encoding,
  /// and ~110 MB written through SafBridge's single write thread, whose
  /// fair lock blocks every concurrent read while it runs.
  ///
  /// The trade is what a mid-sync process kill costs, and it is small:
  /// the cursors it would lose only save the *next* run from
  /// re-comparing those paths, not from re-transferring them, and the
  /// post-loop save in [finish] still persists everything
  /// on a clean finish.
  Future<void> checkpoint() async {
    if (cursorsDirty &&
        DateTime.now().difference(lastCheckpoint) >=
            NextcloudSync.checkpointInterval) {
      final snapshot = Map<String, SyncCursor>.of(syncState);
      // First: the app can be closed between the two.
      await saveSteps();
      final write = checkpointTail.then(
        (_) => sync._saveSyncState(vault, snapshot, rootEtag: freshRootEtag),
      );
      checkpointTail = write.catchError((_) {});
      await write;
      cursorsDirty = false;
      lastCheckpoint = DateTime.now();
    }
  }

  Future<SyncResult> finish() async {
    if (cancelled) throw SyncCancelled();
    checkCancellation();

    if (sync._remoteWrites.isNotEmpty) {
      await verifyWrites(syncState, freshFolders!, freshRootEtag);
      freshRootEtag = freshFolders![''];
    }
    await sync._pruneSyncSnapshots(vault.storage);
    progress('save-local-state');
    if (deferredLocalPaths.isNotEmpty) {
      // Re-list and fully scan next time; these cursors do not describe the
      // freshly listed folder, so its etag cannot safely be cached yet.
      freshFolders = null;
      vault.lastFullSyncScan = null;
    }
    await saveSteps();
    // Folder skips are safe only after every listed file has a cursor.
    // Partial checkpoints deliberately omit folders so a retry re-lists.
    await sync._saveSyncState(
      vault,
      syncState,
      rootEtag: freshRootEtag,
      folders: freshFolders,
    );
    // Before the list goes, which has them too.
    await forgetPutBack();
    if (deletionsSeen) {
      await dropSyncReview(vault.storage, sync.config.pendingKey);
    }
    await pruneRevisions();
    // Only what this pass actually looked at. A save landing mid-pass stays
    // queued for the next one — the same contract the scan cache uses for
    // its own stale set, and the reason both take a snapshot up front rather
    // than clearing wholesale at the end.
    vault.clearPendingSyncWrites(coveredWrites, remote: sync.config.pendingKey);
    vault.leftBySync[sync.config.pendingKey] = {
      ...deferredLocalPaths,
      for (final decision in decisions)
        if (decision.leftDifferent) decision.path,
    };
    event('completed', {
      ...profile(),
      ...counts(),
      'decisions': decisions.map((decision) => decision.toJson()).toList(),
    });
    return SyncResult(
      trigger: trigger,
      uploaded: up,
      uploadedContent: upContent,
      downloaded: down,
      downloadedContent: downContent,
      localContentChanged: sync._localContentChanged,
      downloadedReadingState: downReading,
      skipped: skip,
      conflicts: conflict,
      remoteCount: remoteCount,
      repaired: repaired,
      renamed: renamed,
      deletedLocal: deletedLocal,
      deletedRemote: deletedRemote,
      settled: List.of(sync._settled),
      skippedPaths:
          NextcloudSync._lastWindowsSkipped[vault.storage.syncIdentity] =
              sync._windowsSkippedPaths.toList()..sort(),
    );
  }

  Future<void> pruneRevisions() async {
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
  }

  Future<void> recordFailure(Object error) async {
    vault.lastFullSyncScan = null;
    final checkpoint = cursors;
    if (checkpoint != null) {
      try {
        await sync._saveSyncState(vault, checkpoint, rootEtag: freshRootEtag);
        await saveSteps();
      } catch (checkpointError) {
        event('checkpoint-failed', {
          'errorType': checkpointError.runtimeType.toString(),
          'errorMessage': _safeErrorMessage(checkpointError),
        });
      }
    }
    event(
      switch (error) {
        SyncCancelled() => 'cancelled',
        SyncNeedsReview() => 'waits-for-review',
        _ => 'failed',
      },
      {
        ...profile(),
        'stage': stage,
        'path': ?currentPath,
        'errorType': error.runtimeType.toString(),
        'errorMessage': _safeErrorMessage(error),
        ...counts(),
        'decisions': decisions.map((decision) => decision.toJson()).toList(),
      },
    );
  }
}
