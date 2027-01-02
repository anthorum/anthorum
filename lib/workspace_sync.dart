part of 'workspace_controller.dart';

extension _WorkspaceSync on WorkspaceController {
  String _cloudKey(NextcloudConfig value) =>
      '${value.serverUrl}\u0000${value.username}\u0000${value.password}\u0000${value.remoteFolder}';

  bool _isAuthFailure(Object error) {
    return error is WebDavStatusException &&
        (error.statusCode == HttpStatus.unauthorized ||
            error.statusCode == HttpStatus.forbidden);
  }

  void _setPollConfig(String key) {
    if (_pollConfigKey == key) return;
    _pollConfigKey = key;
    _lastUnchangedProbeAt = null;
    _pollBlocked = false;
    _pollNextAt = null;
    _pollFailures = 0;
  }

  void _resetPollRetry() {
    _pollBlocked = false;
    _pollNextAt = null;
    _pollFailures = 0;
  }

  Future<void> _pollTick({bool remoteChanged = false}) async {
    if (_disposed || SyncWhen.instance.holds(entry?.id)) return;
    final generation = _vaultGeneration;
    if (_copyingVault || syncing || editingRecently || _pollInFlight) return;
    _pollInFlight = true;
    try {
      if (hasSyncConflicts) {
        // A conflict record self-healed on disk (loadSyncConflicts deletes
        // matching snapshots) doesn't refresh this in-memory list on its own,
        // so re-read before deciding anything. Cheap: only lists the conflicts
        // directory, no full sync.
        await refreshSyncConflicts();
        // Deliberately no early return. A pending conflict used to suspend
        // polling vault-wide, which left the A24 695 articles behind for four
        // hours over five junk conflicts that had nothing to do with them. The
        // sync loop already skips each conflicted path individually
        // (path_sync.dart, reason 'unresolved-conflict'), so the rest of the
        // vault is safe to sync while those wait for review.
        if (syncing || editingRecently) return;
      }
      final opened = vault;
      final config = cloud;
      // syncNow throws WorkspaceSyncNotConfigured without a ready config, so a
      // poll must not reach it. Previously unreachable only because the conflict
      // gate above returned first.
      if (opened == null || config == null || !config.isReady) return;
      final configKey = _cloudKey(config);
      _setPollConfig(configKey);
      if (_pollBlocked) return;
      if (_pollNextAt != null && _now().isBefore(_pollNextAt!)) return;
      if (remoteChanged) {
        await appendVaultTrace(opened, [
          {
            'timestamp': _now().toUtc().toIso8601String(),
            'event': 'push',
            'trigger': 'poll',
          },
        ]).catchError((_) {});
      }
      // A push still goes through the root probe: it is one cheap request and
      // filters out the echo of this device's own uploads.
      final unchanged = await NextcloudSync(config).pollIsUnchanged(
        opened,
        dirty: dirty || opened.hasPendingSyncWrites,
        onProbe: (changed) async {
          if (!_owns(opened, generation)) return;
          final now = _now();
          final previous = _lastUnchangedProbeAt;
          if (!changed &&
              previous != null &&
              now.difference(previous) < const Duration(minutes: 1)) {
            return;
          }
          if (!changed) _lastUnchangedProbeAt = now;
          await appendVaultTrace(opened, [
            {
              'timestamp': now.toUtc().toIso8601String(),
              'event': 'probe',
              'trigger': 'poll',
              'changed': changed,
            },
          ]).catchError((_) {});
        },
      );
      // State may have changed while the network probe was in flight.
      if (syncing || editingRecently) return;
      if (unchanged) {
        if (_owns(opened, generation)) lastPollAt = _now();
        return;
      }
      await syncNow(trigger: 'poll', remoteChanged: true);
    } finally {
      if (_vaultGeneration == generation) _pollInFlight = false;
    }
  }

  Future<
    ({
      AnthorumDatabase? database,
      RevisionPublisher? publisher,
      List<String> ids,
    })?
  >
  _materializeRevisions(Vault opened, int generation) async {
    final activeEntry = entry;
    final revisionDatabase = activeEntry != null && databaseForVault != null
        ? await databaseForVault!(activeEntry)
        : null;
    if (!_owns(opened, generation)) return null;
    final revisionPublisher = revisionDatabase == null
        ? null
        : RevisionPublisher(revisionDatabase);
    final materializedRevisionIds = revisionPublisher == null
        ? const <String>[]
        : await revisionPublisher.materialize(write: opened.storage.writeBytes);
    if (!_owns(opened, generation)) return null;
    return (
      database: revisionDatabase,
      publisher: revisionPublisher,
      ids: materializedRevisionIds,
    );
  }

