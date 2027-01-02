part of '../nextcloud_sync.dart';

/// What the server versions say about a file two paired devices differ on.
enum _ByServer { takeTheirs, sendMine, leave }

/// Why a file is left alone on a slow line.
const _waitsForFastLine = 'waits-for-fast-line';

extension _PathSync on NextcloudSync {
  bool _shouldUseArchive({
    required InitialSyncMode? initialMode,
    required bool stateRecovered,
    required Map<String, VaultStorageEntry> local,
    required Map<String, _RemoteFile> remote,
    required Map<String, SyncCursor> state,
  }) {
    if (initialMode == InitialSyncMode.downloadRemote) return remote.isNotEmpty;
    // Any run with many cursor-less remote files (interrupted bootstrap being
    // resumed, bulk upload from another device) benefits from one ZIP GET.
    // A file both sides have, the same size, whose server checksum is known
    // is compared by hash without a download: it does not count toward the
    // archive (a first safe merge of a 31k-file copy fetched it all).
    bool comparableByHash(MapEntry<String, _RemoteFile> entry) {
      final mine = local[entry.key];
      return mine != null &&
          entry.value.sha256 != null &&
          entry.value.length != null &&
          mine.size == entry.value.length;
    }

    final candidates = remote.entries.where(
      (entry) =>
          !local.containsKey(entry.key) ||
          ((stateRecovered || !state.containsKey(entry.key)) &&
              !comparableByHash(entry)),
    );
    final list = candidates.toList();
    if (list.length < 32) return false;
    final candidateBytes = list.fold<int>(
      0,
      (total, entry) => total + (entry.value.length ?? 0),
    );
    final totalBytes = remote.values.fold<int>(
      0,
      (total, file) => total + (file.length ?? 0),
    );
    // ponytail: a fixed crossover avoids downloading a huge archive for a few
    // changes; tune this only if device measurements show a worse boundary.
    return totalBytes == 0 || candidateBytes * 2 >= totalBytes;
  }

  Future<RemoteArchiveSnapshot?> _downloadArchive(
    Map<String, _RemoteFile> remote,
    void Function(String stage, String? path) progress,
  ) async {
    progress('download-archive', null);
    final temporary = await _privateTempFile();
    InputFileStream? input;
    var keep = false;
    try {
      final request = await _open('GET', config.rootUri);
      request.headers.set(HttpHeaders.acceptHeader, 'application/zip');
      final response = await request.close().timeout(
        const Duration(seconds: 60),
      );
      final status = response.statusCode;
      if (const {
        HttpStatus.badRequest,
        HttpStatus.notFound,
        HttpStatus.methodNotAllowed,
        HttpStatus.notAcceptable,
        HttpStatus.unsupportedMediaType,
        HttpStatus.notImplemented,
      }.contains(status)) {
        _WebDavClient._discard(response);
        return null;
      }
      await _requireStatus(response, 'GET archive');
      final total = response.contentLength;
      var received = 0;
      final reportWatch = Stopwatch()..start();
      var lastReport = 0;
      void report() => progress(
        total > 0
            ? 'download-archive ${(received * 100 / total).floor()}%'
            : 'download-archive ${(received / (1024 * 1024)).toStringAsFixed(1)} MiB',
        null,
      );
      await saveBody(
        response,
        config.rootUri,
        temporary,
        onReceived: (bytes) {
          received = bytes;
          if (reportWatch.elapsedMilliseconds - lastReport >= 500) {
            lastReport = reportWatch.elapsedMilliseconds;
            report();
          }
        },
      );
      report();
      // Skipped for a decompressed body; see _download in webdav_client.dart.
      if (response.compressionState !=
              HttpClientResponseCompressionState.decompressed &&
          response.contentLength >= 0 &&
          await temporary.length() != response.contentLength) {
        throw const HttpException('GET archive truncated body');
      }
      progress('validate-archive', null);
      input = InputFileStream(temporary.path);
      final archive = ZipDecoder().decodeStream(input);
      final files = _validatedArchiveFiles(archive, remote);
      if (files == null) return null;
      final after = (await _remoteFiles())!.files;
      if (!_sameRemoteSnapshot(remote, after)) {
        throw StateError('Cloud changed during archive download; Retry.');
      }
      keep = true;
      return RemoteArchiveSnapshot(
        source: temporary,
        input: input,
        files: files,
      );
    } on ArchiveException catch (_) {
      return null;
    } on FormatException catch (_) {
      return null;
    } on RangeError catch (_) {
      return null;
    } finally {
      if (!keep) {
        if (input != null) await input.close();
        if (await temporary.exists()) await temporary.delete();
      }
    }
  }

  Map<String, ArchiveFile>? _validatedArchiveFiles(
    Archive archive,
    Map<String, _RemoteFile> remote,
  ) {
    Map<String, ArchiveFile>? map({required bool stripRoot}) {
      final out = <String, ArchiveFile>{};
      final root = config.rootUri.pathSegments
          .where((part) => part.isNotEmpty)
          .lastOrNull;
      // A server whose address is the vault itself has no folder to strip.
      if (stripRoot && root == null) return null;
      for (final file in archive.files) {
        if (file.isSymbolicLink || file.name.contains('\\')) return null;
        if (file.isDirectory) continue;
        var path = file.name;
        if (stripRoot) {
          if (!path.startsWith('$root/')) return null;
          path = path.substring(root!.length + 1);
        }
        try {
          validateVaultPath(path);
        } on ArgumentError {
          return null;
        }
        if (_isSyncInternal(path)) continue;
        path = nfcPath(path);
        final expected = remote[path];
        if (expected == null || out.containsKey(path)) return null;
        if (expected.length != null && expected.length != file.size) {
          return null;
        }
        out[path] = file;
      }
      return out.length == remote.length && remote.keys.every(out.containsKey)
          ? out
          : null;
    }

    return map(stripRoot: false) ?? map(stripRoot: true);
  }

  bool _sameRemoteSnapshot(
    Map<String, _RemoteFile> before,
    Map<String, _RemoteFile> after,
  ) {
    if (before.length != after.length ||
        !before.keys.every(after.containsKey)) {
      return false;
    }
    for (final entry in before.entries) {
      final current = after[entry.key]!;
      if (entry.value.length != current.length) return false;
      if (entry.value.etag != null && current.etag != null) {
        if (NextcloudSync._normEtag(entry.value.etag) !=
            NextcloudSync._normEtag(current.etag)) {
          return false;
        }
      } else if (entry.value.modified != current.modified) {
        return false;
      }
    }
    return true;
  }

  /// One recursive listing feeds both the syncable path map used by the main
  /// loop and the raw entries (which include `.remote-conflict-*` copies)
  /// needed by [_cleanResolvedConflictCopies], instead of two tree walks.
  Future<
    ({List<VaultStorageEntry> raw, Map<String, VaultStorageEntry> syncable})
  >
  _localFiles(VaultStorage storage) async {
    var raw = await storage.list(recursive: true);
    // A write cut off by a killed app is no deletion.
    final recovered = await recoverStrandedWrites(storage, raw);
    if (recovered.isNotEmpty) raw = [...raw, ...recovered];
    final syncable = <String, VaultStorageEntry>{};
    for (final entity in raw) {
      if (entity.isDirectory || entity.path.endsWith('.tmp')) continue;
      if (_isSyncInternal(entity.path)) continue;
      // Compare canonical names, but retain the filesystem spelling in the entry.
      final key = nfcPath(entity.path);
      if (syncable.containsKey(key)) {
        throw StateError('Local paths have the same NFC name: $key');
      }
      syncable[key] = entity;
    }
    return (raw: raw, syncable: syncable);
  }

  // Diagnostics: entries per top-level folder of a local walk.
  String _topCounts(List<VaultStorageEntry> raw) {
    final counts = <String, int>{};
    for (final e in raw) {
      final parts = e.path.split('/');
      final top = parts.length > 2 ? '${parts[0]}/${parts[1]}' : parts[0];
      counts[top] = (counts[top] ?? 0) + 1;
    }
    final sorted = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return sorted.take(6).map((e) => '${e.key}=${e.value}').join(',');
  }

  /// Unconflicted local paths must match their cursor's mtime+size exactly.
  /// Pending conflicts stay outside this check until the user resolves them.
  bool _matchesLocalCursorSnapshot(
    Map<String, VaultStorageEntry> local,
    Map<String, SyncCursor> cursors, {
    Set<String> pendingPaths = const {},
  }) {
    final paths = {...local.keys, ...cursors.keys}..removeAll(pendingPaths);
    for (final path in paths) {
      final entry = local[path];
      final cursor = cursors[path];
      if (entry == null || cursor == null) return false;
      final millis = entry.modified?.millisecondsSinceEpoch;
      if (millis == null || millis != cursor.localMillis) return false;
      if (entry.size == null || entry.size != cursor.localSize) return false;
    }
    return true;
  }

  /// Whether a file of [size] bytes waits for a faster line than this one.
  bool _tooLarge(int? size) =>
      config.largestFile != null && (size ?? 0) > config.largestFile!;

