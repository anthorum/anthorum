part of 'workspace_controller.dart';

extension _WorkspaceIndex on WorkspaceController {
  void _reportRebuildProgress(int complete, int total) {
    // A launch scan over a current index only checks files; a banner on
    // every start is noise. Explicit rebuilds and re-derives still show it.
    if (!rebuilding && index?.version == kVaultIndexVersion) return;
    if (_rebuildProgressClock.isRunning &&
        _rebuildProgressClock.elapsedMilliseconds < 100 &&
        complete != total) {
      return;
    }
    _rebuildProgressClock
      ..reset()
      ..start();
    rebuildProgress = total == 0 ? 1 : complete / total;
    status = 'Rebuilding index: $complete / $total';
    _tickSyncProgress();
  }

  Future<void> _queueMutationRefresh() {
    // Inside batchMutations: one refresh when the batch ends, not one per note.
    if (_mutationBatchDepth > 0) {
      _mutationBatchDirty = true;
      return Future<void>.value();
    }
    // Never join a running refresh: it began before this write. _scan queues
    // a repeat for a call that lands mid-scan (W66.G1: kanban second drag).
    final generation = _vaultGeneration;
    final refresh = refreshIndex(always: true);
    _mutationRefreshFuture = refresh;
    unawaited(
      refresh.then<void>(
        (_) {
          if (_vaultGeneration == generation &&
              identical(_mutationRefreshFuture, refresh)) {
            _mutationRefreshFuture = null;
          }
        },
        onError: (Object error, StackTrace stack) {
          if (_vaultGeneration == generation &&
              identical(_mutationRefreshFuture, refresh)) {
            _mutationRefreshFuture = null;
          }
        },
      ),
    );
    return refresh;
  }

  /// The one scan driver, for both the routine refresh and the explicit rebuild.
  ///
  /// [showProgress] drives the progress bar and the running status line;
  /// [updateStatus] is the refresh path's quieter switch for callers that own
  /// the status line themselves.
  /// [onProgress] replaces the built-in progress reporting for callers that own
  /// the status line themselves — [syncNow] drives [rebuildProgress] and
  /// [syncProgressTick] instead of `status` + `notifyListeners`.
  Future<void> _scan(
    Vault opened, {
    int? generation,
    bool force = false,
    bool showProgress = false,
    bool updateStatus = true,
    void Function(int complete, int total)? onProgress,
  }) => StayAwake.during(
    'Indexing',
    () => _scanPass(
      opened,
      generation: generation,
      force: force,
      showProgress: showProgress,
      updateStatus: updateStatus,
      onProgress: onProgress,
    ),
  );

  Future<void> _scanPass(
    Vault opened, {
    int? generation,
    bool force = false,
    bool showProgress = false,
    bool updateStatus = true,
    void Function(int complete, int total)? onProgress,
  }) async {
    startupMark('scan-start');
    generation ??= _vaultGeneration;
    if (!_owns(opened, generation)) {
      startupMark('scan-done');
      return;
    }
    if (_indexing) {
      // Never drop the trigger. A sync that just downloaded files must get a
      // scan even if one was already running when it landed, or those bytes stay
      // unindexed until some unrelated edit happens to schedule another — a
      // download bumps no revision, so the `indexedRevision >= savedRevision`
      // guard in refreshIndex would not re-run on its own.
      //
      // Await the running scan rather than returning: the do-while below runs
      // the queued repeat before _activeScan completes, so when this returns
      // the caller's writes have actually been re-indexed. The Problems-screen
      // fix buttons depend on that — they read the fresh problem list right
      // after refreshIndex(always: true).
      _rescanQueued = true;
      try {
        await _activeScan;
      } finally {
        startupMark('scan-done');
      }
      return;
    }
    _indexing = true;
    // This pass reads what the waiting one was for.
    _pacedScan?.cancel();
    _pacedScan = null;
    final took = Stopwatch()..start();
    _indexPending = false;
    _indexFailed = false;
    cancelRebuild = false;
    var scanStages = const <String, int>{};
    final done = Completer<void>();
    _activeScan = done.future;
    notifyListeners();
    try {
      // Repeats are never forced: a queued scan is there to pick up new bytes,
      // not to re-compile the whole vault a second time.
      var repeat = false;
      do {
        if (repeat) cancelRebuild = false;
        _rescanQueued = false;
        _restedScanAsked = false;
        if (mounts.any((mount) => mount.source.extra['botVault'] == true)) {
          await reloadMounts(rescan: false);
          if (!_owns(opened, generation) || cancelRebuild) break;
        }
        final written = _scanStamp = recentWrites.stamp;
        await _scanOnce(
          opened,
          generation: generation,
          force: force && !repeat,
          showProgress: showProgress,
          updateStatus: updateStatus,
          onProgress: onProgress,
          onStages: (stages) => scanStages = stages,
        );
        if (!cancelRebuild && _owns(opened, generation)) {
          recentWrites.forgetUntil(written);
        }
        repeat = true;
      } while (_rescanQueued && _owns(opened, generation));
    } finally {
      if (_vaultGeneration == generation) {
        _indexing = false;
        lastScanTook = took.elapsed;
        _lastScanEndedAt = _now();
        cancelRebuild = false;
        // Startup scans report progress without going through rebuildIndex,
        // whose finally used to be the only place the bar was cleared.
        if (showProgress) rebuildProgress = null;
        _activeScan = null;
        if (_restedScanAsked) {
          _restedScanAsked = false;
          unawaited(scanWhenRested());
        }
        if (!_disposed) notifyListeners();
      }
      done.complete();
      startupMark('scan-done', {'stageMillis': scanStages});
    }
  }

