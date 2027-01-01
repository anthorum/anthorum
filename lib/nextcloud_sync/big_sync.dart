// Feature: nextcloud
part of '../nextcloud_sync.dart';

/// Triggers nobody pressed: while a list waits they do not make it again each
/// time.
const _reviewAgainAfter = Duration(minutes: 15);

/// Stops a big sync before it moves a file, until the person has seen what it
/// would do ([SyncReview]).
extension _BigSync on _SyncRun {
  /// Ends an automatic run early while its list still waits.
  Future<void> stopWhileWaiting() async {
    if (initialMode != null || trigger == 'manual') return;
    final review = await readSyncReview(vault.storage, sync.config.pendingKey);
    if (review == null || review.answer != null) return;
    if (DateTime.now().difference(review.at).abs() < _reviewAgainAfter) {
      throw SyncNeedsReview(review);
    }
  }

  /// The person's own files: the app rewrites its records by itself.
  bool _persons(String path) =>
      !path.startsWith('_system/') &&
      !isAppOwnSyncPath(path) &&
      !unresolvedPaths.contains(path);

  /// Compares both sides with the last sync, by names, sizes and versions
  /// only. A sync that is not big ends here. Else each file is looked at, and
  /// the run stops unless the person has answered for these files.
  Future<void> reviewBigSync() async {
    final remoteKey = sync.config.pendingKey;
    final stored = await readPutBack(vault.storage, remoteKey);
    // One with a cursor is back on both sides.
    putBack = {
      for (final path in stored)
        if (!syncState.containsKey(path)) path,
    };
    if (putBack.length < stored.length) {
      await savePutBack(vault.storage, remoteKey, putBack);
    }
    // The first sync of a vault has asked already, and a lost record can not
    // delete anything. A list from before, such as of another server, is void.
    if (initialMode != null || stateRecovered || syncState.isEmpty) {
      await dropSyncReview(vault.storage, remoteKey);
      return;
    }
    unresolvedPaths = {
      for (final conflict in await loadSyncConflicts(vault))
        nfcPath(conflict.path),
    };
    final asked = await readSyncReview(vault.storage, remoteKey);
    final keep = asked?.answer == SyncReviewAnswer.keepDeleted
        ? {
            for (final item in asked!.items)
              if (item.action == SyncReviewAction.delete) item.key,
          }
        : const <String>{};

    final known = syncState.keys.where(_persons).length;
    var gone = _gone();
    var changed = _changed();
    final maybeBig =
        gone.length > reviewDeletesAbove ||
        changed.length >= reviewChangesFrom && changed.length * 2 >= known;
    if (!maybeBig && keep.isEmpty) {
      if (asked != null) await dropSyncReview(vault.storage, remoteKey);
      return;
    }

    progress('review-changes');
    gone = await _reallyGone(gone);
    if (keep.isNotEmpty) {
      // Without its cursor a file that one side has is new to the other, which
      // gets it back.
      gone.removeWhere((item) {
        if (!keep.contains(item.key)) return false;
        syncState.remove(item.path);
        cursorsDirty = true;
        return true;
      });
      for (final item in asked!.items) {
        if (!keep.contains(item.key)) continue;
        // Too large for this line, so it is not among [gone].
        if (item.here &&
            !remote.containsKey(item.path) &&
            sync._tooLarge(localEntries[item.path]?.size) &&
            syncState[item.path]?.localSha256 == item.version) {
          syncState.remove(item.path);
          cursorsDirty = true;
        }
        // Also those an earlier run did not come to.
        if (!syncState.containsKey(item.path)) putBack.add(item.path);
      }
      // A list that follows takes the place of this one.
      await savePutBack(vault.storage, remoteKey, putBack);
    }
    changed = await _reallyChanged(changed);
    final (:moved, :added, :deleted) = await _moves(gone);
    final said = {for (final item in asked?.items ?? const []) item.key};
    final answered = asked?.answer != null;
    bool open(SyncReviewItem item) => !answered || !said.contains(item.key);

    final openDeletes = deleted.where(open).toList();
    var deletes = openDeletes.length;
    if (deletes > reviewDeletesAbove) {
      final byHand = {
        ...await readRemoved(vault.storage),
        ...await _removedThere(),
      };
      deletes -= openDeletes
          .where((item) => byHand.contains(removedKey(item.path, item.version)))
          .length;
    }
    final changes = changed.where(open).length;
    final big =
        deletes > reviewDeletesAbove ||
        changes >= reviewChangesFrom && changes * 2 >= known;
    if (big) {
      final review = SyncReview(
        remote: remoteKey,
        at: DateTime.now().toUtc(),
        items: [...deleted, ...changed, ...moved, ...added]
          ..sort((a, b) => a.path.compareTo(b.path)),
      );
      if (await saveSyncReview(vault.storage, review)) {
        throw SyncNeedsReview(review);
      }
      // Answered while the files were looked at: do what the person chose.
      return reviewBigSync();
    }
    // Answered: this holds until a run has done all of it.
    if (answered) {
      deletionsSeen = true;
    } else if (asked != null) {
      await dropSyncReview(vault.storage, remoteKey);
    }
  }