  Future<_PathResult> _syncPath({
    required Vault vault,
    required String path,
    required VaultStorageEntry? localStat,
    required _RemoteFile? remoteFile,
    required SyncCursor? previous,
    required bool stateRecovered,
    required InitialSyncMode? initialMode,
    // Reassigned when a cache conflict is discarded below.
    // ignore: parameter_assignments
    SyncConflict? unresolvedConflict,
    required bool possibleRename,
    required bool allowLocalDeletes,
    required RemoteArchiveSnapshot? archive,
    required List<ServerStep> steps,
    // The person chose to put this file back where it is missing.
    required bool putBack,
  }) async {
    final localExists = localStat != null;
    final remoteExists = remoteFile != null;
    final remoteTime = remoteFile?.modified;
    Uint8List? localBytes;
    String? localHash;
    String? downloadedHash;
    int? recordedAt;
    if (localExists) {
      final millis = localStat.modified?.millisecondsSinceEpoch;
      // The same mtime+size gate as the shortcut, and the same blind spot: at
      // SAF's second granularity a same-size edit inside one second reuses the
      // *previous* hash and the path is then judged unchanged. Skipping the
      // shortcut is not enough on its own — the full pass reaches this and
      // makes the identical mistake — so a path with a pending local write is
      // always re-hashed. That costs one digest for a file we know just moved.
      if (previous?.localSha256 != null &&
          !vault.isPendingSyncWrite(path) &&
          !(unresolvedConflict != null && isMachineRevisionPath(path)) &&
          millis != null &&
          millis == previous!.localMillis &&
          previous.recordedAt != null &&
          previous.recordedAt! - millis >= 2000 &&
          localStat.size != null &&
          localStat.size == previous.localSize) {
        localHash = previous.localSha256;
        recordedAt = previous.recordedAt;
      } else {
        // Native streaming digest: hashing here used to pull the whole file
        // across the platform channel for every changed path, even the ones
        // that turn out to be downloads or skips. _uploadStorage reads the
        // bytes itself on the paths that actually upload.
        recordedAt = DateTime.now().millisecondsSinceEpoch;
        localHash = await vault.storage.hash(path);
      }
    }
    // The editor's 400ms autosave can land between the scan-time hash above
    // and the upload's own read of the file. Snapshotting bytes and hashing
    // exactly those bytes keeps the PUT body, its OC-Checksum, and the
    // recorded cursor describing one version — otherwise the next run sees
    // its own upload as a remote change and manufactures a conflict.
    Future<void> snapshotForUpload() async {
      if ((localStat?.size ?? 0) > 10 * 1024 * 1024 &&
          vault.storage.openRead(path, 0, 0) != null) {
        return;
      }
      recordedAt = DateTime.now().millisecondsSinceEpoch;
      localBytes = await vault.storage.readBytes(path);
      final snapshotHash = sha256.convert(localBytes!).toString();
      if (snapshotHash != localHash) {
        localHash = snapshotHash;
        localStat = await vault.storage.stat(path) ?? localStat;
      }
    }

    final remoteChanged = previous == null
        ? remoteExists
        : !remoteExists ||
              (previous.remoteEtag != null && remoteFile.etag != null
                  ? NextcloudSync._normEtag(remoteFile.etag) !=
                        NextcloudSync._normEtag(previous.remoteEtag)
                  : _isChanged(remoteTime, previous.remoteMillis));
    final localChanged = previous == null
        ? localExists
        : localHash != previous.localSha256 ||
              localExists &&
                  remoteChanged &&
                  isMergedJsonPath(path) &&
                  await vault.sharedSince(path, localHash!, remote: _listsWith);
    if (_tooLarge(localStat?.size) &&
            localChanged &&
            !(remoteExists && remoteFile.sha256 == localHash) ||
        _tooLarge(remoteFile?.length) &&
            remoteChanged &&
            !(localExists && remoteFile?.sha256 == localHash) ||
        // Gone there: perhaps only renamed, which the faster line will show
        // without sending the file.
        _tooLarge(localStat?.size) && previous != null && !remoteExists) {
      return _PathResult(
        decision: SyncDecision(
          path: path,
          action: SyncAction.skip,
          reason: _waitsForFastLine,
          leftDifferent: true,
          localMillis: localStat?.modified?.millisecondsSinceEpoch,
          remoteMillis: remoteTime?.millisecondsSinceEpoch,
        ),
        updateCursor: false,
        cursor: null,
        skipped: 1,
      );
    }
    // In a shared vault only editors change files for the others. The file here
    // and the reader's own stay as they are; the group's list goes both ways.
    if (path != groupSpacePath &&
        (_mineOnlyReads(path) && localChanged ||
            _theirsOnlyReads(path) && remoteChanged) &&
        !(localExists && remoteExists && remoteFile.sha256 == localHash)) {
      return _PathResult(
        decision: SyncDecision(
          path: path,
          action: SyncAction.skip,
          reason: 'reads-only',
          localMillis: localStat?.modified?.millisecondsSinceEpoch,
          remoteMillis: remoteTime?.millisecondsSinceEpoch,
        ),
        updateCursor: false,
        cursor: null,
        skipped: 1,
      );
    }
    if (path == groupSpacePath && _theirsOnlyReads(path)) {
      return _syncReadersPeople(
        vault,
        remoteFile: remoteFile,
        previous: previous,
        remoteChanged: remoteChanged,
        unresolvedConflict: unresolvedConflict,
        archive: archive,
      );
    }
    final listingConfirmsUpload =
        previous?.remoteEtag != null &&
        remoteFile?.etag != null &&
        NextcloudSync._normEtag(remoteFile!.etag) ==
            NextcloudSync._normEtag(previous!.remoteEtag);
    // 0.49.1 and older recorded a merged note as sent when the server had
    // refused it. The server's own checksum says that the two differ.
    final wrongRecord =
        path.endsWith('.typ') &&
        previous != null &&
        localHash != null &&
        !localChanged &&
        !remoteChanged &&
        remoteFile?.sha256 != null &&
        remoteFile!.sha256 != localHash;
    var action = SyncAction.skip;
    DateTime? uploadedRemoteTime;
    String? uploadedRemoteEtag;
    String? observedRemoteEtag;
    var reason = '';
    var uploaded = 0;
    var downloaded = 0;
    var skipped = 0;
    var conflicts = 0;
    var repaired = 0;
    var deletedRemote = 0;
    var deletedLocal = 0;
    // Skipped while the two copies still differ: the next pass looks again.
    var leaveCursor = false;

    var verifiedRevision = false;
    if (unresolvedConflict != null &&
        isMachineRevisionPath(path) &&
        localExists &&
        remoteExists &&
        remoteFile.sha256 != null &&
        localHash == remoteFile.sha256) {
      await _dropSettled(vault, path, unresolvedConflict);
      unresolvedConflict = null;
      verifiedRevision = true;
    }

    // Both sides accepted the deletion while a conflict was pending. There
    // is no live version left to arbitrate; do not leave a permanent blocker.
    if (unresolvedConflict != null &&
        !localExists &&
        !remoteExists &&
        allowLocalDeletes &&
        // A cached poll only knows paths with a cursor; a conflicted new file
        // has none. Ask the disk before discarding the only evidence.
        !await vault.storage.exists(path)) {
      await _dropSettled(vault, path, unresolvedConflict);
      unresolvedConflict = null;
    }

    // An older version recorded unsent text as sent while a conflict waited, so
    // what the newer copy replaces here is kept.
    var settledByNewer = false;
    // A conflict with a paired device holds the path for the server too. When
    // this device has nothing unsent and the server has a newer copy, take it:
    // the paired device still has its own copy, and the next sync with it asks
    // again if the two really differ.
    // The same the other way round: a page that came from a paired device looks
    // like an edit made here once the server has a later version of it. That
    // device's newer copy ends the question, and the server is compared again.
    if (unresolvedConflict != null &&
        !unresolvedConflict.local &&
        config.isPeer == (unresolvedConflict.peerId == null) &&
        localExists &&
        remoteExists &&
        remoteChanged &&
        !localChanged &&
        !stateRecovered &&
        previous!.remoteConfirmed) {
      final captured = await _captureRemote(
        path,
        archive: archive,
        remoteFile: remoteFile,
      );
      try {
        await _keepDeviceText(vault, unresolvedConflict, captured.file);
      } finally {
        await captured.file.delete();
      }
      await _dropSettled(vault, path, unresolvedConflict);
      unresolvedConflict = null;
      settledByNewer = true;
    }

    // The app removed its own file here (old link records move into one file
    // per folder) while a conflict on it waited: take the other copy, so
    // nothing in it is lost, and the app tidies it up again.
    var takeRemoteAppState = false;
    if (unresolvedConflict != null &&
        !localExists &&
        remoteExists &&
        isAppStatePath(path) &&
        !await vault.storage.exists(path)) {
      await _dropSettled(vault, path, unresolvedConflict);
      unresolvedConflict = null;
      takeRemoteAppState = true;
    }

    SyncConflictResolution? revisionWinner;
    Uint8List? revisionRemoteBytes;
    String? revisionRemoteEtag;
    var adoptRemoteConflict = false;
    // Its record goes once the page is settled: until then nothing is decided.
    SyncConflict? settling;
    if (unresolvedConflict != null &&
        !unresolvedConflict.local &&
        localExists &&
        remoteExists) {
      final captured =
          await _keptRemote(vault, unresolvedConflict, remoteFile) ??
          await _captureRemote(path, archive: archive, remoteFile: remoteFile);
      try {
        if (isMachineRevisionPath(path)) {
          recordedAt = DateTime.now().millisecondsSinceEpoch;
        }
        final bytes = localBytes ?? await vault.storage.readBytes(path);
        if (isMachineRevisionPath(path)) {
          localBytes = bytes;
          localHash = sha256.convert(bytes).toString();
          localStat = await vault.storage.stat(path) ?? localStat;
          revisionRemoteBytes = await captured.file.readAsBytes();
          // A compressed GET answers ETag "…-gzip", which If-Match on the
          // PUT never matches (412 on every run on the real server).
          final getEtag = NextcloudSync._normEtag(captured.etag);
          revisionRemoteEtag = getEtag == null ? null : '"$getEtag"';
          revisionWinner = revisionEnvelopeWinner(
            local: bytes,
            remote: revisionRemoteBytes,
          );
          // Without a GET etag we cannot guard a descendant upload.
          if (revisionWinner == SyncConflictResolution.keepLocal &&
              captured.etag == null) {
            revisionWinner = null;
          }
        }
        if (isMachineRevisionPath(path) &&
            sha256.convert(bytes).toString() == await _sha256(captured.file)) {
          await _dropSettled(vault, path, unresolvedConflict);
          unresolvedConflict = null;
          verifiedRevision = true;
        }
        // The server's copy is the one already here, which says nothing about
        // a question between this device and a paired one.
        final peerQuestion =
            !config.isPeer &&
            unresolvedConflict?.peerId != null &&
            !localChanged &&
            !remoteChanged;
        if (!isMachineRevisionPath(path) && !peerQuestion) {
          final remoteHash = await _sha256(captured.file);
          final latest = (await _loadSyncState(vault)).cursors[nfcPath(path)];
          if (remoteHash == previous?.uploadedSha256 ||
              remoteHash == latest?.uploadedSha256 ||
              (previous?.remoteConfirmed == false &&
                  remoteHash == previous?.localSha256) ||
              (latest?.remoteConfirmed == false &&
                  remoteHash == latest?.localSha256) ||
              (latest?.remoteConfirmed == false &&
                  latest?.remoteEtag != null &&
                  NextcloudSync._normEtag(captured.etag) ==
                      NextcloudSync._normEtag(latest!.remoteEtag)) ||
              await vault.hasLocalRevision(path, remoteHash)) {
            await _keepDeviceText(vault, unresolvedConflict!, captured.file);
            await _dropSettled(vault, path, unresolvedConflict);
            unresolvedConflict = null;
            adoptRemoteConflict = true;
          }
        }
        // A conflict recorded before the app could settle this file, or by an
        // upload race, would wait for a choice forever: settle it now.
        final remoteBytes = await captured.file.readAsBytes();
        if (unresolvedConflict != null &&
            (_mergeAppState(local: bytes, remote: remoteBytes, path: path) !=
                    null ||
                agentRecordFromServer(
                  local: bytes,
                  remote: remoteBytes,
                  path: path,
                ))) {
          await _dropSettled(vault, path, unresolvedConflict);
          unresolvedConflict = null;
          adoptRemoteConflict = true;
        }
        // The same for a note an older build could not merge (a long page), when
        // the text both sides last agreed on is still here. A question between
        // this device and another remote is not this pass's to settle.
        if (unresolvedConflict != null &&
            unresolvedConflict.peerId ==
                (config.isPeer ? config.peerId : null) &&
            previous?.localSha256 != null) {
          final base = await _lastShared(vault, path, previous!.localSha256!);
          if (base != null &&
              await _mergeBothChanged(
                    local: bytes,
                    remote: remoteBytes,
                    path: path,
                    base: base,
                  ) !=
                  null) {
            await _dropSettled(vault, path, unresolvedConflict);
            unresolvedConflict = null;
            adoptRemoteConflict = true;
          }
        }
        // The paired device had the text here before its copy now: nobody
        // changed the page on this device, so there is nothing to choose.
        if (unresolvedConflict != null &&
            (unresolvedConflict.peerId == null ||
                unresolvedConflict.peerId == config.pendingKey) &&
            await _deviceHadText(
              path,
              hash: sha256.convert(bytes).toString(),
              before: previous?.localSha256,
              etag: captured.etag,
            )) {
          await _dropSettled(vault, path, unresolvedConflict);
          unresolvedConflict = null;
          adoptRemoteConflict = true;
        }
        // A program wrote one of the copies, and the note that says so came after
        // the question. The record goes only once the page is settled below.
        if (unresolvedConflict != null &&
            !stateRecovered &&
            unresolvedConflict.peerId == config.pendingKey &&
            await _untypedChoice(
                  vault,
                  path,
                  localHash: sha256.convert(bytes).toString(),
                  remoteHash: await _sha256(captured.file),
                  previous: previous,
                ) !=
                null) {
          settling = unresolvedConflict;
          unresolvedConflict = null;
          adoptRemoteConflict = true;
        }
        final winner = fastForwardWinner(
          local: bytes,
          remote: remoteBytes,
          path: path,
        );
        if (!verifiedRevision &&
            winner == SyncConflictResolution.keepRemote &&
            (isPristineStarterNote(
                  path,
                  utf8.decode(bytes, allowMalformed: true),
                ) ||
                (bytes.isEmpty && emptyDailyTemplate(path) != null))) {
          if (!isMachineRevisionPath(path)) {
            await _dropSettled(vault, path, unresolvedConflict);
          }
          unresolvedConflict = null;
          adoptRemoteConflict = true;
        }
      } finally {
        await captured.file.delete();
      }
    }

    final machineJob =
        path.startsWith('_system/jobs/') && path.endsWith('.json');
    final resolveJobConflict =
        machineJob &&
        localExists &&
        remoteExists &&
        (unresolvedConflict != null || (localChanged && remoteChanged));

    final restoreRevision =
        isMachineRevisionPath(path) && !localExists && remoteExists;
    if (unresolvedConflict != null && isRegenerableCachePath(path)) {
      // A conflict already recorded against a cache file would otherwise sit
      // there forever: the loop skips a conflicted path before reaching the
      // branches that know a donor is regenerable, so the record is the only
      // thing keeping it alive. Drop it and let this pass handle the path
      // normally.
      await _dropSettled(vault, path, unresolvedConflict);
      unresolvedConflict = null;
      repaired++;
    }

    // A copy that is only an older version from the server must not win over
    // the device that replaced it there.
    final byServer =
        config.isPeer &&
            !putBack &&
            !stateRecovered &&
            initialMode == null &&
            unresolvedConflict == null &&
            _groupSide == GroupSide.both &&
            !isMachineRevisionPath(path) &&
            !_tooLarge(localStat?.size) &&
            !_tooLarge(remoteFile?.length) &&
            (localExists != remoteExists ||
                localExists && (localChanged || remoteChanged))
        ? await _byServer(
            path,
            steps,
            localHash: localHash,
            remoteFile: remoteFile,
            agreed: previous,
            localChanged: localChanged,
            remoteChanged: remoteChanged,
          )
        : null;

    if (!verifiedRevision && revisionWinner != null) {
      try {
        if (revisionWinner == SyncConflictResolution.keepLocal) {
          // Upload exactly the live bytes whose ancestry was checked, guarded
          // by the etag of the remote bytes we compared.
          uploadedRemoteEtag = await _uploadStorage(
            path,
            vault.storage,
            localHash: localHash!,
            bytes: localBytes,
            remote: _RemoteFile(
              modified: remoteTime!,
              etag: revisionRemoteEtag,
            ),
          );
          action = SyncAction.upload;
          uploadedRemoteTime = DateTime.now().toUtc();
          uploaded++;
          reason = 'auto-resolved-local-extends-remote';
        } else {
          // Do not fetch again: a peer could have replaced the proven descendant.
          await _replaceLocal(
            vault.storage,
            path,
            revisionRemoteBytes!,
            replaces: localHash,
            previous: previous,
          );
          action = SyncAction.download;
          observedRemoteEtag = revisionRemoteEtag;
          downloadedHash = sha256.convert(revisionRemoteBytes).toString();
          downloaded++;
          reason = 'auto-resolved-remote-extends-local';
        }
        await _dropSettled(vault, path, unresolvedConflict);
        repaired++;
      } on _RemoteChanged {
        // Keep the evidence; the next pass must check the new remote ancestry.
        skipped++;
        reason = 'unresolved-conflict';
      }
    } else if (unresolvedConflict != null &&
        !resolveJobConflict &&
        !restoreRevision) {
      skipped++;
      reason = 'unresolved-conflict';
      // Why a revision envelope did not resolve itself, for the trace.
      if (isMachineRevisionPath(path)) {
        reason += !localExists
            ? ':no-local'
            : !remoteExists
            ? ':no-remote'
            : revisionRemoteEtag == null
            ? ':no-etag'
            : ':diverged';
      }
      // It waited for a paired device as nobody had typed here. Now there is
      // another text, so the person is asked.
      if (unresolvedConflict.waitsFor != null &&
          (!localExists ||
              await vault.receivedFrom(path, localHash!) == null)) {
        unresolvedConflict = await _askNow(vault, unresolvedConflict);
        conflicts++;
      }
      // The stored etag is frozen at record time; the sync loop skips this
      // path forever otherwise, and resolveConflict's own guard throws
      // whenever the remote moves again — permanently, since nothing here
      // ever refreshed it. Catch up the record so the guard can pass once
      // the user reviews the current remote content.
      if (unresolvedConflict.local ||
          unresolvedConflict.peerId != null &&
              unresolvedConflict.peerId != config.pendingKey ||
          // A record without a device is the server's, when there is one.
          config.isPeer &&
              unresolvedConflict.peerId == null &&
              await vault.storage.exists('.anthorum/sync_state.json')) {
        // Nothing of it came from this remote: refreshing it here would put
        // the server's copy in place of the paired device's, or the reverse.
      } else if (remoteFile != null) {
        if (NextcloudSync._normEtag(remoteFile.etag) !=
            NextcloudSync._normEtag(unresolvedConflict.remoteEtag)) {
          await _refreshConflictRemote(
            vault,
            unresolvedConflict,
            remoteFile,
            archive,
          );
        }
      } else if (unresolvedConflict.remoteExists) {
        // The remote is gone. Left as-is the record is unresolvable forever:
        // resolveConflict's guard compares remoteExists (true) against a
        // missing remote and throws on every attempt, and the refresh above
        // can never run. Rewrite it to the delete-vs-changed shape the
        // existing UI already knows how to resolve.
        await _markConflictRemoteDeleted(vault, unresolvedConflict);
      }
    } else if (verifiedRevision) {
      skipped++;
      repaired++;
      reason = 'same-content';
    } else if (byServer == _ByServer.leave) {
      // The next pass with the server removes the file.
      skipped++;
      leaveCursor = true;
      reason = 'left-to-server';
    } else if (byServer == _ByServer.takeTheirs) {
      final mine = await vault.storage.readBytes(path);
      if (sha256.convert(mine).toString() != localHash) {
        throw const SyncDeferred();
      }
      reason = 'server-replaced-mine';
      if (await _keepUntaken(vault, path, mine) == null) {
        skipped++;
        leaveCursor = true;
      } else {
        final download = await _downloadStorage(
          path,
          vault.storage,
          replaces: localHash,
          // The copy is kept already.
          previous: SyncCursor(localSha256: localHash),
          protectNonEmpty: true,
          archive: archive,
          remoteFile: remoteFile,
        );
        if (download.protected) {
          skipped++;
          leaveCursor = true;
        } else {
          action = SyncAction.download;
          observedRemoteEtag = download.etag;
          downloadedHash = download.localSha256;
          downloaded++;
        }
      }
    } else if (byServer == _ByServer.sendMine) {
      reason = 'server-replaced-theirs';
      try {
        await snapshotForUpload();
        uploadedRemoteEtag = await _uploadStorage(
          path,
          vault.storage,
          localHash: localHash!,
          remote: remoteFile,
          bytes: localBytes,
        );
        action = SyncAction.upload;
        uploadedRemoteTime = DateTime.now().toUtc();
        uploaded++;
      } on _RemoteChanged {
        skipped++;
        leaveCursor = true;
      }
    } else if (initialMode == InitialSyncMode.downloadRemote) {
      if (remoteExists) {
        action = SyncAction.download;
        final download = await _downloadStorage(
          path,
          vault.storage,
          replaces: localHash,
          previous: previous,
          protectNonEmpty: true,
          archive: archive,
          remoteFile: remoteFile,
        );
        if (download.protected) {
          throw StateError('Cloud file $path is empty; local copy kept.');
        }
        observedRemoteEtag = download.etag;
        downloadedHash = download.localSha256;
        downloaded++;
        reason = localExists ? 'initial-cloud-copy' : 'initial-download';
      } else {
        skipped++;
        reason = 'initial-local-only';
      }
    } else if (resolveJobConflict) {
      if (localHash == remoteFile.sha256) {
        skipped++;
        reason = 'same-content';
      } else if ((localStat?.modified?.millisecondsSinceEpoch ?? 0) ~/ 1000 >
          remoteTime!.millisecondsSinceEpoch ~/ 1000) {
        action = SyncAction.upload;
        await snapshotForUpload();
        uploadedRemoteEtag = await _uploadStorage(
          path,
          vault.storage,
          localHash: localHash!,
          remote: remoteFile,
          bytes: localBytes,
        );
        uploadedRemoteTime = DateTime.now().toUtc();
        uploaded++;
        reason = 'auto-resolved-job-local-newer';
      } else {
        action = SyncAction.download;
        final download = await _downloadStorage(
          path,
          vault.storage,
          replaces: localHash,
          previous: previous,
          remoteFile: remoteFile,
          archive: archive,
        );
        observedRemoteEtag = download.etag;
        downloadedHash = download.localSha256;
        downloaded++;
        reason = 'auto-resolved-job-remote-newer';
      }
      if (unresolvedConflict != null) {
        await _dropSettled(vault, path, unresolvedConflict);
      }
    } else if (localExists &&
        remoteExists &&
        (adoptRemoteConflict ||
            wrongRecord ||
            previous == null ||
            (!previous.remoteConfirmed && !listingConfirmsUpload) ||
            stateRecovered ||
            (localChanged && remoteChanged))) {
      // A producer can rewrite a coalesced envelope after the scan-time hash.
      // Compare and upload the same live snapshot, or equal bytes can conflict.
      if (isMachineRevisionPath(path)) await snapshotForUpload();
      if (remoteFile.sha256 != null && remoteFile.sha256 == localHash) {
        observedRemoteEtag = remoteFile.etag;
        skipped++;
        repaired++;
        reason = 'same-content';
      } else {
        final captured = await _captureRemote(
          path,
          archive: archive,
          remoteFile: remoteFile,
        );
        observedRemoteEtag = captured.etag;
        // Read once: the checks below each need both texts.
        Uint8List? capturedRead;
        Future<Uint8List> theirs() async =>
            capturedRead ??= await captured.file.readAsBytes();
        Uint8List? localRead = localBytes;
        Future<Uint8List> ours() async =>
            localRead ??= await vault.storage.readBytes(path);
        final remoteHash = await _sha256(captured.file);
        final latest = (await _loadSyncState(vault)).cursors[nfcPath(path)];
        // The text both sides last agreed on, when this device kept it: a line
        // or a thing in a list that one side deleted since then stays deleted.
        final base = stateRecovered
            ? null
            : await _lastShared(vault, path, previous?.localSha256);
        // A list is the same again once a thing is added and removed, so there
        // an old text does not say that the other side is behind.
        final oldIsBehind = base == null || !isMergedJsonPath(path);
        if (remoteHash == localHash) {
          await captured.file.delete();
          skipped++;
          repaired++;
          reason = 'same-content';
        } else if ((emptyDailyTemplate(path) == null ||
                ((localStat?.size ?? 0) > 0 &&
                    !isPristineStarterNote(
                      path,
                      utf8.decode(await ours(), allowMalformed: true),
                    ))) &&
            (oldIsBehind &&
                    (remoteHash == previous?.uploadedSha256 ||
                        remoteHash == latest?.uploadedSha256) ||
                (previous?.remoteConfirmed == false &&
                    remoteHash == previous?.localSha256) ||
                (latest?.remoteConfirmed == false &&
                    remoteHash == latest?.localSha256) ||
                (latest?.remoteConfirmed == false &&
                    latest?.remoteEtag != null &&
                    NextcloudSync._normEtag(captured.etag) ==
                        NextcloudSync._normEtag(latest!.remoteEtag)) ||
                oldIsBehind &&
                    await vault.hasLocalRevision(path, remoteHash))) {
          await captured.file.delete();
          action = SyncAction.upload;
          await snapshotForUpload();
          uploadedRemoteEtag = await _uploadStorage(
            path,
            vault.storage,
            localHash: localHash!,
            remote: remoteFile,
            bytes: localBytes,
          );
          uploadedRemoteTime = DateTime.now().toUtc();
          uploaded++;
          reason = 'local-newer';
        } else if (await _sameImageDifferentMetadata(
          vault,
          path,
          captured.file,
          localBytes: localBytes,
        )) {
          // Same picture, different metadata — Android hands us a GPS-redacted
          // read of a file whose bytes on disk are intact, so a geotagged photo
          // looks changed on this device forever. Treating it as a conflict is
          // wrong twice over: it can never be resolved (the next read is
          // redacted again), and "keep this device version" would upload the
          // redacted copy and destroy the coordinates on the server.
          await captured.file.delete();
          skipped++;
          reason = 'same-image-metadata-differs';
        } else if (_protectFromEmpty(path) &&
            await captured.file.length() == 0 &&
            (localStat?.size ?? 0) > 0 &&
            !isPristineStarterNote(
              path,
              utf8.decode(await ours(), allowMalformed: true),
            )) {
          await captured.file.delete();
          action = SyncAction.upload;
          await snapshotForUpload();
          uploadedRemoteEtag = await _uploadStorage(
            path,
            vault.storage,
            localHash: localHash!,
            remote: remoteFile,
            bytes: localBytes,
          );
          uploadedRemoteTime = DateTime.now().toUtc();
          uploaded++;
          repaired++;
          reason = 'remote-empty-repaired';
        } else if (isRegenerableCachePath(path)) {
          // Two devices' views of a shared cache file. Nothing here is
          // user-authored, so the remote copy wins rather than the user being
          // asked to arbitrate between two derived indexes.
          await captured.file.delete();
          action = SyncAction.download;
          final download = await _downloadStorage(
            path,
            vault.storage,
            replaces: localHash,
            previous: previous,
            protectNonEmpty: true,
            archive: archive,
            remoteFile: remoteFile,
          );
          observedRemoteEtag = download.etag;
          downloadedHash = download.localSha256;
          downloaded++;
          repaired++;
          reason = 'cache-refetched';
        } else if (config.isPeer &&
            await vault.storage.exists('.anthorum/sync_state.json') &&
            agentRecordFromServer(
              local: await ours(),
              remote: await theirs(),
              path: path,
            )) {
          // Two versions of an agent's record, and the server has the agent's
          // newest. Taking an older one from the paired device would send it
          // up over the newest, so both devices wait for the server's.
          await captured.file.delete();
          skipped++;
          leaveCursor = true;
          reason = 'agent-record-left-to-server';
        } else if ((await _deviceHadText(
                  path,
                  hash: localHash,
                  before: previous?.localSha256,
                  etag: captured.etag,
                )
                ? (SyncConflictResolution.keepRemote, 'device-had-this-text')
                : _bothChangedWinner(
                    local: await ours(),
                    remote: await theirs(),
                    path: path,
                    fromServer: !config.isPeer,
                  ))
            case (final winner, final why)?) {
          // One copy is the other plus an appended block. Keeping the longer
          // side is lossless by definition, so stopping the user for a
          // decision with one safe answer only invites the wrong one — and
          // until Phase 1 it also froze the whole vault's sync.
          await captured.file.delete();
          if (winner == SyncConflictResolution.keepRemote) {
            // The device's own later text comes instead of one it had before:
            // said in the list, as nobody was asked.
            final copy = why == 'device-had-this-text'
                ? await _keepUntaken(vault, path, await ours())
                : null;
            action = SyncAction.download;
            final download = await _downloadStorage(
              path,
              vault.storage,
              replaces: localHash,
              previous: copy == null
                  ? previous
                  : SyncCursor(localSha256: localHash),
              protectNonEmpty:
                  emptyDailyTemplate(path) == null ||
                  !isPristineStarterNote(
                    path,
                    utf8.decode(await ours(), allowMalformed: true),
                  ),
              archive: archive,
              remoteFile: remoteFile,
            );
            observedRemoteEtag = download.etag;
            downloadedHash = download.localSha256;
            downloaded++;
            reason = why ?? 'auto-resolved-remote-extends-local';
            if (copy != null) {
              await _noteSettled(
                vault,
                path,
                copy: copy,
                keptHash: downloadedHash ?? remoteHash,
                keptHere: false,
              );
            }
          } else {
            action = SyncAction.upload;
            await snapshotForUpload();
            uploadedRemoteEtag = await _uploadStorage(
              path,
              vault.storage,
              localHash: localHash!,
              remote: remoteFile,
              bytes: localBytes,
            );
            uploadedRemoteTime = DateTime.now().toUtc();
            uploaded++;
            reason = 'auto-resolved-local-extends-remote';
          }
          repaired++;
        } else if (await _mergeBothChanged(
              local: await ours(),
              remote: await theirs(),
              path: path,
              neverSynced: previous == null,
              base:
                  base ??
                  (path.endsWith('.typ') && previous?.localSha256 != null
                      ? baseBeforeRename([
                          await ours(),
                          await theirs(),
                        ], previous!.localSha256!)
                      : null),
            )
            case final merged?) {
          // Both copies gained lines (two devices adding entries to one
          // daily): keep every line of both. The merged text replaces the
          // local file and goes up guarded by the etag of the remote bytes
          // it was built from, so a third writer turns it back into a
          // conflict on the next pass instead of being overwritten.
          final mergedFromEtag = captured.etag;
          final mergedFrom = await theirs();
          await captured.file.delete();
          await _replaceLocal(
            vault.storage,
            path,
            merged,
            replaces: localHash,
            previous: previous,
          );
          localBytes = merged;
          localHash = sha256.convert(merged).toString();
          localStat = await vault.storage.stat(path) ?? localStat;
          recordedAt = DateTime.now().millisecondsSinceEpoch;
          // All of the other copy is in the text here now, also when the upload
          // fails: what is removed from now on was removed here.
          await _keepShared(
            vault,
            path,
            mergedFrom,
            after: previous?.localSha256,
          );
          try {
            uploadedRemoteEtag = await _uploadStorage(
              path,
              vault.storage,
              localHash: localHash!,
              bytes: merged,
              remote: _RemoteFile(
                modified: remoteTime ?? DateTime.now().toUtc(),
                etag: mergedFromEtag,
              ),
            );
            action = SyncAction.upload;
            uploadedRemoteTime = DateTime.now().toUtc();
            uploaded++;
            repaired++;
            reason = 'auto-merged-lines';
          } on _RemoteChanged {
            // The server moved again while merging; the merged copy is local
            // now and the next pass compares it with the newer remote. The old
            // cursor stays, or the merged text would count as sent.
            skipped++;
            leaveCursor = true;
            reason = 'auto-merged-lines-remote-moved';
          }
        } else {
          final mine = await ours();
          final other = await theirs();
          // Typed on while this pass ran: the next one compares the new text.
          if (sha256.convert(mine).toString() != localHash) {
            await captured.file.delete();
            throw const SyncDeferred();
          }
          final choice = stateRecovered || wrongRecord
              ? null
              : await _untypedChoice(
                  vault,
                  path,
                  localHash: localHash,
                  remoteHash: remoteHash,
                  previous: previous,
                );
          final takesTheirs = choice?.keep == SyncConflictResolution.keepRemote;
          final copy = choice == null
              ? null
              : await _keepUntaken(vault, path, takesTheirs ? mine : other);
          if (choice != null && copy != null) {
            final comparedEtag = captured.etag;
            await captured.file.delete();
            reason = choice.why;
            if (takesTheirs) {
              // The bytes that were compared, not a new download.
              await _replaceLocal(
                vault.storage,
                path,
                other,
                replaces: localHash,
                // The copy is kept already.
                previous: SyncCursor(localSha256: localHash),
              );
              await _rememberTaken(vault.storage, path, other);
              action = SyncAction.download;
              downloadedHash = remoteHash;
              downloaded++;
              repaired++;
            } else {
              try {
                uploadedRemoteEtag = await _uploadStorage(
                  path,
                  vault.storage,
                  localHash: localHash!,
                  bytes: mine,
                  remote: _RemoteFile(
                    modified: remoteTime ?? DateTime.now().toUtc(),
                    etag: comparedEtag ?? remoteFile.etag,
                  ),
                );
                action = SyncAction.upload;
                uploadedRemoteTime = DateTime.now().toUtc();
                uploaded++;
                repaired++;
              } on _RemoteChanged {
                // Another text by now: the next pass looks at that one.
                skipped++;
                leaveCursor = true;
                reason = '${choice.why}-remote-moved';
              }
            }
            if (!leaveCursor) {
              await _noteSettled(
                vault,
                path,
                copy: copy,
                keptHash: takesTheirs ? remoteHash : localHash!,
                keptHere: !takesTheirs,
              );
            }
          } else {
            action = SyncAction.conflict;
            // Nobody typed the text here: the paired device it came from can
            // say what became of it, so it is asked first.
            final waitsFor = config.isPeer
                ? null
                : await vault.receivedFrom(path, localHash!);
            await _storeConflict(
              vault,
              path,
              localExists: true,
              remoteExists: true,
              remoteFile: remoteFile,
              capturedRemote: captured.file,
              observedRemoteEtag: observedRemoteEtag,
              waitsFor: waitsFor,
            );
            if (waitsFor == null) {
              conflicts++;
              reason = previous == null
                  ? 'first-sync-different'
                  : 'both-changed';
            } else {
              reason = 'waits-for-device';
            }
          }
        }
        if (settling != null && action != SyncAction.conflict && !leaveCursor) {
          await _dropSettled(vault, path, settling);
        }
      }
    } else if (isMachineRevisionPath(path) && !localExists && remoteExists) {
      action = SyncAction.download;
      final download = await _downloadStorage(
        path,
        vault.storage,
        replaces: localHash,
        archive: archive,
        remoteFile: remoteFile,
      );
      observedRemoteEtag = download.etag;
      downloadedHash = download.localSha256;
      downloaded++;
      reason = 'missing-machine-revision';
    } else if (previous != null && !localExists && remoteExists) {
      if (takeRemoteAppState ||
          (remoteChanged || stateRecovered || possibleRename) &&
              (isRegenerableCachePath(path) || isAppStatePath(path))) {
        // A pruned donor racing its own republication, or an app file removed
        // here and changed elsewhere. Take the remote copy rather than asking
        // about a file nobody wrote.
        action = SyncAction.download;
        final download = await _downloadStorage(
          path,
          vault.storage,
          replaces: localHash,
          previous: previous,
          protectNonEmpty: true,
          archive: archive,
          remoteFile: remoteFile,
        );
        observedRemoteEtag = download.etag;
        downloadedHash = download.localSha256;
        downloaded++;
        repaired++;
        reason = 'cache-refetched';
      } else if (remoteChanged || stateRecovered || possibleRename) {
        action = SyncAction.conflict;
        await _storeConflict(
          vault,
          path,
          localExists: false,
          remoteExists: true,
          remoteFile: remoteFile,
        );
        conflicts++;
        reason = possibleRename
            ? 'possible-rename-kept'
            : 'local-delete-remote-edit';
      } else if (isRegenerableCachePath(path)) {
        // Never propagate. This device's copy is absent because its own prune
        // dropped a donor it could not read - not because anyone deleted
        // anything - and propagating that removed the desktop's freshly
        // published donor from the server, which is the one file the whole
        // fleet was waiting on.
        action = SyncAction.download;
        final download = await _downloadStorage(
          path,
          vault.storage,
          replaces: localHash,
          previous: previous,
          protectNonEmpty: true,
          archive: archive,
          remoteFile: remoteFile,
        );
        observedRemoteEtag = download.etag;
        downloadedHash = download.localSha256;
        downloaded++;
        repaired++;
        reason = 'cache-refetched';
      } else {
        try {
          action = SyncAction.deleteRemote;
          await _deleteRemote(path, remoteFile.etag);
          deletedRemote++;
          reason = 'local-deleted';
        } on _RemoteChanged {
          // No spuriousness rules here, deliberately, unlike the upload race
          // below. An audit flagged this branch as the sibling that never got
          // them, but the two applicable ones cannot apply: the regenerable
          // cache rule already ran above, and every content rule needs a local
          // side to compare against — this path is reached precisely because
          // the local file is gone.
          //
          // A peer edited a file while this device deleted it. That is a real
          // delete-versus-edit disagreement and the one thing a person should
          // decide.
          action = SyncAction.conflict;
          await _storeConflict(
            vault,
            path,
            localExists: false,
            remoteExists: true,
            remoteFile: remoteFile,
          );
          conflicts++;
          reason = 'remote-changed-during-delete';
        }
      }
    } else if (!localExists && !remoteExists) {
      skipped++;
      reason = 'both-missing';
      // ponytail: PROPFIND absence is not a deletion tombstone. The selected
      // Android folder is authoritative, so a missing remote is restored.
    } else if (remoteExists &&
        (!localExists || (remoteChanged && !localChanged))) {
      // A cached local listing can miss writes made by other apps (same size
      // and mtime seen), so before downloading verify the real file hasn't
      // changed locally. See the accompanying test 'a download never
      // overwrites a local file changed outside the app'.
      if (localExists &&
          previous?.localSha256 != null &&
          await vault.storage.hash(path) != previous!.localSha256) {
        final spurious = await _spuriousConflictReason(
          vault,
          path,
          await vault.storage.readBytes(path),
          remoteFile,
        );
        if (spurious != null) {
          skipped++;
          repaired++;
          reason = spurious;
        } else {
          action = SyncAction.conflict;
          await _storeConflict(
            vault,
            path,
            localExists: true,
            remoteExists: true,
            remoteFile: remoteFile,
          );
          conflicts++;
          reason = 'local-changed-outside-app';
        }
      } else {
        action = SyncAction.download;
        final download = await _downloadStorage(
          path,
          vault.storage,
          replaces: localHash,
          previous: settledByNewer ? null : previous,
          protectNonEmpty: true,
          archive: archive,
          remoteFile: remoteFile,
        );
        observedRemoteEtag = download.etag;
        downloadedHash = download.localSha256;
        if (download.protected) {
          action = SyncAction.upload;
          await snapshotForUpload();
          uploadedRemoteEtag = await _uploadStorage(
            path,
            vault.storage,
            localHash: localHash!,
            remote: remoteFile,
            bytes: localBytes,
          );
          uploadedRemoteTime = DateTime.now().toUtc();
          uploaded++;
          repaired++;
          reason = 'remote-empty-repaired';
        } else {
          downloaded++;
          reason = localExists ? 'remote-newer' : 'local-missing';
        }
      }
    } else if (allowLocalDeletes &&
        localExists &&
        !remoteExists &&
        !localChanged &&
        !stateRecovered &&
        !possibleRename &&
        previous?.remoteEtag != null &&
        previous!.remoteConfirmed) {
      // Mirror of 'local-deleted' above: the cursor proves this exact content
      // was synced with the server before (etag recorded, bytes unchanged
      // since), so a missing remote is another device's deletion. Re-uploading
      // here resurrected every vault deletion — and the PUT into the deleted
      // parent collection 404-failed the whole run (2026-08-19). Local edits
      // since the last sync still win: localChanged falls through to upload.
      action = SyncAction.deleteLocal;
      // The other device may have dropped text it never showed anyone (0.49.1
      // renaming a note with an open conflict), and then this is the last copy:
      // keep it although the server had it once. Large files are not read
      // into memory for that.
      final keepCopy = (localStat?.size ?? keptOnDelete + 1) <= keptOnDelete;
      await _replaceLocal(
        vault.storage,
        path,
        null,
        replaces: localHash,
        previous: keepCopy ? null : previous,
      );
      deletedLocal++;
      reason = 'remote-deleted';
    } else if ((localExists && !remoteExists) ||
        (localChanged && !remoteChanged)) {
      action = SyncAction.upload;
      try {
        await snapshotForUpload();
        uploadedRemoteEtag = await _uploadStorage(
          path,
          vault.storage,
          localHash: localHash!,
          remote: remoteFile,
          bytes: localBytes,
        );
        uploadedRemoteTime = DateTime.now().toUtc();
        uploaded++;
        reason = remoteExists ? 'local-newer' : 'remote-missing';
      } on _RemoteChanged {
        // The remote moved between our read and our PUT. Ask the same question
        // the both-sides-changed branch asks before assuming a disagreement:
        // very often a peer uploaded these exact bytes, or appended to them.
        final spurious = await _spuriousConflictReason(
          vault,
          path,
          localBytes ?? await vault.storage.readBytes(path),
          remoteFile,
        );
        if (spurious != null) {
          skipped++;
          repaired++;
          reason = spurious;
        } else {
          action = SyncAction.conflict;
          await _storeConflict(
            vault,
            path,
            localExists: true,
            remoteExists: true,
            remoteFile: remoteFile,
          );
          conflicts++;
          reason = 'remote-changed-during-upload';
        }
      }
    } else {
      skipped++;
      reason = 'no-change';
    }

    // Self-heal files this app uploaded before the `OC-Checksum` header case
    // fix: the server still stores the lowercase `sha256:` type, which makes
    // Nextcloud Desktop refuse to sync the file at all ("unknown checksum
    // type"). Only re-PUT paths that are otherwise fully in sync — never a
    // path that's about to conflict, download, or genuinely upload new
    // content — and send byte-identical content guarded by If-Match so a
    // concurrent remote change (412) is simply skipped; the next sync
    // retries.
    if ((reason == 'no-change' || reason == 'same-content') &&
        remoteFile != null &&
        remoteFile.sha256Lowercase &&
        localHash != null) {
      try {
        await snapshotForUpload();
        uploadedRemoteEtag = await _uploadStorage(
          path,
          vault.storage,
          localHash: localHash!,
          remote: remoteFile,
          bytes: localBytes,
        );
        uploadedRemoteTime = DateTime.now().toUtc();
        repaired++;
        reason = 'checksum-repaired';
      } on _RemoteChanged {
        // Remote moved since PROPFIND; leave state as-is and let the next
        // sync pass re-evaluate whether a repair is still needed.
      }
    }

    final wasDownloaded = action == SyncAction.download;
    // Tell the scan cache these bytes are new. Without this a downloaded note
    // whose mtime lands in the same second as the scan's listing, at the same
    // size, is indexed as unchanged — and stays that way until something else
    // moves it.
    if (wasDownloaded) {
      vault.markLocallyWritten(path);
      if (isMachineRevisionPath(path)) {
        await _dropSettled(vault, path, unresolvedConflict);
      }
    }
    final nextLocal = wasDownloaded
        ? await vault.storage.stat(path)
        : localStat;
    final nextLocalExists = action == SyncAction.deleteLocal
        ? false
        : (wasDownloaded ? nextLocal != null : localExists);
    final nextRemote = uploadedRemoteTime ?? remoteTime;
    var updateCursor = false;
    SyncCursor? cursor;
    // While a conflict waits, the old cursor stays: with a new one the text here
    // would count as sent, or as equal to the other side's.
    if (action != SyncAction.conflict &&
        !leaveCursor &&
        !reason.startsWith('unresolved-conflict')) {
      final nextRemoteExists =
          action != SyncAction.deleteRemote &&
          (remoteExists || action == SyncAction.upload);
      if (nextLocalExists && nextRemoteExists) {
        updateCursor = true;
        cursor = SyncCursor(
          remoteConfirmed: action != SyncAction.upload,
          uploadedSha256: action == SyncAction.upload
              ? localHash
              : previous?.uploadedSha256,
          // Downloads have no receipt: their hash predates the local write.
          recordedAt: wasDownloaded ? null : recordedAt,
          localMillis: nextLocal?.modified?.millisecondsSinceEpoch,
          localSize: nextLocal?.size,
          remoteMillis: nextRemote?.millisecondsSinceEpoch,
          localSha256: wasDownloaded
              ? (downloadedHash ?? await vault.storage.hash(path))
              : localHash,
          remoteEtag: NextcloudSync._normEtag(
            uploadedRemoteEtag ?? observedRemoteEtag ?? remoteFile?.etag,
          ),
        );
        await _keepSharedNow(vault, path, cursor.localSha256, previous);
      } else if (!nextLocalExists && !nextRemoteExists) {
        updateCursor = true;
      }
    }
    return _PathResult(
      decision: SyncDecision(
        path: path,
        action: action,
        reason: reason,
        leftDifferent:
            leaveCursor ||
            action == SyncAction.conflict ||
            reason == 'unresolved-conflict',
        localMillis: nextLocal?.modified?.millisecondsSinceEpoch,
        remoteMillis: nextRemote?.millisecondsSinceEpoch,
      ),
      updateCursor: updateCursor,
      cursor: cursor,
      uploaded: uploaded,
      downloaded: downloaded,
      skipped: skipped,
      conflicts: conflicts,
      repaired: repaired,
      deletedRemote: deletedRemote,
      deletedLocal: deletedLocal,
      sameContent: downloadedHash != null && downloadedHash == localHash,
      observedEtag: observedRemoteEtag,
    );
  }

