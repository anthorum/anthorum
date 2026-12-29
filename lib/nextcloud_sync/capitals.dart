part of '../nextcloud_sync.dart';

/// [path] without the difference between capitals and small letters.
String _anyCase(String path) => nfcPath(path).toLowerCase();

/// The paths of [one] and [other] that are the same name in another spelling:
/// `notes/Page.typ` on one side and `notes/page.typ` on the other. Names with
/// more than one candidate are left out, and folders spelled differently.
List<(String, String)> _otherCapitals(
  Iterable<String> one,
  Iterable<String> other,
) {
  Map<String, List<String>> byName(Iterable<String> paths) {
    final out = <String, List<String>>{};
    for (final path in paths) {
      (out[_anyCase(path)] ??= []).add(path);
    }
    return out;
  }

  final others = byName(other);
  if (others.isEmpty) return const [];
  return [
    for (final MapEntry(:key, :value) in byName(one).entries)
      if (others[key] case [final match] when value.length == 1)
        if (p.dirname(match) == p.dirname(value.single)) (value.single, match),
  ];
}

/// Most disks hold `Page.typ` and `page.typ` as one file. A rename between the
/// two must not run as "a new file here, an old one gone": writing the one and
/// deleting the other deletes the page. So the file gets the other spelling
/// first, whatever it holds, and its text is compared as for any other page.
extension _Capitals on _SyncRun {
  /// Whether the server lists a page this device knows under other capitals.
  /// The spelling on disk then has to be read, not guessed from the cursors.
  bool get listsOtherCapitals => _otherCapitals(
    syncState.keys.where((path) => !remote.containsKey(path)),
    remote.keys.where((path) => !syncState.containsKey(path)),
  ).isNotEmpty;

  Future<void> matchCapitals(Set<String> conflicted) async {
    final pairs = _otherCapitals(
      localEntries.keys.where((path) => !remote.containsKey(path)),
      remote.keys.where((path) => !localEntries.containsKey(path)),
    );
    for (final (here, there) in pairs) {
      checkCancellation();
      // The person decides about its text first; until then neither name moves.
      if (conflicted.contains(here) || conflicted.contains(there)) {
        deferredLocalPaths.addAll([here, there]);
        continue;
      }
      // The server still has the name both had: this device renamed it.
      final renamedHere =
          syncState.containsKey(there) && !syncState.containsKey(here);
      if (renamedHere) {
        await _spellRemote(there, here);
      } else {
        await _spellLocal(here, there);
      }
    }
  }

  Future<void> _spellRemote(String from, String to) async {
    progress('detect-renames', '$from → $to');
    final _RemoteFile spelled;
    try {
      spelled = await sync._moveRemote(from, to, remote[from]!);
    } on _RemoteChanged {
      return _keepBothSpellings(from, to);
    } on WebDavStatusException catch (error) {
      // A server on such a disk may call it a move onto itself.
      if (error.statusCode != HttpStatus.forbidden && !_refused(error)) rethrow;
      return _keepBothSpellings(from, to);
    }
    // The answer names the file as it is now. When it had changed there since
    // the last sync, the old etag in the cursor still says so.
    final before = syncState.remove(from)!;
    final unchanged =
        NextcloudSync._normEtag(before.remoteEtag) ==
        NextcloudSync._normEtag(remote[from]!.etag);
    syncState[to] = unchanged
        ? _withRemoteEtag(before, NextcloudSync._normEtag(spelled.etag))
        : before;
    remote.remove(from);
    remote[to] = spelled;
    await _spelled(to, incoming: false, reason: 'local-rename');
  }

  /// The other side did not take the name. An earlier version of the app on a
  /// paired device never does, so its text goes on syncing under the name it
  /// has there. On a server the file changed meanwhile: the next sync asks
  /// again.
  void _keepBothSpellings(String there, String here) {
    if (sync.config.isPeer) {
      localEntries[there] = localEntries.remove(here)!;
    } else {
      deferredLocalPaths.addAll([there, here]);
    }
  }

  Future<void> _spellLocal(String from, String to) async {
    progress('detect-renames', '$from → $to');
    final entry = localEntries[from]!;
    await inWriteTurn(vault.storage, entry.path, () async {
      sync._requireLocalReplacementAllowed(entry.path);
      await vault.storage.respell(entry.path, to);
    });
    localEntries.remove(from);
    localEntries[to] = (await vault.storage.stat(to))!;
    if (syncState.remove(from) case final cursor?) syncState[to] = cursor;
    sync.onRespelled?.call(entry.path, to);
    sync._recordLocalContentChange(to);
    await _spelled(to, incoming: true, reason: 'remote-rename');
  }

  Future<void> _spelled(
    String path, {
    required bool incoming,
    required String reason,
  }) async {
    moved(path, SyncChangeKind.renamed, incoming: incoming);
    decisions.add(
      SyncDecision(
        path: path,
        action: SyncAction.rename,
        reason: reason,
        localMillis: localEntries[path]?.modified?.millisecondsSinceEpoch,
        remoteMillis: remote[path]?.modified.millisecondsSinceEpoch,
      ),
    );
    renamed++;
    cursorsDirty = true;
    await sync._saveSyncState(vault, syncState, rootEtag: freshRootEtag);
  }
}

SyncCursor _withRemoteEtag(SyncCursor cursor, String? etag) => SyncCursor(
  remoteConfirmed: cursor.remoteConfirmed,
  localMillis: cursor.localMillis,
  recordedAt: cursor.recordedAt,
  localSize: cursor.localSize,
  remoteMillis: cursor.remoteMillis,
  localSha256: cursor.localSha256,
  uploadedSha256: cursor.uploadedSha256,
  remoteEtag: etag,
);
