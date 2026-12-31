part of '../nextcloud_sync.dart';

extension _SyncConflicts on NextcloudSync {
  void _requireLocalReplacementAllowed(String path) {
    if (canReplaceLocal?.call(path) == false) {
      throw const SyncDeferred();
    }
  }

  /// Writes [bytes] over the file this pass compared, or deletes it when they
  /// are null. [replaces] is the hash of what the pass saw there, null when
  /// there was no file: text saved since then stays, and the next pass looks
  /// at it again.
  Future<void> _replaceLocal(
    VaultStorage storage,
    String path,
    List<int>? bytes, {
    required String? replaces,
    SyncCursor? previous,
  }) => inWriteTurn(storage, path, () async {
    _requireLocalReplacementAllowed(path);
    // The app writes its own files all the time; they have no text to lose.
    if (!isMachineRevisionPath(path) && !path.startsWith('_system/')) {
      final now = await storage.exists(path) ? await storage.hash(path) : null;
      if (now != replaces) {
        // A cursor can hold this version's time and size: hash it next time.
        _recordLocalContentChange(path);
        throw const SyncDeferred();
      }
    }
    await _snapshotBeforeReplacement(storage, path, previous: previous);
    if (bytes == null) {
      await storage.delete(path);
    } else {
      await storage.writeBytes(path, bytes);
    }
    _recordLocalContentChange(path);
  });

  /// Keeps this device's copy of [path] in Older versions. The app's own files
  /// in `_system/` only when a person was [asked] and chose the other copy.
  Future<void> _snapshotBeforeReplacement(
    VaultStorage storage,
    String path, {
    SyncCursor? previous,
    bool asked = false,
  }) async {
    _requireLocalReplacementAllowed(path);
    if (isMachineRevisionPath(path) ||
        !asked && path.startsWith('_system/') ||
        !await storage.exists(path)) {
      return;
    }
    final bytes = await storage.readBytes(path);
    final hash = sha256.convert(bytes).toString();
    if (previous?.remoteConfirmed == true && hash == previous?.localSha256) {
      if (await storage.hash(path) != hash) throw const SyncDeferred();
      _requireLocalReplacementAllowed(path);
      return;
    }
    final stamp = DateTime.now().microsecondsSinceEpoch;
    await storage.writeBytes('.anthorum/undo/sync-$stamp/$path', bytes);
    if (await storage.hash(path) != hash) {
      throw const SyncDeferred();
    }
    _requireLocalReplacementAllowed(path);
  }

  Future<void> _pruneSyncSnapshots(VaultStorage storage) async {
    final cutoff = DateTime.now()
        .subtract(const Duration(days: 30))
        .microsecondsSinceEpoch;
    // listNow: on a SAF vault the queued listing waited ~8 s behind the
    // startup scan, holding up even a no-change sync (A24).
    for (final entry in await storage.listNow(path: '.anthorum/undo')) {
      final name = entry.path.split('/').last;
      if (!entry.isDirectory || !name.startsWith('sync-')) continue;
      final stamp = int.tryParse(name.substring(5));
      if (stamp != null && stamp < cutoff) await storage.delete(entry.path);
    }
    // Texts of a conflict whose record is gone: the app was closed in between.
    final kept = await storage.listNow(path: '.anthorum/conflicts');
    final records = {for (final entry in kept) entry.path};
    for (final entry in kept) {
      final modified = entry.modified?.microsecondsSinceEpoch;
      if ((entry.path.endsWith('.local') || entry.path.endsWith('.remote')) &&
          modified != null &&
          modified < cutoff &&
          !records.contains(p.setExtension(entry.path, '.json'))) {
        await storage.delete(entry.path);
      }
    }
  }