  String get _listsWith => _remoteKey.substring(0, 16);

  /// The text of [path] that both sides had when sync knew of [hash].
  Future<List<int>?> _lastShared(
    Vault vault,
    String path,
    String? hash,
  ) async => isMergedJsonPath(path)
      ? await vault.sharedList(path, hash, remote: _listsWith)
      : hash == null
      ? null
      : await vault.localRevisionBytes(path, hash);

  /// Keeps [text] of a list the app merges: both sides have all that is in it.
  /// Reports of computers that help change every minute and have one writer.
  Future<void> _keepShared(
    Vault vault,
    String path,
    List<int> text, {
    required String? after,
  }) async {
    if (!isMergedJsonPath(path) ||
        path.startsWith('_system/workers/') ||
        text.length > Vault.syncedTextLimit) {
      return;
    }
    await vault.rememberSharedList(
      path,
      text,
      remote: _listsWith,
      after: after,
    );
  }

  /// [_keepShared] with the text on the disk, when that still is [hash].
  Future<void> _keepSharedNow(
    Vault vault,
    String path,
    String? hash,
    SyncCursor? previous,
  ) async {
    if (!isMergedJsonPath(path) ||
        hash == previous?.localSha256 &&
            await vault.knowsSharedList(path, _listsWith)) {
      return;
    }
    final text = await vault.storage.readBytes(path);
    // Changed meanwhile: that one is not shared yet.
    if (sha256.convert(text).toString() != hash) return;
    await _keepShared(vault, path, text, after: previous?.localSha256);
  }