  /// Keeps in mind only those that are still to be put back.
  Future<void> forgetPutBack() async {
    if (putBack.isEmpty) return;
    final left = <String>{
      for (final path in putBack)
        if (!syncState.containsKey(path) &&
            // Gone on both sides: nothing is left to put back.
            (remote.containsKey(path) ||
                await vault.storage.stat(localEntries[path]?.path ?? path) !=
                    null))
          path,
    };
    await savePutBack(vault.storage, sync.config.pendingKey, left);
  }

  /// Files that this run would delete on one side.
  List<SyncReviewItem> _gone() => [
    for (final MapEntry(key: path, value: cursor) in syncState.entries)
      if (_persons(path) && !deferredLocalPaths.contains(path))
        if (_deletedFrom(path, cursor) case final here?)
          SyncReviewItem(
            path: path,
            action: SyncReviewAction.delete,
            here: here,
            version: cursor.localSha256 ?? '',
          ),
  ];

  /// Where [path] would be deleted: true here, false there, null nowhere.
  bool? _deletedFrom(String path, SyncCursor cursor) {
    final here = localEntries[path], there = remote[path];
    if (here == null && there != null) {
      return !sync._mineOnlyReads(path) && _sameThere(cursor, there)
          ? false
          : null;
    }
    if (here != null && there == null) {
      return allowLocalDeletes &&
              !sync._theirsOnlyReads(path) &&
              cursor.remoteConfirmed &&
              cursor.remoteEtag != null &&
              !sync._tooLarge(here.size)
          ? true
          : null;
    }
    return null;
  }

  bool _sameThere(SyncCursor cursor, _RemoteFile there) =>
      cursor.remoteEtag != null && there.etag != null
      ? NextcloudSync._normEtag(there.etag) ==
            NextcloudSync._normEtag(cursor.remoteEtag)
      : !sync._isChanged(there.modified, cursor.remoteMillis);

  /// Files on both sides that this run would replace on one, as far as sizes
  /// and dates say.
  List<SyncReviewItem> _changed() {
    final items = <SyncReviewItem>[];
    for (final MapEntry(key: path, value: cursor) in syncState.entries) {
      final here = localEntries[path], there = remote[path];
      if (here == null || there == null || !_persons(path)) continue;
      if (!_sameThere(cursor, there)) {
        if (sync._theirsOnlyReads(path) || sync._tooLarge(there.length)) {
          continue;
        }
        items.add(
          SyncReviewItem(
            path: path,
            action: SyncReviewAction.change,
            here: true,
            version: NextcloudSync._normEtag(there.etag) ?? '',
          ),
        );
      } else if (!sync._mineOnlyReads(path) &&
          !sync._tooLarge(here.size) &&
          (here.size != cursor.localSize ||
              here.modified?.millisecondsSinceEpoch != cursor.localMillis)) {
        items.add(
          SyncReviewItem(
            path: path,
            action: SyncReviewAction.change,
            here: false,
          ),
        );
      }
    }
    return items;
  }