  Future<({File file, String? etag})> _captureRemote(
    String path, {
    RemoteArchiveSnapshot? archive,
    _RemoteFile? remoteFile,
  }) async {
    final file = await _privateTempFile();
    if (archive != null && archive.contains(path)) {
      final (bytes, _) = await archive.readHashed(path);
      await file.writeAsBytes(bytes, flush: true);
      return (file: file, etag: remoteFile?.etag);
    }
    final _DownloadResult result;
    try {
      result = await _download(path, file);
    } catch (_) {
      // Do not leave a remote note copy behind in the OS temp directory.
      if (await file.exists()) await file.delete();
      rethrow;
    }
    if (remoteFile?.sha256 != null &&
        await _sha256(file) != remoteFile!.sha256) {
      await file.delete();
      throw HttpException('GET $path checksum mismatch');
    }
    return (file: file, etag: result.etag);
  }

  /// Removes the records of [path] that this pass settled. A text of another
  /// program found since the pass read [known] is not among them.
  Future<void> _dropSettled(Vault vault, String path, SyncConflict? known) =>
      _serializeConflictWrite(
        () => _discardConflictsForPath(
          vault,
          path,
          keepFound: true,
          known: known,
        ),
      );

  Future<void> _storeConflict(
    Vault vault,
    String path, {
    required bool localExists,
    required bool remoteExists,
    _RemoteFile? remoteFile,
    File? capturedRemote,
    String? observedRemoteEtag,
    String? waitsFor,
  }) => _serializeConflictWrite(
    () => _storeConflictUnlocked(
      vault,
      path,
      localExists: localExists,
      remoteExists: remoteExists,
      remoteFile: remoteFile,
      capturedRemote: capturedRemote,
      observedRemoteEtag: observedRemoteEtag,
      waitsFor: waitsFor,
    ),
  );

  Future<void> _storeConflictUnlocked(
    Vault vault,
    String path, {
    required bool localExists,
    required bool remoteExists,
    _RemoteFile? remoteFile,
    File? capturedRemote,
    String? observedRemoteEtag,
    String? waitsFor,
  }) async {
    // Another program's text was found while this pass ran. That question is
    // the first: its record can hold the only copy, and the page rests until it
    // is answered. The next sync after that asks about this difference.
    if ((await loadSyncConflicts(vault)).any(
      (conflict) => conflict.local && nfcPath(conflict.path) == nfcPath(path),
    )) {
      if (capturedRemote != null && await capturedRemote.exists()) {
        await capturedRemote.delete();
      }
      return;
    }
    final id = sha256
        .convert(utf8.encode('$path:${DateTime.now().microsecondsSinceEpoch}'))
        .toString()
        .substring(0, 20);
    final base = '.anthorum/conflicts/$id';
    if (localExists) {
      await vault.storage.writeBytes(
        '$base.local',
        await vault.storage.readBytes(path),
      );
    }
    File? temporary = capturedRemote;
    if (remoteExists && temporary == null) {
      final captured = await _captureRemote(path);
      temporary = captured.file;
      observedRemoteEtag ??= captured.etag;
    }
    try {
      if (temporary != null) {
        await vault.storage.writeBytes(
          '$base.remote',
          await temporary.readAsBytes(),
        );
      }
    } finally {
      if (temporary != null && await temporary.exists()) {
        await temporary.delete();
      }
    }
    final localStat = localExists ? await vault.storage.stat(path) : null;
    await vault.storage.writeText(
      '$base.json',
      jsonEncode({
        'id': id,
        'path': path,
        if (config.isPeer) 'peerId': config.peerId,
        'waitsFor': ?waitsFor,
        'createdAt': DateTime.now().toUtc().toIso8601String(),
        'localExists': localExists,
        'remoteExists': remoteExists,
        'localModified': localStat?.modified?.millisecondsSinceEpoch,
        'remoteModified': remoteFile?.modified.millisecondsSinceEpoch,
        'remoteEtag': NextcloudSync._normEtag(
          observedRemoteEtag ?? remoteFile?.etag,
        ),
        if (localExists) 'localSnapshot': '$base.local',
        if (remoteExists) 'remoteSnapshot': '$base.remote',
      }),
    );
    // Only now: a full disk or a stop above must not leave the path with
    // neither the old record nor the new one.
    await _discardConflictsForPath(vault, path, except: id);
  }