  /// Null to decide as without a server. [localChanged] and [remoteChanged]
  /// compare with [agreed], what the two devices held after their last pass.
  Future<_ByServer?> _byServer(
    String path,
    List<ServerStep> steps, {
    required String? localHash,
    required _RemoteFile? remoteFile,
    required SyncCursor? agreed,
    required bool localChanged,
    required bool remoteChanged,
  }) async {
    // The steps are the newest few hundred, so a first pass with a whole vault
    // asks about no more files than that.
    final mine = standing(steps, path);
    if (mine == null) return null;
    final oneMissing = localHash == null || remoteFile == null;
    // Another text than the server's was typed or put here since.
    final version = mine.to != null && mine.hash == localHash
        ? '${mine.to} $localHash'
        : null;
    // Only my own version can be an older one then: nothing to ask.
    if (version == null &&
        localHash != null &&
        (remoteFile == null || localChanged)) {
      return null;
    }
    final answer = await _askServerStep(
      path,
      mine: version,
      listed: remoteFile,
    );
    if (answer == null) return null;
    final theirsIsOld =
        answer.theirs != null && replaced(steps, path, answer.theirs!);
    if (oneMissing) {
      // One device deleted the server's version that the other still has. The
      // two never agreed on it, so nothing else here says that it is a
      // deletion and not a new file; the server pass carries it on.
      final deleted =
          (agreed == null ||
              (localHash == null ? remoteChanged : localChanged)) &&
          (localHash == null
              ? mine.to != null && mine.to == answer.theirs
              : answer.deletedMine);
      return deleted || (localHash == null ? theirsIsOld : answer.replacedMine)
          ? _ByServer.leave
          : null;
    }
    if (answer.hash == localHash) return null;
    // The paired device's etag also changes when the same text is written
    // again: only the text says whether it changed.
    final theirsChanged =
        remoteChanged &&
        (answer.hash == null || answer.hash != agreed?.localSha256);
    if (localChanged == theirsChanged) return null;
    if (localChanged) {
      return answer.replacedMine ? _ByServer.takeTheirs : null;
    }
    return theirsIsOld ? _ByServer.sendMine : null;
  }