  Future<void> _scanOnce(
    Vault opened, {
    required int generation,
    required bool force,
    required bool showProgress,
    required bool updateStatus,
    required void Function(int complete, int total)? onProgress,
    required void Function(Map<String, int>) onStages,
  }) async {
    scanPasses++;
    final revision = savedRevision;
    final worker = await _livingWorker();
    if (!_owns(opened, generation)) return;
    if (worker == null) {
      await _scanInProcess(
        opened,
        generation: generation,
        revision: revision,
        force: force,
        showProgress: showProgress,
        updateStatus: updateStatus,
        onProgress: onProgress,
      );
      return;
    }
    // The worker holds its own Vault, which never saw this one's saveNote
    // calls, so the pending set travels with the command and is cleared only
    // once the scan reports back covering it.
    final stale = opened.staleNotes;
    IndexBuiltEvent? indexedEvent;
    VaultIndex? indexedIndex;
    await for (final event in worker.run(
      RebuildIndexCommand(
        mountPaths: _mountPaths,
        force: force,
        stale: stale,
        hashStale: opened.pendingSyncWrites,
        syntaxOnly: syntaxOnlyScans && !force,
      ),
    )) {
      // Vault closed (or swapped) under us — the events belong to nothing now.
      if (!_owns(opened, generation)) return;
      switch (event) {
        case CachedTasksEvent(:final tasks):
          _openingTasks = tasks;
          recentWrites.writtenAfter(0).forEach(showWrittenTasks);
          notifyListeners();
        case IndexProgressEvent(:final complete, :final total):
          if (onProgress != null) {
            onProgress(complete, total);
          } else if (showProgress) {
            _reportRebuildProgress(complete, total);
          }
        case IndexBuiltEvent(:final index, :final fromCache):
          indexedIndex = index;
          startupMark('index-published', {
            'notes': index.notes.length,
            'durationMs': event.durationMs,
            'source': fromCache ? 'cache' : 'scan',
            'parsedNotes': event.parsedNotes,
            'stageMillis': event.stageMillis,
          });
          flushStartupTraceWhenReady(opened);
          // Publish notes and tasks now, before the much slower validation +
          // search-index build — on SAF vaults that build reads many files and
          // must never gate the notes the UI needs (Journal, Library, Today).
          // _retainIndex builds linkResolver too; communities arrive below.
          this.index = _retainIndex(index);
          _openingTasks = [];
          if (fromCache) {
            // The saved index predates even writes made before this scan began.
            recentWrites.writtenAfter(0).forEach(showWrittenTasks);
            notifyListeners();
            break;
          }
          indexedEvent = event;
          indexedRevision = revision;
          opened.clearStaleNotes(stale);

          if (showProgress) {
            final reuse = event.donorReuse;
            final shared = reuse == null || reuse.isEmpty
                ? ''
                : ' · reused ${reuse.notes} from ${reuse.devices} device'
                      '${reuse.devices == 1 ? '' : 's'}';
            status =
                'Indexed · ${index.notes.length} pages$shared · building search…';
          }
          notifyListeners();
          unawaited(_reconcileTasks(index.tasks));
        case PkmsBuiltEvent(:final report):
          // No search index to copy — it stays in the worker and is reached
          // through [searchNotes].
          validation = _retainValidation(report);
          _recordArrivals(opened, indexedIndex);
          if (showProgress) {
            status = 'Index rebuilt';
          } else if (updateStatus) {
            status = 'Indexed · ${report.summary()}';
          }
          notifyListeners();
        case SearchReadyEvent(:final revision):
          startupMark('search-ready');
          searchReady = true;
          searchRevision = revision;
          notifyListeners();
        case WorkFailedEvent(:final message, :final cancelled, :final line):
          // A refresh that builds nothing must leave a trace: without this
          // line a refused or failed scan looks like a finished one (W56.T13).
          startupMark('scan-failed', {
            'message': message,
            'cancelled': cancelled,
          });
          if (cancelled) {
            status = 'Index rebuild cancelled';
            notifyListeners();
          } else if (showProgress || updateStatus) {
            _indexFailed = true;
            status = line ?? 'Index refresh failed: Try again.';
            unawaited(AppLog.instance?.record('index', message, null));
            notifyListeners();
          }
        case WorkDoneEvent():
          onStages(event.stageMillis);
          final indexed = indexedEvent;
          if (indexed != null) {
            // Every pass records parsing cost, including a zero-reuse fallback.
            final reuseNow = indexed.donorReuse;
            final index = indexed.index;
            unawaited(
              appendVaultTrace(opened, [
                {
                  'timestamp': DateTime.now().toUtc().toIso8601String(),
                  'event': 'indexed',
                  'trigger': showProgress ? 'manual' : 'auto',
                  'notes': index.notes.length,
                  'parsedNotes': indexed.parsedNotes,
                  'durationMs': indexed.durationMs,
                  'stageMillis': event.stageMillis,
                  'tasks': index.tasks.length,
                  'reusedNotes': reuseNow?.notes ?? 0,
                  'reusedDevices': reuseNow?.devices ?? 0,
                  'skippedDonors': reuseNow?.skipped ?? 0,
                  if (indexed.donorPublishError != null)
                    'errorMessage': indexed.donorPublishError,
                },
              ]).catchError((_) {}),
            );
          }
          break;
      }
    }
    if (indexedIndex != null) _removePageCopy(opened, generation);
  }