  Future<Set<String>?> _ingestRevisions(
    Vault opened,
    int generation,
    AnthorumDatabase? revisionDatabase,
  ) async {
    final revisionConflicts = <String>{};
    if (revisionDatabase != null) {
      if (_revisionFileGeneration != generation) {
        _seenRevisionFiles.clear();
        _revisionFileGeneration = generation;
        // Persisted in the same database the envelopes go into, so a fresh
        // database re-ingests everything; saves ~4 s per launch.
        try {
          final saved = await revisionDatabase.readMetadata(
            WorkspaceController._seenRevisionsKey,
          );
          if (saved != null) {
            (jsonDecode(saved) as Map).forEach((path, value) {
              final stamp = value as List;
              _seenRevisionFiles[path as String] = (
                stamp[0] as int,
                stamp[1] as int,
              );
            });
          }
        } catch (_) {}
      }
      final seenBefore = Map.of(_seenRevisionFiles);
      final files = await opened.storage.list(path: '_system/revisions');
      if (!_owns(opened, generation)) return null;
      final paths = files.map((file) => file.path).toSet();
      _seenRevisionFiles.removeWhere((path, _) => !paths.contains(path));
      // An envelope whose parent is not here yet waits, and is tried again
      // after the other files: read in file-name order, a child that came
      // before its parent was recorded as a fork for good, and the stale
      // head then became the parent of the next local save (AU.9).
      final waiting = <({String path, RevisionEnvelope envelope})>[];
      final readStamps = <String, (int, int)>{};
      final unread = <String>{};
      Future<RevisionReceiveResult> receive(RevisionEnvelope envelope) =>
          revisionDatabase.transaction(() async {
            var result = RevisionReceiveResult.duplicate;
            final node = envelope.node;
            if (node != null) {
              result = await revisionDatabase.receiveRevision(
                node: node,
                revision: envelope.revision,
              );
              if (result == RevisionReceiveResult.conflict) {
                revisionConflicts.add(envelope.revision.entityId);
              }
            }
            final annotation = envelope.annotation;
            if (annotation != null ||
                AnthorumDatabase.isAnnotationRemoval(envelope.revision)) {
              result = await revisionDatabase.receiveAnnotationRevision(
                annotation: annotation,
                revision: envelope.revision,
              );
              if (result == RevisionReceiveResult.conflict) {
                revisionConflicts.add(envelope.revision.entityId);
              }
            }
            return result;
          });
      for (final file in files) {
        if (file.isDirectory || !file.path.endsWith('.json')) continue;
        try {
          final metadata = file.size == null || file.modified == null
              ? await opened.storage.stat(file.path)
              : file;
          if (!_owns(opened, generation)) return null;
          final size = file.size ?? metadata?.size;
          final modified = file.modified ?? metadata?.modified;
          final stamp = size != null && modified != null
              ? (size, modified.millisecondsSinceEpoch)
              : null;
          if (stamp != null && _seenRevisionFiles[file.path] == stamp) {
            continue;
          }
          final envelopes = RevisionPublisher.decodeEnvelopes(
            await opened.storage.readBytes(file.path),
          ).toList();
          if (!_owns(opened, generation)) return null;
          for (final envelope in envelopes) {
            if (await receive(envelope) ==
                RevisionReceiveResult.missingParent) {
              waiting.add((path: file.path, envelope: envelope));
            }
            if (!_owns(opened, generation)) return null;
          }
          if (stamp != null) readStamps[file.path] = stamp;
        } catch (_) {
          // A malformed or partial envelope is retried on the next sync.
          unread.add(file.path);
        }
      }
      for (var progress = true; waiting.isNotEmpty && progress;) {
        progress = false;
        for (final item in List.of(waiting)) {
          try {
            if (await receive(item.envelope) ==
                RevisionReceiveResult.missingParent) {
              continue;
            }
          } catch (_) {
            unread.add(item.path);
          }
          waiting.remove(item);
          progress = true;
          if (!_owns(opened, generation)) return null;
        }
      }
      // A file is done once none of its envelopes waits for a parent; the
      // rest are read again on the next sync, when the parent may be here.
      final open = {for (final item in waiting) item.path, ...unread};
      readStamps.forEach((path, stamp) {
        if (!open.contains(path)) _seenRevisionFiles[path] = stamp;
      });
      if (!mapEquals(seenBefore, _seenRevisionFiles)) {
        await revisionDatabase.writeMetadata(
          WorkspaceController._seenRevisionsKey,
          jsonEncode({
            for (final e in _seenRevisionFiles.entries)
              e.key: [e.value.$1, e.value.$2],
          }),
        );
      }
    }
    return revisionConflicts;
  }

  Future<bool> _syncDesktopRevisions(Vault opened, int generation) async {
    syncing = true;
    syncError = null;
    notifyListeners();
    try {
      final prepared = await _materializeRevisions(opened, generation);
      if (prepared == null) return false;
      final revisionConflicts = await _ingestRevisions(
        opened,
        generation,
        prepared.database,
      );
      if (revisionConflicts == null || !_owns(opened, generation)) return false;
      await prepared.publisher?.acknowledge(prepared.ids);
      if (!_owns(opened, generation)) return false;
      status = revisionConflicts.isNotEmpty
          ? 'Needs attention'
          : 'Sync handled by Nextcloud Desktop';
      return true;
    } catch (error) {
      if (!_owns(opened, generation)) return false;
      syncError = friendlySyncError(error);
      status = syncError!;
      return false;
    } finally {
      if (_owns(opened, generation)) {
        syncing = false;
        notifyListeners();
      }
    }
  }

  /// Keeps the vault's Nextcloud hint ([nextcloudHintPath]) current so
  /// devices that got the vault by pairing can offer the same server. A
  /// failed write never stops the sync.
  Future<void> _recordNextcloudHint(
    Vault opened,
    NextcloudConfig config,
  ) async {
    try {
      final device = thisDevice?.call();
      final wrote = await writeNextcloudHint(
        opened.storage,
        config,
        deviceName: device?.name,
        nodeId: device?.nodeId,
      );
      if (wrote) {
        opened.restoreWriteMarkers(
          nextcloudHintPath,
          stale: false,
          pendingSync: true,
        );
      }
    } catch (error) {
      debugPrint('Nextcloud hint not written: $error');
    }
  }