  /// [items] without those whose text is the same after all: a copied or
  /// restored folder has new dates only.
  Future<List<SyncReviewItem>> _reallyChanged(
    List<SyncReviewItem> items,
  ) async {
    final real = <SyncReviewItem>[];
    for (final item in items) {
      checkCancellation();
      final cursor = syncState[item.path]!;
      final entry = localEntries[item.path]!;
      final mine = await sync._localHash(
        vault.storage,
        entry.path,
        entry,
        cursor,
      );
      if (item.here) {
        final there = remote[item.path]!;
        if ((there.sha256 ?? await _peerHash(item.path, entry, there)) !=
            mine) {
          real.add(item);
        }
      } else if (mine != cursor.localSha256) {
        real.add(
          SyncReviewItem(
            path: item.path,
            action: item.action,
            here: false,
            version: mine,
          ),
        );
      }
    }
    return real;
  }

  /// The checksum of [there] on a paired device, whose list has none and whose
  /// versions are new after it restarts. Null when the size tells already.
  Future<String?> _peerHash(
    String path,
    VaultStorageEntry here,
    _RemoteFile there,
  ) async => !sync.config.isPeer || there.length != here.size
      ? null
      : (await sync._retryTransient(
          () => sync._askServerStep(path, mine: null, listed: there),
        ))?.hash;

  /// [items] without files a folder listing left out, which are on disk, and
  /// without files changed here since the last sync, which go back instead.
  Future<List<SyncReviewItem>> _reallyGone(List<SyncReviewItem> items) async {
    final real = <SyncReviewItem>[];
    for (final item in items) {
      checkCancellation();
      if (!item.here) {
        if (await vault.storage.stat(item.path) == null) {
          real.add(item);
        } else {
          deferredLocalPaths.add(item.path);
        }
        continue;
      }
      final entry = localEntries[item.path]!;
      final cursor = syncState[item.path]!;
      final mine = await sync._localHash(
        vault.storage,
        entry.path,
        entry,
        cursor,
      );
      if (mine == cursor.localSha256) real.add(item);
    }
    return real;
  }

  /// Finds the files among [gone] that are only somewhere else now, and those
  /// that are new.
  Future<
    ({
      List<SyncReviewItem> moved,
      List<SyncReviewItem> added,
      List<SyncReviewItem> deleted,
    })
  >
  _moves(List<SyncReviewItem> gone) async {
    final newHere = [
      for (final path in localEntries.keys)
        if (_persons(path) &&
            !syncState.containsKey(path) &&
            !remote.containsKey(path))
          path,
    ];
    final newThere = [
      for (final path in remote.keys)
        if (_persons(path) &&
            !syncState.containsKey(path) &&
            !localEntries.containsKey(path))
          path,
    ];
    // By content; a server that gives no checksum: by name and size.
    final hereBy = <String, List<String>>{};
    final sizes = {for (final item in gone) syncState[item.path]!.localSize};
    if (gone.any((item) => !item.here)) {
      for (final path in newHere) {
        final entry = localEntries[path]!;
        if (entry.size != null && !sizes.contains(entry.size)) continue;
        checkCancellation();
        (hereBy[await vault.storage.hash(entry.path)] ??= []).add(path);
      }
    }
    String byName(String path, int? size) => '$size ${p.basename(path)}';
    final thereBy = <String, List<String>>{};
    for (final path in newThere) {
      final file = remote[path]!;
      (thereBy[file.sha256 ?? byName(path, file.length)] ??= []).add(path);
    }
    final moved = <SyncReviewItem>[], deleted = <SyncReviewItem>[];
    final taken = <String>{};
    for (final item in gone) {
      final matches = item.here
          ? thereBy[item.version] ??
                thereBy[byName(item.path, syncState[item.path]!.localSize)]
          : hereBy[item.version];
      if (matches == null || matches.isEmpty) {
        deleted.add(item);
        continue;
      }
      final to = matches.removeLast();
      taken.add(to);
      moved.add(
        SyncReviewItem(
          path: to,
          from: item.path,
          action: SyncReviewAction.move,
          here: item.here,
          version: item.version,
        ),
      );
    }
    return (
      moved: moved,
      deleted: deleted,
      added: [
        for (final (paths, here) in [(newHere, false), (newThere, true)])
          for (final path in paths)
            if (!taken.contains(path) &&
                !(here
                    ? sync._theirsOnlyReads(path)
                    : sync._mineOnlyReads(path)))
              SyncReviewItem(
                path: path,
                action: SyncReviewAction.add,
                here: here,
              ),
      ],
    );
  }
}