  /// Pre-worker path, kept for controllers built with an explicit [inspector]
  /// (tests) and for the storage-override open.
  Future<void> _scanInProcess(
    Vault opened, {
    required int generation,
    required int revision,
    required bool force,
    required bool showProgress,
    required bool updateStatus,
    void Function(int complete, int total)? onProgress,
  }) async {
    try {
      final built = await opened.rebuildIndex(
        inspector: inspector,
        force: force,
        syntaxOnly: syntaxOnlyScans && !force,
        deviceId: deviceId,
        isCancelled: () => _disposed || (showProgress && cancelRebuild),
        // Throttled here rather than in the callback so both paths tick at the
        // same rate — the worker path throttles worker-side, before the port.
        onProgress: (onProgress == null && !showProgress)
            ? null
            : (complete, total) {
                if (complete % 100 != 0 && complete != total) return;
                if (!_owns(opened, generation)) return;
                if (onProgress != null) {
                  onProgress(complete, total);
                  return;
                }
                _reportRebuildProgress(complete, total);
              },
      );
      _removePageCopy(opened, generation);
      if (!_owns(opened, generation)) return;
      // Notes and tasks first, as the worker path does: the checks and the
      // search build below read many files.
      index = _retainIndex(built);
      indexedRevision = revision;
      if (showProgress) {
        status = 'Indexed · ${built.notes.length} pages · building search…';
      }
      notifyListeners();
      unawaited(_reconcileTasks(built.tasks));
      final pkms = await _readPkms(
        opened,
        built,
        rebuildSearch: force,
        isCancelled: () => !_owns(opened, generation),
      );
      if (!_owns(opened, generation)) return;
      unawaited(_traceInProcessIndex(opened, built));
      validation = _retainValidation(pkms.report);
      searchIndex.replaceWith(pkms.search);
      searchReady = true;
      searchRevision++;
      if (showProgress) {
        status = 'Index rebuilt';
      } else if (updateStatus) {
        status = 'Indexed · ${pkms.report.summary()}';
      }
      notifyListeners();
    } on IndexBuildCancelled {
      if (_owns(opened, generation)) {
        status = 'Index rebuild cancelled';
        notifyListeners();
      }
    } catch (error) {
      if (_owns(opened, generation) && (showProgress || updateStatus)) {
        _indexFailed = true;
        status = failedLine('Index refresh failed', error);
        notifyListeners();
      }
    }
  }