  /// Re-captures the current remote content into an existing unresolved
  /// conflict's snapshot and rewrites its JSON with the fresh etag/modified
  /// time. Keeps the guard in [resolveConflict] honest — that guard still
  /// protects the tiny window between this refresh and the user's decision,
  /// it just no longer freezes on an etag that can never be seen again.
  Future<void> _refreshConflictRemote(
    Vault vault,
    SyncConflict conflict,
    _RemoteFile remoteFile,
    RemoteArchiveSnapshot? archive,
  ) async {
    final captured = await _captureRemote(
      conflict.path,
      archive: archive,
      remoteFile: remoteFile,
    );
    final base = conflict.recordPath.substring(
      0,
      conflict.recordPath.length - '.json'.length,
    );
    try {
      await vault.storage.writeBytes(
        '$base.remote',
        await captured.file.readAsBytes(),
      );
    } finally {
      if (await captured.file.exists()) await captured.file.delete();
    }
    await vault.storage.writeText(
      conflict.recordPath,
      jsonEncode({
        'id': conflict.id,
        'path': conflict.path,
        if (config.isPeer) 'peerId': config.peerId,
        'waitsFor': ?conflict.waitsFor,
        'createdAt': conflict.createdAt.toUtc().toIso8601String(),
        'localExists': conflict.localExists,
        'remoteExists': true,
        'localModified': conflict.localModified?.millisecondsSinceEpoch,
        'remoteModified': remoteFile.modified.millisecondsSinceEpoch,
        'remoteEtag': NextcloudSync._normEtag(captured.etag ?? remoteFile.etag),
        if (conflict.localSnapshot != null)
          'localSnapshot': conflict.localSnapshot,
        'remoteSnapshot': '$base.remote',
      }),
    );
  }

  /// Turns a record that waited for a paired device into a question.
  Future<SyncConflict> _askNow(Vault vault, SyncConflict conflict) =>
      _serializeConflictWrite(() async {
        final json =
            (jsonDecode(await vault.storage.readText(conflict.recordPath))
                    as Map)
                .cast<String, Object?>()
              ..remove('waitsFor');
        await vault.storage.writeText(conflict.recordPath, jsonEncode(json));
        return conflictFromRecordJson(json, conflict.recordPath);
      });

  /// Whether a divergence about to be recorded is not really a disagreement.
  ///
  /// The both-sides-changed branch has grown six of these rules; the branches
  /// that record an ETag race had none, and those are the ones *most* likely to
  /// be spurious — the remote moved between our read and our write, which very
  /// often means a peer uploaded the same bytes or appended to them. They went
  /// straight to a record the user had to arbitrate.
  ///
  /// Returns the trace reason when the conflict can be resolved without asking,
  /// or null when it is a genuine two-sided edit. Costs one GET on the race
  /// path, which is rare and cheaper than a record nobody can act on.
  Future<String?> _spuriousConflictReason(
    Vault vault,
    String path,
    List<int> localBytes,
    _RemoteFile? remoteFile,
  ) async {
    final revision = isMachineRevisionPath(path);
    File? captured;
    try {
      // A 412 can mean a peer created the envelope after our listing, or
      // replaced its checksum. Compare the current GET, not stale metadata.
      captured = (await _captureRemote(
        path,
        remoteFile: revision ? null : remoteFile,
      )).file;
      final remoteBytes = await captured.readAsBytes();
      if (listEquals(localBytes, remoteBytes)) return 'same-content';
      final winner = fastForwardWinner(
        local: localBytes,
        remote: remoteBytes,
        path: path,
      );
      if (winner == SyncConflictResolution.keepLocal) {
        return 'auto-resolved-local-extends-remote';
      }
      if (winner == SyncConflictResolution.keepRemote) {
        return 'auto-resolved-remote-extends-local';
      }
      return null;
    } catch (_) {
      // Could not read the remote to compare: fall through to recording a
      // conflict, which is the conservative answer.
      return null;
    } finally {
      if (captured != null && await captured.exists()) await captured.delete();
    }
  }

