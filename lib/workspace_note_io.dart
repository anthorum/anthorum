part of 'workspace_controller.dart';

/// The file no longer holds the text that a change was made from.
class _WrittenMeanwhile implements Exception {
  const _WrittenMeanwhile();
}

/// Another page has the name that a page was to get.
class _NameTaken implements Exception {
  const _NameTaken();
}

extension _WorkspaceNoteIo on WorkspaceController {
  /// The open page's text, with its header on a day that had none yet.
  String _textToSave(String path) {
    final template = emptyDailyTemplate(path);
    return template != null &&
            source.trim().isNotEmpty &&
            !hasNoteHeader(source)
        ? '$template$source'
        : source;
  }

  Future<bool> _save({bool syncAfter = true}) =>
      StayAwake.during('Saving', () => _saveNow(syncAfter: syncAfter));

  Future<bool> _saveNow({required bool syncAfter}) async {
    _autosave?.cancel();
    _autosaveLatest?.cancel();
    _autosaveLatest = null;
    final opened = vault;
    final path = note;
    if (opened == null) {
      status = 'Waiting for box…';
      notifyListeners();
      return false;
    }
    if (path == null) return false;
    saveUnanswered = false;
    if (path.startsWith('ext/') && (_pushMountFor(path) == null || !dirty)) {
      return true;
    }
    final revision = editRevision;
    final value = _textToSave(path);
    final generation = _vaultGeneration;
    if (!dirty) {
      // Nothing typed: a write could only replace what a sync or another
      // program put there since the page was opened.
      var there = true;
      try {
        there = await opened.storage.exists(path).timeout(leavingSaveLimit);
      } on Exception catch (error) {
        debugPrint('Nothing typed in $path, and its folder: $error');
      }
      if (!_owns(opened, generation)) return false;
      if (dirty || editRevision != revision) return false;
      // Renamed meanwhile: written here, the old page would be back.
      if (!there && note != path) return true;
      if (!dirty && (there || isPristineStarterNote(path, value))) {
        if (there && syncAfter) queueCloudSync();
        return true;
      }
    }
    try {
      if (_leavingFile case final leaving? when leaving.path == path) {
        await _withinSaveLimit(leaving.gone);
        if (!_owns(opened, generation)) return false;
        return await _saveNow(syncAfter: syncAfter);
      }
      // Leaving the app asks for a save two or three times. A second write of
      // the same text would only wipe what a sync put there after the first.
      final running = _runningSave;
      if (running != null &&
          identical(running.vault, opened) &&
          running.path == path &&
          running.revision == revision &&
          running.value == value) {
        await _withinSaveLimit(running.write);
      } else {
        final write = _persistNote(opened, path, value, keepForeign: true);
        final mine = _runningSave = (
          vault: opened,
          path: path,
          revision: revision,
          value: value,
          write: write,
        );
        unawaited(
          write
              .whenComplete(() {
                if (identical(_runningSave?.write, mine.write)) {
                  _runningSave = null;
                }
              })
              .onError((_, _) {}),
        );
        await _withinSaveLimit(write);
      }
      if (!_owns(opened, generation)) return false;
      _lastSavedSource = value;
      _lastSavedPath = path;
      _dropUnsaved(path, revision);
      // The saved text is shown below when it got a header: not over a word
      // that the keyboard holds by now.
      if (path == note && value != source) flushEditor?.call();
      if (revision == editRevision && path == note) {
        source = value;
        savedRevision = revision;
        _setDirty(false);
        status = 'Saved ${pageStem(path)}';
        if (syncAfter) queueCloudSync();
        notifyListeners();
      }
      return revision == editRevision && path == note;
    } catch (error) {
      if (!_owns(opened, generation)) return false;
      // The revision guard belongs on the *success* branch, where a newer edit
      // means this save's result is simply out of date. A failure is not out
      // of date: those bytes never reached disk, and if the user typed one
      // more character while the write was in flight the failure used to be
      // discarded — no status, no notify, autosave timer already cancelled, so
      // the edit was gone with the UI still claiming a save was pending.
      saveUnanswered = error is TimeoutException;
      status = failedLine(
        path == note ? kSaveFailed : '$kSaveFailed for ${pageStem(path)}',
        error,
      );
      _setDirty(true);
      // A kill gives no warning, and the text is in memory only.
      if (path == note) keepUnsaved();
      // Sync rests while a page is unsaved, so the save goes on by itself.
      if (path == note && !(_autosave?.isActive ?? false)) {
        _autosave = Timer(saveRetry, () {
          if (dirty) unawaited(save());
        });
      }
      notifyListeners();
      return false;
    }
  }

