// Feature: p2p
part of '../nextcloud_sync.dart';

/// The list of people of a shared vault, with a device whose person only reads.
extension _ReadersPeople on NextcloudSync {
  /// Takes the news of the reader's list, but no rights ([mayPutPeople], as when
  /// that device leads and sends it), and never its deletion.
  Future<_PathResult> _syncReadersPeople(
    Vault vault, {
    required _RemoteFile? remoteFile,
    required SyncCursor? previous,
    required bool remoteChanged,
    required SyncConflict? unresolvedConflict,
    required RemoteArchiveSnapshot? archive,
  }) async {
    const path = groupSpacePath;
    final storage = vault.storage;
    _PathResult result(
      SyncAction action,
      String reason, {
      SyncCursor? cursor,
      String? etag,
    }) => _PathResult(
      decision: SyncDecision(
        path: path,
        action: action,
        reason: reason,
        localMillis: cursor?.localMillis,
        remoteMillis: remoteFile?.modified.millisecondsSinceEpoch,
      ),
      updateCursor: cursor != null,
      cursor: cursor,
      uploaded: action == SyncAction.upload ? 1 : 0,
      downloaded: action == SyncAction.download ? 1 : 0,
      skipped: action == SyncAction.skip ? 1 : 0,
      observedEtag: etag,
    );

    // Gone or broken here: it can only come from there.
    final lost = await readGroupSpace(storage) == null;
    Uint8List? theirs;
    var etag = remoteFile?.etag;
    if (remoteFile != null && (lost || remoteChanged)) {
      final captured = await _captureRemote(
        path,
        archive: archive,
        remoteFile: remoteFile,
      );
      theirs = await captured.file.readAsBytes();
      await captured.file.delete();
      etag = captured.etag;
    }
    // In one turn: a role given meanwhile must not be written over.
    final ours = await inWriteTurn(storage, path, () async {
      final now = lost ? null : await storage.readBytes(path);
      if (theirs == null) return now;
      final unchanged =
          now != null &&
          sha256.convert(now).toString() == previous?.localSha256;
      final merged = now == null ? null : mergeGroupRecords(now, theirs);
      for (final next in [
        if (unchanged || lost) theirs,
        // An older list than ours, or news on both sides.
        ?merged,
      ]) {
        if (!await mayPutPeople(storage, config.peerId!, next)) continue;
        if (!listEquals(next, now)) {
          _requireLocalReplacementAllowed(path);
          await storage.writeBytes(path, next);
          _recordLocalContentChange(path);
        }
        return next;
      }
      return null;
    });
    if (ours == null) return result(SyncAction.skip, 'reads-only');
    if (unresolvedConflict != null) {
      await _dropSettled(vault, path, unresolvedConflict);
    }
    final hash = sha256.convert(ours).toString();
    final same = theirs != null
        ? listEquals(ours, theirs)
        : remoteFile != null && hash == previous?.localSha256;
    if (!same) {
      try {
        etag = await _uploadStorage(
          path,
          storage,
          localHash: hash,
          bytes: ours,
          remote: remoteFile == null
              ? null
              : _RemoteFile(modified: remoteFile.modified, etag: etag),
        );
      } on _RemoteChanged {
        return result(SyncAction.skip, 'auto-merged-lines-remote-moved');
      }
    }
    final stat = await storage.stat(path);
    return result(
      switch ((same, theirs != null)) {
        (true, false) => SyncAction.skip,
        (true, true) => SyncAction.download,
        (false, _) => SyncAction.upload,
      },
      switch ((same, theirs != null)) {
        (true, false) => 'no-change',
        (true, true) => 'remote-newer',
        (false, false) => 'local-newer',
        (false, true) => 'auto-merged-lines',
      },
      etag: etag,
      cursor: SyncCursor(
        // No recordedAt: the list is hashed again each time it is compared.
        remoteConfirmed: same,
        uploadedSha256: same ? previous?.uploadedSha256 : hash,
        localMillis: stat?.modified?.millisecondsSinceEpoch,
        localSize: ours.length,
        localSha256: hash,
        remoteMillis: remoteFile?.modified.millisecondsSinceEpoch,
        remoteEtag: NextcloudSync._normEtag(etag),
      ),
    );
  }
}