  /// Removes the copy of the pages that older versions kept in the database
  /// for search. Once for an open vault, beside the scan: a failure waits for
  /// the next start.
  void _removePageCopy(Vault opened, int generation) {
    if (!_owns(opened, generation) || identical(_pageCopyRemoval, opened)) {
      return;
    }
    _pageCopyRemoval = opened;
    final activeEntry = entry;
    unawaited(() async {
      try {
        final db = activeEntry != null && databaseForVault != null
            ? await databaseForVault!(activeEntry)
            : await database;
        if (db == null || !_owns(opened, generation)) return;
        await db.removePageCopy(isCancelled: () => !_owns(opened, generation));
      } catch (error, stack) {
        // A vault closed meanwhile takes its database with it: no error.
        if (_owns(opened, generation)) {
          unawaited(AppLog.instance?.record('page-copy', error, stack));
        }
      }
    }());
  }

  Future<({PkmsValidationReport report, PkmsSearchIndex search})> _readPkms(
    Vault opened,
    VaultIndex built, {
    bool rebuildSearch = false,
    bool Function()? isCancelled,
  }) async {
    final timer = Stopwatch()..start();
    final report = await validatePkmsStorage(
      opened.storage,
      built,
      isCancelled: isCancelled,
    );
    // Surface unparseable task recurrence rules (rrule lives in the app layer,
    // not anthorum_core) into the same Problems report the UI already shows.
    report.problems.addAll(validateTaskRecurrences(built.tasks));
    report.problems.addAll(
      await leftoverProblems(
        opened.storage,
        scanned: built,
        onUnread: (path) => AppLog.instance?.record(
          'look for leftovers',
          FileSystemException('Not read', path),
          StackTrace.current,
        ),
      ).catchError((Object error, StackTrace stack) {
        AppLog.instance?.record('look for leftovers', error, stack);
        return <PkmsProblem>[];
      }),
    );
    opened.maintenance.stageMillis['validate'] = timer.elapsedMilliseconds;
    _recordArrivals(opened, built);
    final search = await opened.maintenance.buildSearch(
      built,
      rebuildSearch: rebuildSearch,
      isCancelled: isCancelled,
    );
    return (report: report, search: search);
  }

  /// Notes which deletions and held decisions reached this device. It reads
  /// every decision log, so at most once in ten minutes for a vault.
  void _recordArrivals(Vault opened, VaultIndex? scanned) {
    final device = deviceId;
    final now = _now();
    final last = _arrivalsRecorded;
    if (device == null ||
        (last != null &&
            identical(last.$1, opened) &&
            now.difference(last.$2).abs() < const Duration(minutes: 10))) {
      return;
    }
    _arrivalsRecorded = (opened, now);
    unawaited(
      recordArrived(
        opened.storage,
        device: device,
        scanned: scanned,
      ).then<void>(
        (_) {},
        onError: (Object error, StackTrace stack) {
          _arrivalsRecorded = null; // again after the next scan
          unawaited(AppLog.instance?.record('arrivals', error, stack));
        },
      ),
    );
  }

  Future<void> _traceInProcessIndex(Vault opened, VaultIndex built) =>
      appendVaultTrace(opened, [
        {
          'timestamp': DateTime.now().toUtc().toIso8601String(),
          'event': 'indexed',
          'trigger': 'auto',
          'notes': built.notes.length,
          'tasks': built.tasks.length,
          'parsedNotes': opened.maintenance.parsedNotes,
          'durationMs': opened.maintenance.durationMs,
          'stageMillis': Map.of(opened.maintenance.stageMillis),
        },
      ]).catchError((_) {});