  Future<String> _createPage(
    String title, {
    String kind = 'note',
    String? id,
    String? template,
    FeedEvent? event,
    bool exclusive = false,
    Set<String>? knownIds,
    DateTime? now,
  }) async {
    final opened = vault;
    final generation = _vaultGeneration;
    if (opened == null) throw StateError('No box is open');
    final safe = safeNoteFileName(title.trim());
    if (title.trim().isEmpty) throw ArgumentError('Page title is empty');
    var path = event?.path ?? '${pageFolder(kind)}/$safe.typ';
    final variant = _indexedCaseVariant(path);
    if (variant != null && !exclusive && event == null) {
      if (id != null) recentNotePaths[id] = variant;
      return variant;
    }
    var existed = variant != null || await opened.storage.exists(path);
    if (exclusive && existed) {
      final stem = path.endsWith('.typ')
          ? path.substring(0, path.length - 4)
          : path;
      var number = 2;
      do {
        path = '$stem (${number++}).typ';
        existed =
            _indexedCaseVariant(path) != null ||
            await opened.storage.exists(path);
      } while (existed);
    }
    if (!_owns(opened, generation)) throw StateError('Box changed');
    // It would take no typing. The page of a calendar's event is only shown.
    if (groupReadOnly && !existed && event == null) {
      throw const ReadsOnlyVault(WorkspaceController.readsOnlyLine);
    }
    final created = await opened.page(
      title,
      kind: kind,
      id: id,
      template: template,
      eventPath: exclusive ? path : event?.path,
      metadata: event == null
          ? null
          : NoteMetadataDraft(
              id: event.id,
              title: event.title,
              kind: 'event',
              date: event.date,
              properties: event.properties,
            ),
      knownIds:
          knownIds ?? index?.notes.map((note) => note.id).toSet() ?? <String>{},
      now: now,
    );
    if (!_owns(opened, generation)) throw StateError('Box changed');
    if (id != null) recentNotePaths[id] = created;
    if (!existed) await _persistCreatedNote(opened, generation, created);
    return created;
  }

  Future<void> _persistCreatedNote(
    Vault opened,
    int generation,
    String path,
  ) async {
    opened.restoreWriteMarkers(path, stale: true, pendingSync: true);
    recentWrites.created(path);
    try {
      final writes = _noteWrites;
      final previous = writes[path];
      final wait = previous == null
          ? Future<void>.value()
          : previous.then<void>((_) {}, onError: (_, _) {});
      final operation = wait.then((_) async {
        final activeEntry = entry;
        final scoped = databaseForVault != null && activeEntry != null;
        final db = scoped
            ? await databaseForVault!(activeEntry)
            : await database;
        if (!_owns(opened, generation)) throw StateError('Box changed');
        if (db == null) return;
        final source = utf8.decode(await opened.storage.readBytes(path));
        if (!_owns(opened, generation)) throw StateError('Box changed');
        await persistNoteSource(
          database: db,
          path: path,
          source: source,
          updatedAtMs: _now().millisecondsSinceEpoch,
        );
      });
      writes[path] = operation;
      try {
        await operation;
      } finally {
        if (identical(writes[path], operation)) writes.remove(path);
      }
    } catch (error) {
      if (_owns(opened, generation)) {
        status = failedLine('$kSaveFailed for ${pageStem(path)}', error);
        notifyListeners();
      }
      rethrow;
    }
    if (!_owns(opened, generation)) throw StateError('Box changed');
  }

  /// Appends to [opened]'s ledger, not whatever vault is open by then.
  Future<void> _appendDecisions(Vault opened, List<Decision> rows) async {
    if (rows.isEmpty) return;
    try {
      await appendDecisions(opened.storage, rows.first.device, rows);
    } catch (_) {
      // Decision logging is best effort and must not fail the user operation.
    }
  }