  /// The remote snapshot bytes a conflict record currently points at — what
  /// the user was shown in the dialog. Null when there is no snapshot.
  ///
  /// Must be read *before* [_refreshConflictRemote], which overwrites the
  /// snapshot in place.
  Future<List<int>?> _conflictRemoteBytes(
    Vault vault,
    SyncConflict conflict,
  ) async {
    final path = conflict.remoteSnapshot;
    if (path == null) return null;
    try {
      if (!await vault.storage.exists(path)) return null;
      return await vault.storage.readBytes(path);
    } catch (_) {
      return null;
    }
  }

  /// Re-reads one conflict record from disk after it has been rewritten, so the
  /// in-memory copy stops carrying the etag the refresh just replaced.
  ///
  /// Reads the record file directly rather than going through
  /// [loadSyncConflicts], which self-heals: it deletes any record whose two
  /// snapshots match byte-for-byte. Mid-resolve that was a live hazard, because
  /// the refresh above has just overwritten the remote snapshot — so a remote
  /// that converged on the *frozen* local snapshot deleted the record under us.
  /// The local snapshot is frozen at record time and is not the live file, so
  /// the user could be left with neither side applied, no cursor written, and
  /// "Conflict resolved" on screen.
  Future<SyncConflict?> _readConflictRecord(
    Vault vault,
    SyncConflict conflict,
  ) async {
    // Only a record that is gone answers null: one that can't be read would
    // count as settled, while the choice was never carried out.
    if (!await vault.storage.exists(conflict.recordPath)) return null;
    final json =
        (jsonDecode(await vault.storage.readText(conflict.recordPath)) as Map)
            .cast<String, Object?>();
    return conflictFromRecordJson(json, conflict.recordPath);
  }

  /// The remote's copy that [conflict] holds, when [remoteFile] is still that
  /// one: a question that waits for days is not downloaded at every sync. Null
  /// when it has to be fetched. A revision always is, as its upload needs the
  /// version of the answer itself.
  Future<({File file, String? etag})?> _keptRemote(
    Vault vault,
    SyncConflict conflict,
    _RemoteFile remoteFile,
  ) async {
    final etag = NextcloudSync._normEtag(remoteFile.etag);
    if (etag == null ||
        etag != NextcloudSync._normEtag(conflict.remoteEtag) ||
        _conflictFromElsewhere(conflict) ||
        !conflict.remoteExists ||
        isMachineRevisionPath(conflict.path)) {
      return null;
    }
    final bytes = await _conflictRemoteBytes(vault, conflict);
    if (bytes == null) return null;
    final expected = remoteFile.sha256;
    if (expected != null && await sha256Of(bytes) != expected) return null;
    final file = await _privateTempFile();
    await file.writeAsBytes(bytes, flush: true);
    return (file: file, etag: remoteFile.etag);
  }

  /// Whether a paired device, not the remote in use, recorded [conflict].
  bool _conflictFromElsewhere(SyncConflict conflict) =>
      conflict.peerId != null && conflict.peerId != config.pendingKey;

  /// Keeps the paired device's text of [conflict] in Older versions before a sync
  /// with this remote ends the question. The device asks again when it is back,
  /// but until then this is the only copy here.
  Future<void> _keepDeviceText(
    Vault vault,
    SyncConflict conflict,
    File captured,
  ) async {
    if (!_conflictFromElsewhere(conflict) ||
        conflict.path.startsWith('_system/') ||
        isMachineRevisionPath(conflict.path)) {
      return;
    }
    final bytes = await _conflictRemoteBytes(vault, conflict);
    // The device's text reached this remote: it is not lost with the question.
    if (bytes != null && !listEquals(bytes, await captured.readAsBytes())) {
      await keepSyncVersion(vault.storage, conflict.path, bytes);
    }
  }