  Future<bool> _syncNow({
    String trigger = 'manual',
    NextcloudConfig? configOverride,
    InitialSyncMode? initialMode,
    bool remoteChanged = false,
  }) async {
    if (_copyingVault) return false;
    final opened = vault;
    final config = configOverride ?? cloud;
    if (opened == null || NextcloudSync.isStopped(opened.storage)) return false;
    final desktopManaged =
        localDirectory != null && isNextcloudManagedVault(localDirectory!);
    if (!desktopManaged && (config == null || !config.isReady)) {
      throw const WorkspaceSyncNotConfigured();
    }
    final generation = _vaultGeneration;
    if (config != null &&
        config.isPeer &&
        (!await _liveSettled(config.peerId) || !_owns(opened, generation))) {
      return false;
    }
    // Local edits must reach storage before any sync ownership gate. Handed
    // over later, the last word would only be kept beside a downloaded change.
    flushEditor?.call();
    if (dirty) {
      final saved = await save(syncAfter: false);
      if (!_owns(opened, generation)) return false;
      if (!saved || dirty) {
        status = 'Sync postponed — unsaved changes';
        return false;
      }
    }
    if (_copyingVault ||
        syncing ||
        _acquiringSyncLock ||
        NextcloudSync.isStopped(opened.storage)) {
      return false;
    }
    final pushOnly =
        const {'autosave', 'note-close'}.contains(trigger) &&
        _lastAutosaveSyncAt != null &&
        _now().difference(_lastAutosaveSyncAt!) <
            WorkspaceController.cloudAutosaveInterval;
    if (pushOnly && !opened.hasPendingSyncWrites) {
      queueCloudSync();
      return false;
    }
    final local = localDirectory;
    // A paired peer syncs through the app even where Nextcloud Desktop moves
    // the files for the server.
    if (local != null &&
        isNextcloudManagedVault(local) &&
        !(config?.isPeer ?? false)) {
      return _syncDesktopRevisions(opened, generation);
    }
    if (config == null) throw const WorkspaceSyncNotConfigured();
    final vaultId = entry?.id;
    bool held() =>
        !const {'manual', 'retry', 'setup'}.contains(trigger) &&
        SyncWhen.instance.holds(vaultId);
    if (held()) return false;
    // A background maintenance pass held this for ~2 min on a P30; yield to UI.
    var acquired = false;
    _acquiringSyncLock = true;
    try {
      final lockWait = Stopwatch()..start();
      acquired = await VaultLock.acquire(opened.storage, 'ui');
      var handoverRequested = false;
      while (!acquired && lockWait.elapsed < const Duration(seconds: 30)) {
        final owner = await VaultLock.currentOwner(opened.storage);
        if (owner != null && owner != 'service') break;
        if (owner == 'service' && !handoverRequested) {
          await VaultLock.requestHandover(opened.storage);
          handoverRequested = true;
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (!_owns(opened, generation) ||
            syncing ||
            NextcloudSync.isStopped(opened.storage)) {
          return false;
        }
        acquired = await VaultLock.acquire(opened.storage, 'ui');
      }
    } finally {
      _acquiringSyncLock = false;
    }
    if (!acquired) return false;
    if (!_owns(opened, generation)) {
      await VaultLock.release(opened.storage, 'ui');
      return false;
    }
    final configKey = _cloudKey(config);
    _setPollConfig(configKey);
    if (trigger != 'manual' && trigger != 'retry' && _pollBlocked) {
      await VaultLock.release(opened.storage, 'ui');
      return false;
    }
    if (trigger != 'manual' &&
        trigger != 'retry' &&
        _pollNextAt != null &&
        _now().isBefore(_pollNextAt!)) {
      await VaultLock.release(opened.storage, 'ui');
      return false;
    }
    if (trigger == 'manual' || trigger == 'retry') {
      _resetPollRetry();
    }
    // 'resume' included: a resume sync starts the instant the app foregrounds,
    // and users routinely background it again mid-run — without the service
    // Android freezes the run at its first network stage ("stuck on
    // prepare-remote-folder") until the next foreground.
    final keepRunningOffscreen =
        _useForegroundService &&
        const {
          'startup',
          'setup',
          'manual',
          'retry',
          'resume',
          'note-close',
          'autosave',
        }.contains(trigger);
    syncing = true;
    if (const {'autosave', 'note-close'}.contains(trigger) && !pushOnly) {
      _lastAutosaveSyncAt = _now();
    }
    syncError = null;
    status = 'Syncing…';
    _cloudAutosave?.cancel();
    notifyListeners();
    var localContentChanged = false;
    var calendarsChanged = false;
    var kindsChanged = false;
    var mountsChanged = false;
    var groupChanged = false;
    var favoritesChanged = false;
    var groupsOfTopicsChanged = false;
    final typstChanged = <String>{};
    // Inside the try from here on. `_startSyncForeground` swallows its own
    // throws, but a platform channel that never *completes* would strand
    // `syncing` at true with no sync running — and every Sync-dashboard action
    // refuses to act while that flag is set.
    final vaultName = entry?.name ?? 'Box';
    // A peer poll runs every 20 s and mostly moves nothing: its notification
    // starts only once files move ("Archive · Syncing 40/113").
    final lazyForeground = !keepRunningOffscreen && config.isPeer;
    var lazyForegroundOn = false;
    Timer? lateNotice;
    try {
      if (keepRunningOffscreen) {
        _foregroundGeneration = generation;
        await _startSyncForeground(
          '$vaultName · ${config.isPeer ? 'Preparing sync…' : 'Preparing Nextcloud sync…'}',
        );
      }
      var syncedNote = note;
      final sourceBeforeSync = syncedNote == null ? null : source;
      final revisionBeforeSync = editRevision;
      var syncChangedNote = false;
      final prepared = await _materializeRevisions(opened, generation);
      if (prepared == null) return false;
      final revisionDatabase = prepared.database;
      final revisionPublisher = prepared.publisher;
      final materializedRevisionIds = prepared.ids;
      if (!config.isPeer) await _recordNextcloudHint(opened, config);
      void notice(String stage) {
        _lastForegroundNotice = DateTime.now();
        final label = syncStageLabel(stage);
        SyncActivity.instance.progress(vaultName, label);
        if (keepRunningOffscreen || lazyForegroundOn) {
          unawaited(_updateSyncForeground('$vaultName · $label'));
        } else if (lazyForeground && stage.startsWith('sync-file')) {
          lazyForegroundOn = true;
          unawaited(_startSyncForeground('$vaultName · $label'));
        }
      }

      final sync = NextcloudSync(
        config,
        onProgress: (stage, path) {
          if (!_owns(opened, generation)) return;
          syncStage = stage == 'idle'
              ? null
              : path == null
              ? stage
              : '$stage · $path';
          // onProgress fires twice per file; a notification nobody can read
          // that fast isn't worth a platform-channel hop each time.
          final last = _lastForegroundNotice;
          final wait = last == null
              ? Duration.zero
              : const Duration(milliseconds: 500) -
                    DateTime.now().difference(last);
          lateNotice?.cancel();
          if (syncStage != null && wait > Duration.zero) {
            // The last one before a big file stays on screen for minutes.
            lateNotice = Timer(wait, () => notice(syncStage ?? stage));
          } else if (syncStage != null) {
            notice(syncStage!);
          }
          _tickSyncProgress();
        },
        canReplaceLocal: (path) =>
            path != syncedNote ||
            (revisionBeforeSync == editRevision && !dirty),
        onRespelled: (from, to) {
          if (!_owns(opened, generation)) return;
          if (syncedNote == from) syncedNote = to;
          _followSpelling(from, to);
        },
        onLocalContentChanged: (path) {
          localContentChanged = true;
          if (path == syncedNote) syncChangedNote = true;
          opened.markLocallyWritten(path);
          if (path == WorkspaceController.calendarsSyncPath) {
            calendarsChanged = true;
          }
          if (const {
            kindsSyncPath,
            helperNamePath,
            extensionSettingsPath,
            aiSettingsFile,
          }.contains(path)) {
            kindsChanged = true;
          }
          if (path == mountsSettingsPath) mountsChanged = true;
          if (path == groupSpacePath) groupChanged = true;
          if (path == FavoritesStore.path) favoritesChanged = true;
          if (path == clusterSnapshotPath || path == clusterNamesPath) {
            groupsOfTopicsChanged = true;
          }
          if (typstPackageFiles.containsKey(path) ||
              path.startsWith('_system/packages/') ||
              path == Vault.bibliographyPath ||
              path == Vault.zoteroBibPath) {
            typstChanged.add(path);
          }
        },
      );
      final result = await sync.sync(
        opened,
        trigger: trigger,
        initialMode: initialMode,
        pushOnly: pushOnly,
        remoteChanged: remoteChanged,
        isCancelled: held,
      );
      if (NextcloudSync.isStopped(opened.storage)) throw SyncCancelled();
      if (!_owns(opened, generation)) return false;
      // Another device changed the calendar list: show it now, not at the
      // next launch (the A24 kept an old unfiltered list until a restart).
      if (calendarsChanged) unawaited(refreshCalendarFeeds(force: true));
      if (kindsChanged) await reloadKindRegistry();
      if (mountsChanged) await reloadMounts();
      if (groupChanged) {
        groupChanged = false;
        await reloadGroupRole();
        onGroupChanged?.call();
      }
      if (favoritesChanged) favoritesRevision++;
      // The screens that show them ask for [refreshDerived] when they draw.
      if (groupsOfTopicsChanged) await reloadClusterSnapshot();
      if (typstChanged.isNotEmpty) {
        await _reloadTypstFiles(opened, generation, typstChanged);
      }
      if (!_owns(opened, generation)) return false;
      final revisionConflicts = await _ingestRevisions(
        opened,
        generation,
        revisionDatabase,
      );
      if (revisionConflicts == null) return false;
      if (revisionPublisher != null &&
          materializedRevisionIds.isNotEmpty &&
          result.conflicts == 0) {
        await revisionPublisher.acknowledge(materializedRevisionIds);
      }
      var concurrentConflict = false;
      final openNote = syncedNote;
      if (openNote != null && openNote == note) {
        final diskExists = await opened.storage.exists(openNote);
        final diskSource = diskExists
            ? await opened.storage.readText(openNote)
            : null;
        if (!_owns(opened, generation)) return false;
        flushEditor?.call();
        final editorChanged = revisionBeforeSync != editRevision || dirty;
        // A missing never-saved daily is not a deletion unless sync changed it.
        if (editorChanged &&
            (diskSource != null || syncChangedNote) &&
            diskSource != sourceBeforeSync &&
            diskSource != source &&
            !(openNote == _lastSavedPath && diskSource == _lastSavedSource) &&
            !_liveOwns(openNote, diskSource)) {
          Future<void> keep() => createSyncConflict(
            opened,
            openNote,
            localBytes: utf8.encode(source),
            remoteBytes: diskSource == null ? null : utf8.encode(diskSource),
            local: diskSource != null,
          );
          await keep();
          if (!_owns(opened, generation)) return false;
          final flushedSource = source;
          await _flushOver(opened, openNote, flushedSource, diskSource);
          if (diskSource != null) {
            await _conflictsWith(opened, openNote, diskSource, keep);
          }
          if (!_owns(opened, generation)) return false;
          _lastSavedSource = flushedSource;
          _lastSavedPath = openNote;
          concurrentConflict = true;
        } else if (editorChanged && diskSource != sourceBeforeSync) {
          // The disk holds something this controller itself wrote — either
          // exactly what the editor shows, or the last 400ms autosave that
          // landed mid-sync before the user kept typing. Both versions are
          // this session's own writes: nothing foreign, no conflict. Flush
          // the buffer if it has moved past the autosave on disk.
          if (diskSource != source) {
            final flushedSource = source;
            await _flushOver(opened, openNote, flushedSource, diskSource);
            if (!_owns(opened, generation)) return false;
            _lastSavedSource = flushedSource;
            _lastSavedPath = openNote;
          }
        } else if (!editorChanged &&
            note == openNote &&
            diskSource != sourceBeforeSync &&
            !_liveOwns(openNote, diskSource)) {
          final text = diskSource ?? emptyDailyTemplate(openNote);
          if (text != null) {
            source = text;
          } else if (!await _leaveGone(opened, generation, openNote) &&
              !dirty) {
            source = '';
          }
          if (!_owns(opened, generation)) return false;
        }
      }
      final conflicts = await loadSyncConflicts(opened);
      final reviews = await waitingSyncReviews(opened.storage);
      if (!_owns(opened, generation)) return false;
      // Decoupled from the scan below: a peer's reading file is the whole
      // point of cross-device progress, but pulling it says nothing about the
      // vault's *content*, so it must not drag a full rescan along with it.
      if (result.downloadedReadingState) {
        await reloadReadingState(opened: opened, generation: generation);
      }
      if (result.requiresIndexRefresh ||
          concurrentConflict ||
          indexedRevision < savedRevision) {
        // Automatic pulls must not hold the poll gate during a SAF scan
        // (minutes on large vaults). _scan coalesces subsequent changes.
        if (const {
          'poll',
          'autosave',
          'note-close',
          'startup',
          'resume',
          'background',
        }.contains(trigger)) {
          if (const {'poll', 'background'}.contains(trigger)) {
            unawaited(scanWhenRested());
          } else {
            unawaited(
              _scan(opened, generation: generation, updateStatus: false),
            );
          }
        } else {
          syncStage = 'index-local-changes';
          rebuildProgress = 0;
          notifyListeners();
          try {
            // Through _scan, not opened.rebuildIndex: this is the *most frequent*
            // reindex trigger — any sync that changed anything — so running it
            // inline here would have left the common case on the root isolate and
            // undone the whole point of the worker. Sync owns the status line, so
            // the built-in status updates are suppressed and progress is routed to
            // syncProgressTick instead.
            await _scan(
              opened,
              generation: generation,
              updateStatus: false,
              onProgress: (complete, total) {
                rebuildProgress = total == 0 ? 1 : complete / total;
                _tickSyncProgress();
              },
            );
          } finally {
            if (_owns(opened, generation)) {
              rebuildProgress = null;
              _tickSyncProgress();
            }
          }
        }
      }
      if (!_owns(opened, generation)) return false;
      if (config.isPeer) {
        // A peer's outcome is its own: the server's status, backoff and
        // last-sync time describe Nextcloud.
        peerSyncErrors.remove(config.peerId);
      } else {
        lastSync = result;
        _pollNextAt = null;
        _pollFailures = 0;
        lastSyncAt = _now();
        if (entry case final here?) onCloudSynced?.call(here.id, lastSyncAt!);
        _transientFailures = 0;
        _firstTransientFailureAt = null;
      }
      syncConflicts = conflicts;
      syncReviews = reviews;
      settledPages = result.settled;
      final changed =
          result.uploaded +
          result.downloaded +
          result.deletedLocal +
          result.deletedRemote +
          result.repaired +
          result.renamed;
      // A forked revision history is not a failed sync: note content converges
      // through file sync. Reported once via status; never via syncError, which
      // renders the whole dashboard as "Sync failed".
      status =
          conflicts.isNotEmpty ||
              reviews.isNotEmpty ||
              concurrentConflict ||
              revisionConflicts.isNotEmpty
          ? 'Needs attention'
          : changed == 0
          ? 'Up to date'
          : 'Synced';
      notifyListeners();
      unawaited(
        SyncNotices.instance.syncFinished(
          vaultId: entry?.id ?? opened.storage.syncIdentity.toString(),
          vault: vaultName,
          received: result.downloadedContent,
          conflicts: result.conflicts,
          stillWaits: reviews.isNotEmpty,
        ),
      );
      return true;
    } on SyncNeedsReview catch (waits) {
      // Not a failure: no file moved, and the next poll looks again.
      if (!_owns(opened, generation)) return false;
      final reviews = await waitingSyncReviews(opened.storage);
      if (!_owns(opened, generation)) return false;
      syncReviews = reviews;
      if (config.isPeer) {
        peerSyncErrors.remove(config.peerId);
      } else {
        _pollNextAt = null;
        _pollFailures = 0;
        _transientFailures = 0;
        _firstTransientFailureAt = null;
      }
      status = '$waits';
      notifyListeners();
      unawaited(
        SyncNotices.instance.syncFinished(
          vaultId: entry?.id ?? opened.storage.syncIdentity.toString(),
          vault: vaultName,
          waits: true,
        ),
      );
      return false;
    } on SyncCancelled {
      // The vault is being deleted.
      if (!_owns(opened, generation)) return false;
      status = 'Sync stopped';
      notifyListeners();
      return false;
    } on SyncDeferred {
      if (!_owns(opened, generation)) return false;
      status = 'Sync deferred while editing';
      queueCloudSync();
      notifyListeners();
      if (localContentChanged) {
        unawaited(_scan(opened, generation: generation, updateStatus: false));
      }
      return false;
    } catch (error, stack) {
      debugPrintStack(
        label: 'Nextcloud sync failed: $error',
        stackTrace: stack,
      );
      AppLog.tell('sync', error, stack);
      // A failed sync and a pending conflict are different facts. Nulling the
      // error whenever any conflict existed meant that on a vault with one
      // stale record — which is where sync problems are most likely — every
      // sync failure was silently discarded.
      if (!_owns(opened, generation)) return false;
      if (config.isPeer) {
        // An offline peer is normal, not a sync failure: record it on the
        // peer and leave Nextcloud's error, status and backoff alone.
        peerSyncErrors[config.peerId!] = friendlySyncError(error, peer: true);
        notifyListeners();
        final conflicts = await loadSyncConflicts(opened);
        if (!_owns(opened, generation)) return false;
        syncConflicts = conflicts;
        if (localContentChanged) {
          await _scan(opened, generation: generation, updateStatus: false);
        }
        return false;
      }
      final transient = error is WebDavStatusException
          ? error.statusCode >= 500 && error.statusCode <= 599 ||
                const {423, 429}.contains(error.statusCode)
          : error is SocketException ||
                error is TimeoutException ||
                error is HandshakeException ||
                (error is HttpException &&
                    !RegExp(r'\b[1-5]\d{2}\b').hasMatch(error.message));
      if (transient) {
        _transientFailures++;
        _firstTransientFailureAt ??= _now();
      } else {
        _transientFailures = 0;
        _firstTransientFailureAt = null;
      }
      final quiet =
          const {
            'autosave',
            'poll',
            'background',
            'resume',
            'startup',
          }.contains(trigger) &&
          transient &&
          _transientFailures < 3 &&
          _now().difference(_firstTransientFailureAt!) <
              const Duration(minutes: 10);
      syncError = quiet
          ? null
          : friendlySyncError(error, webDav: config.isWebDav);
      if (_isAuthFailure(error)) {
        _pollBlocked = true;
        _pollNextAt = null;
        _pollFailures = 0;
      } else {
        const delays = <Duration>[
          Duration(seconds: 25),
          Duration(seconds: 50),
          Duration(seconds: 100),
          Duration(seconds: 200),
          Duration(seconds: 300),
        ];
        final delay = delays[_pollFailures.clamp(0, delays.length - 1)];
        _pollFailures++;
        _pollNextAt = _now().add(delay);
      }
      status = quiet ? 'Offline — will sync when connected' : syncError!;
      notifyListeners();
      if (!quiet) {
        unawaited(
          SyncNotices.instance.syncFinished(
            vaultId: entry?.id ?? opened.storage.syncIdentity.toString(),
            vault: vaultName,
            error: syncError,
          ),
        );
      }
      final conflicts = await loadSyncConflicts(opened);
      if (!_owns(opened, generation)) return false;
      syncConflicts = conflicts;
      if (localContentChanged) {
        await _scan(opened, generation: generation, updateStatus: false);
        if (!_owns(opened, generation)) return false;
      }
      if (syncConflicts.isNotEmpty && !quiet) {
        status = 'Needs attention';
        notifyListeners();
      }
      return false;
    } finally {
      // Clear the flag *before* the two awaits, not after: a hang in either
      // would otherwise leave `syncing` true with no sync running, which locks
      // every action on the Sync dashboard.
      if (_owns(opened, generation)) {
        syncing = false;
        syncStage = null;
        notifyListeners();
      }
      // The list arrived before the sync failed, and does not come again.
      if (groupChanged && _owns(opened, generation)) {
        unawaited(_lookAtRole().then((_) => onGroupChanged?.call()));
      }
      lateNotice?.cancel();
      SyncActivity.instance.finished(
        vaultName,
        error: config.isPeer ? null : syncError,
      );
      await VaultLock.release(opened.storage, 'ui');
      if (lazyForegroundOn) await _stopSyncForeground();
      if (keepRunningOffscreen && _owns(opened, generation)) {
        await _stopSyncForeground();
        if (_foregroundGeneration == generation) _foregroundGeneration = null;
      }
    }
  }

  /// Both texts are on this device, so this needs no server: the next sync
  /// carries the chosen one like any other change.
  Future<bool> _resolveLocalConflict(
    SyncConflict conflict,
    SyncConflictResolution resolution,
    String? mergedText,
    ShownCopy? here,
    bool reindex,
  ) async {
    final opened = vault;
    final generation = _vaultGeneration;
    if (opened == null) return false;
    final path = conflict.path;
    bool openAndSame(int revision) =>
        note == path && !dirty && editRevision == revision;
    try {
      flushEditor?.call();
      if (dirty && note == path && !await save(syncAfter: false)) {
        throw StateError('Save the open note before resolving this conflict.');
      }
      final revision = editRevision;
      final text = switch (resolution) {
        SyncConflictResolution.keepLocal => null,
        SyncConflictResolution.keepRemote => await opened.storage.readText(
          conflict.remoteSnapshot!,
        ),
        SyncConflictResolution.merge => mergedText,
      };
      if (resolution == SyncConflictResolution.merge &&
          (text == null || text.trim().isEmpty)) {
        throw ArgumentError('Merged text cannot be empty');
      }
      final onDisk = await opened.storage.exists(path)
          ? await opened.storage.readBytes(path)
          : null;
      if (!_owns(opened, generation)) return false;
      if (text != null && here != null && !listEquals(onDisk, here.bytes)) {
        throw StateError(NextcloudSync.localMovedDuringResolve);
      }
      await _keepConflictSides(opened, path, [
        if (text != null) path,
        if (resolution != SyncConflictResolution.keepRemote)
          ?conflict.remoteSnapshot,
      ], result: text);
      if (!_owns(opened, generation)) return false;
      if (text != null) {
        try {
          await _persistNote(
            opened,
            path,
            text,
            over: conflictText(onDisk),
            // Nothing there: a page that came since is not replaced either.
            moves: onDisk == null ? const {} : null,
          );
        } on _WrittenMeanwhile {
          throw StateError(NextcloudSync.localMovedDuringResolve);
        } on _NameTaken {
          throw StateError(NextcloudSync.localMovedDuringResolve);
        }
        if (!_owns(opened, generation)) return false;
        final written = await opened.readText(path);
        flushEditor?.call();
        if (openAndSame(revision)) source = written;
      }
      await endSyncConflict(opened, path);
      final conflicts = await loadSyncConflicts(opened);
      if (!_owns(opened, generation)) return false;
      syncConflicts = conflicts;
      syncError = null;
      status = conflicts.isEmpty ? 'Conflict resolved' : 'Needs attention';
      queueCloudSync();
      if (reindex) {
        unawaited(refreshIndex(updateStatus: false, always: true));
      }
    } catch (error) {
      if (!_owns(opened, generation)) return false;
      syncError = friendlySyncError(error);
      status = 'Needs attention';
      notifyListeners();
      return false;
    }
    notifyListeners();
    return true;
  }

  /// Keeps the sides a choice drops as older versions of [path], unless they
  /// are what stays ([result]). When a copy fails, nothing is resolved.
  Future<void> _keepConflictSides(
    Vault opened,
    String path,
    List<String> sides, {
    String? result,
  }) async {
    if (isMachineRevisionPath(path)) return;
    final stays = result == null ? null : utf8.encode(result);
    for (final side in sides) {
      if (!await opened.storage.exists(side)) continue;
      final bytes = await opened.storage.readBytes(side);
      if (stays != null && listEquals(bytes, stays)) continue;
      await keepSyncVersion(opened.storage, path, bytes);
    }
  }

  /// A sync gave the file [from] other capitals: the open page keeps its text
  /// and is saved under the new name.
  void _followSpelling(String from, String to) {
    if (_knownOnDisk.remove(from) case final known?) _knownOnDisk[to] = known;
    if (_lastSavedPath == from) _lastSavedPath = to;
    if (note == from) note = to;
  }

  Future<bool> _resolveConflict(
    SyncConflict conflict,
    SyncConflictResolution resolution, {
    String? mergedText,
    List<int>? shown,
    ShownCopy? here,
    bool reindex = true,
  }) async {
    if (conflict.local) {
      return _resolveLocalConflict(
        conflict,
        resolution,
        mergedText,
        here,
        reindex,
      );
    }
    final opened = vault;
    final generation = _vaultGeneration;
    // The side that recorded the conflict is the side to resolve against: a
    // paired device for a tagged record, else Nextcloud, else (an untagged
    // record on a vault that syncs only with devices) its one paired device.
    final cloudReady = cloud?.isReady ?? false;
    var config = conflict.peerId != null
        ? await peerConfigFor?.call(conflict.peerId)
        : cloudReady
        ? cloud
        : await peerConfigFor?.call(null);
    // The paired device is off, but Nextcloud reaches both: settle it there.
    // The engine first compares Nextcloud's copy with the one the person saw
    // and asks again when it is another text. The device keeps its own copy,
    // and the next sync with it asks if the two still differ.
    if (config == null && cloudReady) config = cloud;
    if (opened == null || config == null || !config.isReady) {
      // Never refuse silently — the norm this codebase states at
      // SyncDashboardScreen._run, and the reason a bulk resolve could report
      // success over an untouched vault.
      syncError =
          conflict.peerId != null || (!cloudReady && peerConfigFor != null)
          ? 'The other device is not reachable, so this conflict cannot be '
                'resolved yet. Open Anthorum on it and try again.'
          : 'Nextcloud is not connected, so conflicts cannot be resolved.';
      _resolveBlocked = conflict.peerId == null;
      status = 'Needs attention';
      notifyListeners();
      return false;
    }
    if (!_owns(opened, generation)) return false;
    if (note == conflict.path) flushEditor?.call();
    if (dirty && note == conflict.path) {
      final saved = await save(syncAfter: false);
      if (!_owns(opened, generation)) return false;
      if (!saved || dirty) {
        syncError = 'Save the open page before resolving this conflict.';
        status = 'Needs attention';
        notifyListeners();
        return false;
      }
    }
    final revisionBeforeResolve = editRevision;
    final resolvingNote = note;
    // Announce the attempt before doing any of it. A resolve is a network
    // write plus an index refresh — seconds to minutes on a busy vault — and
    // this method used to notify exactly once, at the very end, so nothing
    // could tell "working" from "dead button". During the A24 incident I twice
    // concluded a resolve had failed while it was still running.
    status = 'Resolving conflict…';
    notifyListeners();
    // Same single-owner rule as syncNow, and for a stronger reason: this is the
    // one operation that deliberately overwrites one side of a disagreement.
    // The background service can be mid-sync in its own engine, and a resolve
    // landing inside that pass writes the losing side to a server the other
    // process is still reconciling against a listing taken before the write.
    // syncNow has taken the lock since the service existed; the resolve — the
    // more destructive of the two — took nothing.
    //
    // A distinct owner from syncNow's 'ui', not a nicety: the lock is
    // re-entrant by owner and [VaultLock.release] deletes the file, so a
    // resolve tapped during a running auto-sync would take the same lock, then
    // hand the service the vault the moment it finished — mid-sync, in the same
    // process. Under its own name it waits for the lock instead, bounded by
    // [resolveLockWait] (background syncs run back to back).
    final deadline = DateTime.now().add(resolveLockWait);
    var acquired = await VaultLock.acquire(opened.storage, 'ui-resolve');
    if (!acquired && resolveLockWait > Duration.zero) {
      status = 'Waiting for the running sync…';
      notifyListeners();
    }
    while (!acquired && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (!_owns(opened, generation)) return false;
      acquired = await VaultLock.acquire(opened.storage, 'ui-resolve');
    }
    if (!acquired) {
      if (!_owns(opened, generation)) return false;
      syncError = 'A sync is running. Try again in a moment.';
      _resolveBlocked = true;
      status = 'Needs attention';
      notifyListeners();
      return false;
    }
    try {
      if (!_owns(opened, generation)) return false;
      // The engine keeps this device's side itself.
      if (resolution != SyncConflictResolution.keepRemote) {
        await _keepConflictSides(opened, conflict.path, [
          ?conflict.remoteSnapshot,
        ], result: mergedText);
        if (!_owns(opened, generation)) return false;
      }
      await NextcloudSync(
        config,
        canReplaceLocal: (path) =>
            _owns(opened, generation) &&
            ((path != resolvingNote && path != note) ||
                (revisionBeforeResolve == editRevision && !dirty)),
      ).resolveConflict(
        opened,
        conflict,
        resolution,
        mergedText: mergedText,
        shown: shown,
        here: here,
      );
      if (!_owns(opened, generation)) return false;
      if (resolvingNote == conflict.path && note == resolvingNote) {
        final resolvedSource = await opened.storage.exists(conflict.path)
            ? await opened.readText(conflict.path)
            : emptyDailyTemplate(conflict.path) ?? '';
        if (!_owns(opened, generation)) return false;
        flushEditor?.call();
        if (revisionBeforeResolve == editRevision &&
            !dirty &&
            note == resolvingNote) {
          source = resolvedSource;
        }
      }
      // Refresh from disk rather than just filtering out this one id: a
      // resolve can also self-heal other now-matching records.
      final conflicts = await loadSyncConflicts(opened);
      if (!_owns(opened, generation)) return false;
      syncConflicts = conflicts;
      syncError = null;
      status = syncConflicts.isEmpty ? 'Conflict resolved' : 'Needs attention';
      // The resolution is complete once the remote write and the record
      // cleanup have landed. Reindexing is bookkeeping that follows from it,
      // and awaiting it here meant waiting on a full scan *plus one queued
      // repeat* (see _scan) before saying anything — the ten minutes the user
      // spent staring at an unchanged row.
      if (reindex) {
        unawaited(refreshIndex(updateStatus: false, always: true));
      }
    } catch (error) {
      if (!_owns(opened, generation)) return false;
      // Keep the conflict in the list rather than silently dropping it —
      // an error here (e.g. the remote moved again) must stay visible, not
      // leave the user thinking it resolved when it didn't.
      // Another conflict may be with another side when this one was with a
      // paired device.
      _resolveBlocked =
          !config.isPeer &&
          (error is SocketException ||
              error is TimeoutException ||
              error is HandshakeException ||
              error is WebDavStatusException &&
                  (const {401, 403, 507}.contains(error.statusCode) ||
                      error.statusCode >= 502));
      // A paired device that is closing still answers, but not for this vault.
      syncError =
          config.isPeer &&
              (error is TimeoutException ||
                  error is IOException && error is! FileSystemException)
          ? 'The other device stopped answering. Try again in a moment.'
          : error is SocketException || error is TimeoutException
          ? '${config.isWebDav ? 'The server' : 'Nextcloud'} can\'t be reached. '
                'The conflict stays open: try again when you are online.'
          : friendlySyncError(
              error,
              peer: config.isPeer,
              webDav: config.isWebDav,
            );
      status = 'Needs attention';
      notifyListeners();
      return false;
    } finally {
      await VaultLock.release(opened.storage, 'ui-resolve');
    }
    notifyListeners();
    return true;
  }

  // Shared with closed vaults' syncs, so one ending keeps the other's
  // notification (SyncForeground counts holders).
  Future<void> _startSyncForeground(String detail) =>
      SyncForeground.acquire(detail);

  Future<void> _updateSyncForeground(String detail) =>
      SyncForeground.update(detail);

  Future<void> _stopSyncForeground() => SyncForeground.release();
}

extension WorkspaceSyncWrites on WorkspaceController {
  /// Whether a sync of the open vault still writes into its folder. The scan at
  /// its end writes only the index, which a deleted vault can lose.
  bool get syncWrites =>
      _acquiringSyncLock || syncing && syncStage != 'index-local-changes';
}