  Future<bool> _queueNoteMutation(
    String path,
    Future<bool> Function() mutate, {
    bool change = false,
  }) {
    final previous = _noteMutations[path];
    final wait = previous == null
        ? Future<void>.value()
        : previous.then<void>((_) {}, onError: (_, _) {});
    // The open page takes a [change] at once, as it takes typing: behind an
    // earlier one that a slow folder still writes, it would be nowhere when the
    // app ends. The writes keep their order ([_persistNote]).
    final atOnce = change && previous != null && note == path;
    final operation = (atOnce ? Future<void>.value() : wait).then(
      (_) => mutate(),
    );
    // Whoever reads the page next waits for all of them.
    final all = atOnce ? operation.whenComplete(() => wait) : operation;
    _noteMutations[path] = all;
    unawaited(
      all.then<void>(
        (_) {
          if (identical(_noteMutations[path], all)) {
            _noteMutations.remove(path);
          }
        },
        onError: (Object error, StackTrace stack) {
          if (identical(_noteMutations[path], all)) {
            _noteMutations.remove(path);
          }
        },
      ),
    );
    return operation;
  }

  Future<bool> _mutateNote(
    Vault opened,
    int generation,
    String path,
    String Function(String current) transform,
    String? program,
  ) async {
    if (!_owns(opened, generation)) return false;
    // Sync sends no page of someone who only reads the shared vault, and one
    // changed here would never take the others' text again.
    if (groupReadOnly && !path.startsWith('ext/')) return false;
    // The open page can hold typing too: nothing is said about its text.
    if (note == path) {
      if (noteIsExtension) return false;
      flushEditor?.call();
      edit(transform(source));
      // Before the wait, which a slow folder makes long: the app can be closed
      // in it, and an editor with the old text would write over the change.
      keepUnsaved();
      notifyListeners();
      final value = _textToSave(path);
      final saved =
          await save(syncAfter: false) ||
          // Written, and the person typed on or changed another detail.
          // After a save without an answer an older text can still be on its way.
          !saveUnanswered &&
              _lastSavedPath == path &&
              _lastSavedSource == value;
      if (!_owns(opened, generation)) return false;
      if (saved) _queueMutationRefresh();
      return saved;
    }
    final present = await opened.exists(path);
    if (!_owns(opened, generation)) return false;
    if (!present) {
      // A day has no file until something is written on it: this is the first.
      final empty = emptyDailyTemplate(path);
      final first = empty == null ? null : transform(empty);
      if (first == empty) {
        _queueMutationRefresh();
        throw NoteDeletedException();
      }
      await opened.storage.createDirectory(
        path.substring(0, path.lastIndexOf('/')),
      );
      if (!_owns(opened, generation)) return false;
      // A page that a sync brought in the meantime gets the change below.
      if (await createInTurn(
        opened.storage,
        path,
        () => opened.storage.writeText(path, first!),
      )) {
        showWrittenTasks(path, first!);
        await _persistCreatedNote(opened, generation, path);
        _queueMutationRefresh();
        return true;
      }
      if (!_owns(opened, generation)) return false;
    }
    while (true) {
      final current = await opened.readText(path);
      if (!_owns(opened, generation)) return false;
      final next = transform(current);
      // A writer that changes nothing (a refused row, a no-op) must not touch
      // the file: a rewrite gives it a new time and starts a sync.
      if (next == current) return true;
      try {
        await _persistNote(opened, path, next, over: current);
        if (program != null) {
          await _markProgram(opened, path, current, next, program);
        }
        break;
      } on _WrittenMeanwhile {
        // A sync wrote it since: the change goes on top of the new text.
      }
    }
    if (!_owns(opened, generation)) return false;
    opened.markLocallyWritten(path);
    _queueMutationRefresh();
    return true;
  }

  /// Best effort: without the mark sync asks, as for a typed text.
  Future<void> _markProgram(
    Vault opened,
    String path,
    String before,
    String next,
    String program,
  ) async {
    try {
      final after = await opened.readText(path);
      // Something else was saved right after it.
      if (!_asWritten(path, next).contains(after)) return;
      await markProgramWrite(
        opened.markedStorage,
        path,
        before: before,
        after: after,
        by: program,
        now: _now(),
      );
    } on Object catch (error, stack) {
      AppLog.instance?.record('mark a page a program wrote', error, stack);
    }
  }