  Future<_RenameDetection> _detectRenames(
    Vault vault,
    Map<String, VaultStorageEntry> local,
    Map<String, _RemoteFile> remote,
    Map<String, SyncCursor> state,
    void Function(String stage, String? path) progress, {
    required String? rootEtag,
    required Set<String> conflicted,
    required void Function(String path, {required bool incoming}) onRenamed,
  }) async {
    if (state.isEmpty) {
      return const _RenameDetection(
        decisions: [],
        protectedLocalDeletions: <String>{},
      );
    }
    final decisions = <SyncDecision>[];
    final protectedLocalDeletions = <String>{};

    final missingLocal = state.entries.where((entry) {
      final oldRemote = remote[entry.key];
      return entry.value.localSha256 != null &&
          // Its two texts differ, whatever an older version recorded: moving
          // the other side's file here would pass it off as this one.
          !conflicted.contains(entry.key) &&
          !local.containsKey(entry.key) &&
          oldRemote != null &&
          entry.value.remoteEtag != null &&
          oldRemote.etag != null &&
          NextcloudSync._normEtag(entry.value.remoteEtag) ==
              NextcloudSync._normEtag(oldRemote.etag);
    }).toList();
    final localOnly = local.entries
        .where(
          (entry) =>
              !state.containsKey(entry.key) && !remote.containsKey(entry.key),
        )
        .toList();
    final oldLocalByHash = <String, List<MapEntry<String, SyncCursor>>>{};
    for (final entry in missingLocal) {
      oldLocalByHash.putIfAbsent(entry.value.localSha256!, () => []).add(entry);
    }
    final newLocalByHash =
        <String, List<MapEntry<String, VaultStorageEntry>>>{};
    for (final entry in localOnly) {
      final possible = missingLocal.any(
        (old) =>
            old.value.localSize == null ||
            entry.value.size == null ||
            old.value.localSize == entry.value.size,
      );
      if (!possible) continue;
      final hash = await vault.storage.hash(entry.value.path);
      newLocalByHash.putIfAbsent(hash, () => []).add(entry);
    }
    // Asked now, not at the start: the app goes on while a sync runs.
    final taken = {
      for (final path in vault.pendingSyncWritesFor(config.pendingKey))
        nfcPath(path),
    };
    for (final group in oldLocalByHash.entries) {
      final oldMatches = group.value;
      final newMatches = newLocalByHash[group.key] ?? const [];
      if (oldMatches.length != 1 || newMatches.length != 1) {
        for (final old in oldMatches) {
          // The app itself took the page away: renamed or joined, and what it
          // held is in the page that is new.
          if (taken.contains(nfcPath(old.key))) continue;
          if (localOnly.any((entry) {
            final path = nfcPath(entry.key);
            return !path.startsWith('_system/') &&
                p.dirname(path) == p.dirname(nfcPath(old.key));
          })) {
            protectedLocalDeletions.add(old.key);
          }
        }
        continue;
      }
      final old = oldMatches.single;
      final replacement = newMatches.single;
      if (nfcPath(old.key) == nfcPath(replacement.key)) {
        state.remove(old.key);
        state[nfcPath(replacement.key)] = old.value;
        continue;
      }
      progress('detect-renames', '${old.key} → ${replacement.key}');
      final moved = await _moveRemote(
        old.key,
        replacement.key,
        remote[old.key]!,
      );
      final stat = replacement.value;
      state.remove(old.key);
      state[replacement.key] = SyncCursor(
        // No recordedAt: the stat is from the scan, so the next index pass re-reads once.
        localMillis: stat.modified?.millisecondsSinceEpoch,
        localSize: stat.size,
        remoteMillis: moved.modified.millisecondsSinceEpoch,
        localSha256: group.key,
        uploadedSha256: old.value.uploadedSha256,
        remoteEtag: NextcloudSync._normEtag(moved.etag),
      );
      remote.remove(old.key);
      remote[replacement.key] = moved;
      onRenamed(replacement.key, incoming: false);
      await _saveSyncState(vault, state, rootEtag: rootEtag);
      decisions.add(
        SyncDecision(
          path: replacement.key,
          action: SyncAction.rename,
          reason: 'local-rename',
          localMillis: stat.modified?.millisecondsSinceEpoch,
          remoteMillis: moved.modified.millisecondsSinceEpoch,
        ),
      );
    }

    final missingRemote = state.entries
        .where(
          (entry) =>
              entry.value.localSha256 != null &&
              !conflicted.contains(entry.key) &&
              !remote.containsKey(entry.key),
        )
        .toList();
    final remoteNew = remote.entries
        .where((entry) => !state.containsKey(entry.key))
        .toList();
    final oldRemoteByHash = <String, List<MapEntry<String, SyncCursor>>>{};
    for (final entry in missingRemote) {
      oldRemoteByHash
          .putIfAbsent(entry.value.localSha256!, () => [])
          .add(entry);
    }
    final captured = <String, ({String hash, File? file})>{};
    try {
      for (final entry in remoteNew) {
        final possible = missingRemote.any(
          (old) =>
              old.value.localSize == null ||
              entry.value.length == null ||
              old.value.localSize == entry.value.length,
        );
        if (!possible) continue;
        if (entry.value.sha256 == null && _tooLarge(entry.value.length)) {
          continue;
        }
        if (entry.value.sha256 != null) {
          captured[entry.key] = (hash: entry.value.sha256!, file: null);
        } else {
          progress('detect-renames', entry.key);
          final download = await _captureRemote(entry.key);
          captured[entry.key] = (
            hash: await _sha256(download.file),
            file: download.file,
          );
        }
      }
      final newRemoteByHash = <String, List<String>>{};
      for (final entry in captured.entries) {
        newRemoteByHash.putIfAbsent(entry.value.hash, () => []).add(entry.key);
      }
      for (final group in oldRemoteByHash.entries) {
        final oldMatches = group.value;
        final newMatches = newRemoteByHash[group.key] ?? const [];
        if (oldMatches.length != 1 || newMatches.length != 1) continue;
        final old = oldMatches.single;
        final replacement = newMatches.single;
        // APFS aliases these spellings: never write then delete the same file.
        if (nfcPath(old.key) == nfcPath(replacement)) {
          state.remove(old.key);
          state[nfcPath(replacement)] = old.value;
          continue;
        }
        final oldStat = local[old.key];
        final replacementStat = local[replacement];
        if (oldStat == null && replacementStat == null) continue;
        if (oldStat != null &&
            await _localHash(vault.storage, oldStat.path, oldStat, old.value) !=
                group.key) {
          continue;
        }
        if (replacementStat != null &&
            await vault.storage.hash(replacementStat.path) != group.key) {
          continue;
        }
        progress('detect-renames', '${old.key} → $replacement');
        _requireLocalReplacementAllowed(old.key);
        _requireLocalReplacementAllowed(replacement);
        if (replacementStat == null) {
          final source = captured[replacement]!.file;
          final bytes = source == null
              ? await vault.storage.readBytes(oldStat!.path)
              : await source.readAsBytes();
          await _replaceLocal(
            vault.storage,
            replacement,
            bytes,
            replaces: null,
          );
          await inWriteTurn(vault.storage, replacement, () async {
            if (await vault.storage.hash(replacement) == group.key) return;
            await _snapshotBeforeReplacement(vault.storage, replacement);
            await vault.storage.delete(replacement);
            throw StateError('Local rename verification failed: $replacement');
          });
        }
        if (oldStat != null) {
          await _replaceLocal(
            vault.storage,
            oldStat.path,
            null,
            replaces: group.key,
            previous: old.value,
          );
        }
        final nextStat = await vault.storage.stat(
          replacementStat?.path ?? replacement,
        );
        if (nextStat == null) {
          throw StateError('Local rename did not create $replacement');
        }
        final remoteFile = remote[replacement]!;
        local.remove(old.key);
        local[replacement] = nextStat;
        onRenamed(replacement, incoming: true);
        state.remove(old.key);
        state[replacement] = SyncCursor(
          localMillis: nextStat.modified?.millisecondsSinceEpoch,
          localSize: nextStat.size,
          remoteMillis: remoteFile.modified.millisecondsSinceEpoch,
          localSha256: group.key,
          uploadedSha256: old.value.uploadedSha256,
          remoteEtag: NextcloudSync._normEtag(remoteFile.etag),
        );
        await _saveSyncState(vault, state, rootEtag: rootEtag);
        decisions.add(
          SyncDecision(
            path: replacement,
            action: SyncAction.rename,
            reason: 'remote-rename',
            localMillis: nextStat.modified?.millisecondsSinceEpoch,
            remoteMillis: remoteFile.modified.millisecondsSinceEpoch,
          ),
        );
      }
    } finally {
      for (final value in captured.values) {
        final file = value.file;
        if (file != null && await file.exists()) await file.delete();
      }
    }
    return _RenameDetection(
      decisions: decisions,
      protectedLocalDeletions: protectedLocalDeletions,
    );
  }