  PkmsValidationReport _retainValidation(PkmsValidationReport next) {
    final current = validation;
    if (current == null) return next;
    current.problems
      ..clear()
      ..addAll(next.problems);
    return current;
  }

  void _publishCalendar(VaultIndex? source) {
    final feedPaths = {for (final event in feedEvents) event.path};
    calendar = [
      ...?source?.calendar.where((item) => !feedPaths.contains(item.notePath)),
      for (final event in feedEvents)
        CalendarItem(
          date: event.date,
          start: event.properties['start']?.toString(),
          kind: CalendarItemKind.dateRef,
          title:
              '${event.label}${source?.notesByPath[event.path]?.properties['source_status'] == 'changed' ? ' · changed' : ''}',
          notePath: event.path,
        ),
      for (final note in source?.notes ?? const <NoteRef>[])
        if (note.kind == 'event' &&
            note.date != null &&
            !feedPaths.contains(note.path))
          CalendarItem(
            date: note.date!,
            start: note.properties['start']?.toString(),
            kind: CalendarItemKind.dateRef,
            title: materializedEventLabel(note),
            notePath: note.path,
          ),
    ]..sort((a, b) => a.date.compareTo(b.date));
    calendarDayMarks =
        source?.calendarDayMarks ?? (daily: <String>{}, refs: <String>{});
    calendarDayMarks = (
      daily: calendarDayMarks.daily,
      refs: {
        ...calendarDayMarks.refs,
        ...calendar
            .where((e) => e.kind != CalendarItemKind.daily)
            .map((e) => e.date),
      },
    );
    _queueCalendarLink();
  }

  /// Takes deleted pages and their tasks out of [from]; true when it had any.
  bool _dropNotes(VaultIndex from, List<String> paths) {
    final gone = paths.where(from.notesByPath.containsKey).toSet();
    if (gone.isEmpty) return false;
    try {
      gone.forEach(from.notesByPath.remove);
      from.tasks.removeWhere((task) => gone.contains(task.notePath));
    } on UnsupportedError {
      return false; // an index without lists of its own: the scan brings one
    }
    return true;
  }

  VaultIndex _retainIndex(VaultIndex next) {
    // A page deleted while this scan ran must not come back for a moment.
    _dropNotes(next, recentWrites.deletedAfter(_scanStamp));
    // Bumped for every index assignment, including the in-place path below.
    // Anything derived from the index caches against this, and must not cache
    // against the index *object*: the whole point of retaining is that the
    // identity never changes, so `identical(index, cached)` would be true
    // forever and the cache would never invalidate.
    _indexChanged();
    // Every index assignment funnels through here, which makes this the one
    // place that can guarantee the resolver is never stale-or-absent while an
    // index exists. That matters because the callers that need it run inside
    // build: without a retained resolver they each construct a whole-vault one
    // per link (O(vault) per mention chip per repaint).
    linkResolver = LinkResolver(next.notes);
    // From `next`, never `index`: the retain path below mutates the *existing*
    // object in place, so reading `index` here would derive from pre-update
    // contents.
    _publishCalendar(next);
    _startAutoCluster(next);
    _readUse(next);
    unawaited(_inferExtensionsOnce(next));
    final current = index;
    if (current == null ||
        identical(current, next) ||
        current.version != next.version) {
      return next;
    }
    current.notesByPath
      ..clear()
      ..addAll(next.notesByPath);
    current.backlinksByTarget
      ..clear()
      ..addAll(next.backlinksByTarget);
    current.attachmentBacklinksByPath
      ..clear()
      ..addAll(next.attachmentBacklinksByPath);
    current.problems
      ..clear()
      ..addAll(next.problems);
    current.tasks
      ..clear()
      ..addAll(next.tasks);
    current.issues
      ..clear()
      ..addAll(next.issues);
    current.issueLines
      ..clear()
      ..addAll(next.issueLines);
    // This scan began before these were written: their new tasks stay in view.
    recentWrites.writtenAfter(_scanStamp).forEach(showWrittenTasks);
    current.viewsChanged();
    return current;
  }
}