  /// Writes [text] over [known], what the caller saw on disk, null for no file.
  /// Text that came there since is kept as a conflict.
  Future<void> _flushOver(
    Vault opened,
    String path,
    String text,
    String? known,
  ) async {
    try {
      await _persistNote(
        opened,
        path,
        text,
        over: known,
        moves: known == null ? const {} : null,
      );
    } on _WrittenMeanwhile {
      await _persistNote(opened, path, text, keepForeign: true);
    } on _NameTaken {
      await _persistNote(opened, path, text, keepForeign: true);
    }
  }

  /// [value] and what its file can hold after a save.
  Set<String> _asWritten(String path, String value) {
    final healed = selfHealAutoEntities(value);
    return {value, healed, withAnthorumImport(path, healed)};
  }

  /// [over]: only while the file holds this text. [moves]: the page moves to
  /// [path], which must be free or hold one of these, what the move wrote.
  /// [broughtBack]: kept text of an earlier start. When it is refused, the open
  /// page was made without it, so a later kept text must not count it as known.
  Future<void> _persistNote(
    Vault opened,
    String path,
    String? value, {
    bool keepForeign = false,
    String? over,
    Set<String>? moves,
    bool broughtBack = false,
  }) {
    if (path.startsWith('ext/') &&
        (_pushMountFor(path) == null || value == null)) {
      throw UnsupportedError('Read-only extension storage');
    }
    final writes = _noteWrites;
    final previous = writes[path];
    final wait = previous == null
        ? Future<void>.value()
        : previous.then<void>((_) {}, onError: (_, _) {});
    late final Future<void> operation;
    // This app's own text, also when the write ends after the page was left
    // and a newer text was kept.
    final own = keepForeign && value != null && !broughtBack
        ? (vault: opened, path: path, texts: _asWritten(path, value))
        : null;
    if (own != null) {
      _ownWrites.add(own);
      // A folder that hangs while the person types on: each is a whole page.
      final here = _ownWrites
          .where((o) => identical(o.vault, opened) && o.path == path)
          .toList();
      // The first is under way.
      if (here.length > 20) _ownWrites.remove(here[1]);
    }
    Future<void> write() => inWriteTurn(opened.storage, path, () async {
      if (over != null && await opened.readText(path) != over) {
        throw const _WrittenMeanwhile();
      }
      if (moves != null && await opened.storage.exists(path)) {
        final there = await opened.storage.readText(path);
        // The file can hold more than was given: saving adds the import line.
        if (!moves.any((text) {
          final healed = selfHealAutoEntities(text);
          return there == text ||
              there == healed ||
              there == withAnthorumImport(path, healed);
        })) {
          throw const _NameTaken();
        }
      }
      final mount = _pushMountFor(path);
      final foreign = keepForeign && mount == null
          ? await _keepForeignText(opened, path, value!)
          : null;
      try {
        await (mount == null
            ? _writeNote(opened, path, value)
            : _withMountLock(mount.id, () => _writeNote(opened, path, value)));
      } catch (_) {
        // The file can have it all the same: only what follows failed.
        if (own != null && identical(vault, opened)) {
          _knownOnDisk[path]?.addAll(own.texts);
        }
        rethrow;
      }
      if (!identical(vault, opened)) return;
      // The open page was made without a text that was brought back.
      if (value != null && !broughtBack && _knownOnDisk.containsKey(path)) {
        // The file can hold more than the editor: saving adds the import line.
        _knownOnDisk[path] = _asWritten(path, value);
      }
      recentWrites.add(path, value);
      if (foreign != null) {
        // Read after the write: two equal texts are no conflict.
        final conflicts = await _conflictsWith(
          opened,
          path,
          foreign,
          () => _createForeign(opened, path, value!, foreign),
        );
        if (!identical(vault, opened)) return;
        syncConflicts = conflicts;
        notifyListeners();
      }
      if (path.endsWith('.typ')) showWrittenTasks(path, value ?? '');
      // What became private leaves the secret link without waiting for a scan.
      if (value != null && value.toLowerCase().contains('private')) {
        _queueCalendarLink();
      }
    });

    // The person's own typing goes first: the app may be closed right after.
    operation = wait.then(
      (_) => keepForeign
          ? runZoned(write, zoneValues: {urgentStorage: true})
          : write(),
    );
    writes[path] = operation;
    unawaited(
      operation
          .whenComplete(() {
            _ownWrites.remove(own);
            if (identical(writes[path], operation)) {
              writes.remove(path);
            }
          })
          .onError((_, _) {}),
    );
    return operation;
  }