  /// Reuses the cursor's hash when mtime+size are unchanged, so steady-state
  /// syncs stop re-reading every file (a full SAF round-trip per file on
  /// Android). Missing mtime/size falls back to hashing.
  Future<String> _localHash(
    VaultStorage storage,
    String path,
    VaultStorageEntry stat,
    SyncCursor? prev,
  ) async {
    final millis = stat.modified?.millisecondsSinceEpoch;
    if (prev?.localSha256 != null &&
        millis != null &&
        millis == prev!.localMillis &&
        prev.recordedAt != null &&
        prev.recordedAt! - millis >= 2000 &&
        stat.size != null &&
        stat.size == prev.localSize) {
      return prev.localSha256!;
    }
    return storage.hash(path);
  }

  /// Whether local and remote are the same photo differing only in metadata.
  ///
  /// Android redacts GPS EXIF from images read out of shared storage, and the
  /// app cannot opt out: the redaction is decided from the identity of the
  /// DocumentsProvider serving the read, not ours, so `ACCESS_MEDIA_LOCATION`
  /// never reaches it. The file on disk keeps its coordinates; every read we do
  /// has them zeroed.
  ///
  /// Confirmed on a real device — the on-disk bytes and the server's bytes had
  /// the same SHA-256, and only the app's read differed. Without this check
  /// those photos conflict on every sync forever.
  ///
  /// Bounded on size: this reads both sides into memory, and it is only ever
  /// reached for a file whose length already matches on both sides.
  Future<bool> _sameImageDifferentMetadata(
    Vault vault,
    String path,
    File capturedRemote, {
    List<int>? localBytes,
  }) async {
    const jpeg = {'.jpg', '.jpeg'};
    final dot = path.lastIndexOf('.');
    if (dot < 0 || !jpeg.contains(path.substring(dot).toLowerCase())) {
      return false;
    }
    const limit = 32 * 1024 * 1024;
    try {
      if (await capturedRemote.length() > limit) return false;
      final local = localBytes ?? await vault.storage.readBytes(path);
      if (local.length != await capturedRemote.length()) return false;
      return sameJpegIgnoringMetadata(
        local,
        await capturedRemote.readAsBytes(),
      );
    } catch (_) {
      // Unreadable either side: no opinion, fall through to the normal
      // comparison rather than guessing the files match.
      return false;
    }
  }
}