  /// Whether this remote's copy of a paired device's conflict is a text that was
  /// not among the two sides shown: neither the device's nor this one's, as it
  /// is now or as it was when the conflict was recorded.
  Future<bool> _isThirdText(
    Vault vault,
    SyncConflict conflict,
    _RemoteFile remoteFile,
    List<int>? shownRemote,
  ) async {
    final captured = await _captureRemote(
      conflict.path,
      remoteFile: remoteFile,
    );
    final List<int> bytes;
    try {
      bytes = await captured.file.readAsBytes();
    } finally {
      if (await captured.file.exists()) await captured.file.delete();
    }
    if (listEquals(bytes, shownRemote)) return false;
    for (final side in [conflict.path, ?conflict.localSnapshot]) {
      if (await vault.storage.exists(side) &&
          listEquals(bytes, await vault.storage.readBytes(side))) {
        return false;
      }
    }
    return true;
  }

  /// Whether the live remote disagrees with what the record was written from.
  /// A record from another remote does whenever this one has the file: its etag
  /// says nothing here. Without the file there is no third text to show.
  bool _conflictRemoteMoved(SyncConflict conflict, _RemoteFile? current) =>
      _conflictFromElsewhere(conflict)
      ? current != null
      : conflict.remoteExists != (current != null) ||
            conflict.remoteEtag != null &&
                NextcloudSync._normEtag(current?.etag) !=
                    NextcloudSync._normEtag(conflict.remoteEtag);

  /// Rewrites an unresolved conflict to the "Nextcloud deleted it" shape after
  /// the remote really did disappear.
  ///
  /// Without this such a record can never be resolved. `resolveConflict`
  /// compares the record's `remoteExists: true` against a remote that is now
  /// absent and throws `Nextcloud changed again` on every attempt, while
  /// [_refreshConflictRemote] — the only thing that could correct the record —
  /// is reached only when the remote file exists. Proven on the A24 with
  /// `articles/coqui.ai - Site not found GitHub Pages.typ`, recorded at 17:00
  /// and deleted server-side afterwards: it gated auto-sync indefinitely and
  /// the only escape was deleting the record by hand over adb.
  ///
  /// The remote snapshot is kept as evidence — it is the last known content of
  /// a file that no longer exists on the server — but it is deliberately NOT
  /// shown as a choice. "Keep Nextcloud's version" of a deleted file means
  /// accepting the deletion, which is what the resolve does; presenting the
  /// snapshot as a restorable side made the dialog offer "loses nothing" for an
  /// action that deletes the local file. See [conflictRemoteBytesToShow].
  Future<void> _markConflictRemoteDeleted(
    Vault vault,
    SyncConflict conflict,
  ) async {
    await vault.storage.writeText(
      conflict.recordPath,
      jsonEncode({
        'id': conflict.id,
        'path': conflict.path,
        if (config.isPeer) 'peerId': config.peerId,
        'createdAt': conflict.createdAt.toUtc().toIso8601String(),
        'localExists': conflict.localExists,
        'remoteExists': false,
        'localModified': conflict.localModified?.millisecondsSinceEpoch,
        if (conflict.localSnapshot != null)
          'localSnapshot': conflict.localSnapshot,
        if (conflict.remoteSnapshot != null)
          'remoteSnapshot': conflict.remoteSnapshot,
      }),
    );
  }

  Future<int> _cleanResolvedConflictCopies(
    Vault vault,
    List<VaultStorageEntry> entries,
  ) async {
    var cleaned = 0;
    for (final entity in entries) {
      if (entity.isDirectory || !entity.path.contains('.remote-conflict-')) {
        continue;
      }
      final relative = entity.path;
      final original = relative.substring(
        0,
        relative.indexOf('.remote-conflict-'),
      );
      await inWriteTurn(vault.storage, relative, () async {
        // As the copy is now: it can be written since the listing.
        final copy = await vault.storage.stat(relative);
        if (copy == null || !await vault.storage.exists(original)) return;
        final duplicate =
            copy.size == 0 &&
                _protectFromEmpty(original) &&
                ((await vault.storage.stat(original))?.size ?? 0) > 0 ||
            await vault.storage.hash(relative) ==
                await vault.storage.hash(original);
        if (duplicate) {
          await vault.storage.delete(relative);
          cleaned++;
        }
      });
    }
    return cleaned;
  }
}