  void _dropUnsaved(String path, int revision) {
    final kept = _unsavedRevision;
    final vaultId = entry?.id;
    if (kept == null || kept > revision || vaultId == null) return;
    try {
      _unsaved?.drop(vaultId, path);
      _unsavedRevision = null;
    } on FileSystemException {
      // The next start finds the same text in the page and drops it.
    }
  }

  /// Writes what [WorkspaceController.keepUnsaved] left when the app was closed
  /// before its save. A page changed meanwhile stays, and the kept text goes to
  /// the conflict screen ([_newerPageStays]).
  /// [mounted]: the pages of repositories, once those are there.
  Future<void> _bringBackUnsaved(
    Vault opened,
    String vaultId, {
    bool mounted = false,
  }) async {
    try {
      _unsaved ??= UnsavedTextStore(
        unsavedFolder ??
            Directory(
              '${(await getApplicationSupportDirectory()).path}/unsaved',
            ),
      );
    } catch (_) {
      return;
    }
    if (!mounted) {
      _unsaved!.startAnew();
      _unsavedRevision = null;
    }
    final waiting = <String>{};
    final left = await _unsaved!.left(
      vaultId,
      onUnread: () => waiting.add('a page whose kept text can’t be read'),
    );
    for (final (file, page) in left) {
      if (!identical(vault, opened)) return;
      final (:path, :text, :known) = page;
      if (path.startsWith('ext/') != mounted) continue;
      try {
        // A write from before this vault was left can still hang: it would
        // land on this text.
        final hanging = _noteWrites[path];
        if (hanging != null) {
          await _withinSaveLimit(hanging.catchError((Object _) {}));
        }
        if (!identical(vault, opened)) return;
        final healed = selfHealAutoEntities(text);
        final disk = await opened.storage.exists(path)
            ? await opened.storage.readText(path)
            : null;
        if (disk == null ||
            !{text, healed, withAnthorumImport(path, healed)}.contains(disk)) {
          // Not this text itself: until it is written, the page that opens now
          // is made without it, and the next kept text must not replace it.
          _knownOnDisk[path] = known.toSet().difference(_asWritten(path, text));
          if (!mounted && await _newerPageStays(opened, path, text)) {
            await file.delete();
            continue;
          }
          // A repository has no conflicts here: its page keeps both texts.
          final newer = mounted ? await _foreignText(opened, path, text) : null;
          // The vault opens after this, also when a write of an earlier
          // opening still hangs on the page. This one goes on behind it.
          await _withinSaveLimit(
            _persistNote(
              opened,
              path,
              newer == null
                  ? text
                  : mergeConflictBlocks(
                      conflictBlocks(newer, text),
                      remoteName: 'this device, kept when the app closed',
                    ),
              keepForeign: true,
              over: newer,
              broughtBack: true,
            ),
          );
        }
        await file.delete();
      } on Object catch (error) {
        // This page waits, with its file; the others are still written.
        waiting.add(path);
        debugPrint('Kept text of $path waits: $error');
      }
    }
    if (identical(vault, opened) && waiting.isNotEmpty) {
      syncError = keptTextWaiting(waiting);
    }
  }

  /// The rule for text that comes back to a page that is newer by now: the page
  /// stays and [text] is the other side of a conflict. The other way round is
  /// this method answering false: [_keepForeignText] then keeps the page's text.
  Future<bool> _newerPageStays(Vault opened, String path, String text) async {
    final disk = await _foreignText(opened, path, text);
    if (disk == null) return false;
    if (!identical(vault, opened)) throw StateError('Box changed');
    await createSyncConflict(
      opened,
      path,
      localBytes: utf8.encode(disk),
      remoteBytes: utf8.encode(text),
      local: true,
      unsaved: true,
    );
    // The page is what the editor opens: its text is known from here on.
    _knownOnDisk.remove(path);
    final conflicts = await loadSyncConflicts(opened);
    if (identical(vault, opened)) syncConflicts = conflicts;
    return true;
  }

  /// What the file of [path] holds when neither this app nor [value] put it
  /// there.
  Future<String?> _foreignText(Vault opened, String path, String value) async {
    final known = _knownOnDisk[path];
    if (known == null || !await opened.storage.exists(path)) return null;
    final disk = await opened.storage.readText(path);
    return disk == value ||
            known.contains(disk) ||
            disk.trim().isEmpty ||
            _liveOwns(path, disk)
        ? null
        : disk;
  }