/// A copy both sides changed where one side is safe to keep without asking:
/// an append-only edit ([fastForwardWinner]), or an agent's record: the
/// server's copy, or the newer one between two devices that have no server
/// ([agentRecordFromServer], [newerAgentRecord]). The second value names the
/// agent rule for the trace.
(SyncConflictResolution, String?)? _bothChangedWinner({
  required List<int> local,
  required List<int> remote,
  required String path,
  required bool fromServer,
}) {
  final winner = fastForwardWinner(local: local, remote: remote, path: path);
  if (winner != null) return (winner, null);
  if (agentRecordFromServer(local: local, remote: remote, path: path)) {
    return (
      fromServer
          ? SyncConflictResolution.keepRemote
          : newerAgentRecord(local: local, remote: remote),
      'auto-resolved-agent-record',
    );
  }
  return null;
}

/// A copy both sides changed, merged where the file type has a safe rule:
/// notes that only gained lines, and the files the app itself keeps
/// ([_mergeAppState]). [neverSynced]: the two sides never held the same text. A
/// page that came by download has no [base] either, but it is one page.
Future<Uint8List?> _mergeBothChanged({
  required List<int> local,
  required List<int> remote,
  required String path,
  List<int>? base,
  bool neverSynced = false,
}) async {
  final sides = (
    local: local,
    remote: remote,
    path: path,
    base: base,
    neverSynced: neverSynced,
  );
  // Comparing long notes line by line is felt as a stutter while typing; for a
  // short one the other isolate costs more than the work.
  return local.length + remote.length < 64 * 1024
      ? _mergeSides(sides)
      : compute(_mergeSides, sides);
}

Uint8List? _mergeSides(
  ({
    List<int> local,
    List<int> remote,
    String path,
    List<int>? base,
    bool neverSynced,
  })
  sides,
) =>
    // Before the lines: two lists joined by line are no JSON any more.
    (sides.path == groupSpacePath || sides.path == groupRolesPath
        ? mergeGroupRecords(sides.local, sides.remote)
        : null) ??
    mergeAddedLines(
      local: sides.local,
      remote: sides.remote,
      path: sides.path,
      base: sides.base,
    ) ??
    (sides.neverSynced
        ? joinDayPages(
            local: sides.local,
            remote: sides.remote,
            path: sides.path,
          )
        : null) ??
    _mergeAppState(
      local: sides.local,
      remote: sides.remote,
      path: sides.path,
      base: sides.base,
    );

/// The app's own files in `_system/`: settings merge key by key, logs keep the
/// rows of both, a status report keeps the newer copy. Nobody wrote these by
/// hand, so nobody is asked to choose between two copies.
Uint8List? _mergeAppState({
  required List<int> local,
  required List<int> remote,
  required String path,
  List<int>? base,
}) =>
    mergeSettingsJson(local: local, remote: remote, path: path, base: base) ??
    mergeJsonLines(local: local, remote: remote, path: path) ??
    newerReport(local: local, remote: remote, path: path);