  /// Another program changed the page while it was being typed in: both texts
  /// go to the conflict screen before [value] takes the file. The other text,
  /// or null when there is none.
  Future<String?> _keepForeignText(
    Vault opened,
    String path,
    String value,
  ) async {
    final disk = await _foreignText(opened, path, value);
    if (disk == null) return null;
    if (!identical(vault, opened)) throw StateError('Box changed');
    await _createForeign(opened, path, value, disk);
    return disk;
  }

  Future<void> _createForeign(
    Vault opened,
    String path,
    String value,
    String disk,
  ) => createSyncConflict(
    opened,
    path,
    localBytes: utf8.encode(value),
    remoteBytes: utf8.encode(disk),
    local: true,
  );

  /// The conflicts, once [path] was written over the text [outside] that
  /// [keep] had copied. Whoever read them before the write found the copy equal
  /// to the page and removed it as settled: then it is made again.
  Future<List<SyncConflict>> _conflictsWith(
    Vault opened,
    String path,
    String outside,
    Future<void> Function() keep,
  ) async {
    final conflicts = await loadSyncConflicts(opened);
    if (conflicts.any((conflict) => conflict.path == path) ||
        await opened.storage.exists(path) &&
            await opened.readText(path) == outside) {
      return conflicts;
    }
    await keep();
    return loadSyncConflicts(opened);
  }

  Future<void> _writeNote(Vault opened, String path, String? value) async {
    if (!identical(vault, opened)) throw StateError('Box changed');
    if (value != null && path.endsWith('.typ')) {
      value = selfHealAutoEntities(value);
    }
    final mount = _pushMountFor(path);
    if (mount != null && value != null) {
      final relative = path.split('/').skip(2).join('/');
      final metaFile = File(
        '${(await mountCache).path}/${mountCacheName(mount)}/.tylog-mount.json',
      );
      final meta = await metaFile.exists()
          ? jsonDecode(await metaFile.readAsString()) as Map<String, dynamic>
          : <String, dynamic>{};
      final blobs = meta['blobs'];
      final baseSha = blobs is Map ? blobs[relative] as String? : null;
      await opened.storage.writeText(path, value);
      await (await githubOutbox).enqueue(
        mountId: mount.id,
        path: relative,
        baseSha: baseSha,
        message: 'Anthorum: edit $relative',
        device: deviceId ?? 'unknown',
      );
      _githubPushTimer?.cancel();
      _githubPushTimer = Timer(
        WorkspaceController.githubPushDelay,
        pushPendingInBackground,
      );
      notifyListeners();
      opened.markLocallyWritten(path);
      return;
    }
    final activeEntry = entry;
    final scoped = databaseForVault != null && activeEntry != null;
    final db = scoped ? await databaseForVault!(activeEntry) : await database;
    if (!identical(vault, opened) || (scoped && entry?.id != activeEntry.id)) {
      throw StateError('Box changed');
    }
    if (db == null) {
      if (value == null) {
        await opened.deleteNote(path);
      } else {
        await opened.saveNote(path, value);
      }
      return;
    }
    final existed = await opened.storage.exists(path);
    final previous = existed ? await opened.storage.readBytes(path) : null;
    final persistedSource = previous == null && value == null
        ? await persistedNoteSourceForPath(db, path)
        : null;
    try {
      if (value == null) {
        await opened.deleteNote(path);
      } else {
        await opened.saveNote(path, value);
      }
      if (!identical(vault, opened)) throw StateError('Box changed');
      final nowMs = _now().millisecondsSinceEpoch;
      if (previous != null && value != null) {
        await keepTextFromOutside(
          database: db,
          path: path,
          before: utf8.decode(previous, allowMalformed: true),
          after: value,
          atMs: nowMs,
        );
      }
      if (await opened.storage.exists(path)) {
        await persistNoteSource(
          database: db,
          path: path,
          source: await opened.storage.readText(path),
          updatedAtMs: nowMs,
        );
      } else if (previous != null || persistedSource != null) {
        await persistNoteSource(
          database: db,
          deleted: true,
          path: path,
          source: previous == null ? persistedSource! : utf8.decode(previous),
          updatedAtMs: nowMs,
        );
      }
    } catch (_) {
      // The file is authoritative; a failed projection must never undo a save.
      opened.markLocallyWritten(path);
      rethrow;
    }
  }
}
