part of 'workspace_controller.dart';

/// Once per start: later folders are this app's own.
var _openCopiesSwept = false;

extension _WorkspaceVaultOpen on WorkspaceController {
  void _close(String message, {NextcloudConfig? nextCloud}) {
    // The search file is a cache; a vault that vanished mid-close just loses it.
    _workerShutdowns.add(flushSearch().catchError((_) {}));
    _vaultGeneration++;
    _stopWork();
    _indexPending = false;
    _forgetShown();
    feedEvents = [];
    _calendars = {};
    _calendarsUnread = true;
    _calendarsDamaged = false;
    _changedCalendars = null;
    kindRegistry.value = const {};
    ontologyDomains.value = const [];
    vault = null;
    entry = null;
    note = null;
    index = null;
    _openingTasks = [];
    // Tied to the index it was built from — a closed vault must not leave a
    // resolver behind that still answers for the old one.
    linkResolver = null;
    _publishCalendar(null);
    validation = null;
    searchIndex = PkmsSearchIndex.empty();
    searchReady = false;
    searchRevision = 0;
    helperSource = '';
    typstPackageFiles = const {};
    typstPackagesReady = false;
    bibliographySource = '';
    zoteroBibSource = '';
    projectBibSources = const {};
    projectBibsUnread = false;
    mergedReading = const [];
    cloud = nextCloud;
    lastSync = null;
    syncConflicts = const [];
    syncReviews = const [];
    lastSyncAt = null;
    lastPollAt = null;
    _lastAutosaveSyncAt = null;
    _firstTransientFailureAt = null;
    _transientFailures = 0;
    syncError = null;
    // Not known: "false" said "Folder access unavailable" while a big vault
    // was still opening.
    storageHealthy = null;
    _setDirty(false);
    savedRevision = editRevision;
    indexedRevision = editRevision;
    recentWrites.clear();
    _knownOnDisk.clear();
    lastEditAt = null;
    source = '';
    status = message;
    notifyListeners();
  }

  /// Ends the timers, the worker and the running work of the vault that is
  /// open. Closing and switching both start with it.
  void _stopWork() {
    _stopVaultWatch();
    _pageRequests?.close();
    _mountFetcher = null;
    _feedFlight = null;
    _eventCreates.clear();
    _cancelTimers();
    _feedTimer?.cancel();
    _calendarLinkTimer?.cancel();
    _shutdownWorker();
    _noteMutations.clear();
    _noteMutationVersions.clear();
    _mutationRefreshFuture = null;
    _rescanQueued = false;
    if (_foregroundGeneration != null) {
      _foregroundGeneration = null;
      unawaited(_stopSyncForeground());
    }
    syncing = false;
    syncStage = null;
    rebuilding = false;
    rebuildProgress = null;
  }

  /// What was derived from the vault that was open: the next one must not
  /// show it, nor count its own as done.
  void _forgetShown() {
    recentNotePaths.clear();
    projectBibsUnread = false;
    // Not earlier: a page of one is still saved through it.
    mounts = const [];
    groupReadOnly = false;
    _mountPaths = const {};
    _autoClusterStarted = false;
    _clusterSnapshot = null;
    _clusterNames = const {};
    communities = null;
    _derivedRevision = -1;
    githubConflicts = [];
    calendarLink = null;
    calendarLinkError = null;
  }

  /// Saves the open page before it leaves the screen with its vault. What the
  /// vault does not take waits in the app's own folder. False when another
  /// vault is being opened by now, or when nothing took the text: then the page
  /// stays.
  Future<bool> _saveLeaving(int generation) async {
    flushEditor?.call();
    for (var tries = 0; dirty && note != null && tries < 3; tries++) {
      // A folder that does not answer must not hold back the next vault.
      await save(syncAfter: false);
      if (_disposed || generation != _vaultGeneration) return false;
      flushEditor?.call();
      if (saveUnanswered) break;
    }
    if (!keepUnsaved()) {
      _stayHere(generation);
      return false;
    }
    _cancelTimers();
    return true;
  }

  /// The other vault does not open: the page here holds text that no folder
  /// takes.
  void _stayHere(int generation) {
    final opened = vault, here = entry;
    if (opened == null || here == null) return;
    _indexPending = false;
    _startVaultWatch(opened, here.storage, generation);
    _startPageRequests(opened, here.storage, generation);
    startCloudPolling();
    // Reading the role again was perhaps due.
    unawaited(_lookAtRole());
    // Its worker ended, and perhaps its first scan.
    unawaited(refreshIndex(always: true));
    if (!(_autosave?.isActive ?? false)) {
      _autosave = Timer(saveRetry, () {
        if (dirty) unawaited(save());
      });
    }
    notifyListeners();
  }

  Future<void> _openVault(
    VaultEntry next, {
    String? trigger,
    VaultStorage? storage,
  }) async {
    startupMark('open-start', {'trigger': trigger});
    for (var tries = 0; !keepUnsaved(); tries++) {
      // The page here holds text that no folder takes: its vault stays.
      if (tries == 3) return;
      await save(syncAfter: false);
      if (_disposed) return;
    }
    final generation = ++_vaultGeneration;
    _stopWork();
    // Its save waits for the new folder, and the app may be closed meanwhile.
    keepUnsaved();
    _pollInFlight = false;
    _indexPending = true;
    _indexFailed = false;
    try {
      final opened = Vault.withStorage(
        CompositeVaultStorage(storage ?? next.storage, {}),
      );
      flushStartupTraceWhenReady(opened);
      await opened.ensureCreated(
        createIfMissing:
            next.storageKind != 'android-tree' &&
            !vaultNeedsAndroidTreeMigration(next),
      );
      if (_disposed || generation != _vaultGeneration) return;
      final todayInstant = _now();
      final today = await opened.todayNote(todayInstant);
      if (_disposed || generation != _vaultGeneration) return;
      final loadedFiles = <String, Uint8List>{};
      for (final asset
          in (await AnthorumAssets.load()).managedVaultFiles.entries) {
        if (_disposed || generation != _vaultGeneration) return;
        final bytes = await opened.storage.readBytes(asset.key);
        loadedFiles[asset.key] = bytes;
        loadedFiles['/${asset.key}'] = bytes;
      }
      if (_disposed || generation != _vaultGeneration) return;
      // Known before the vault shows: what is shared with the app at this
      // moment must not go into a page that takes no text. Not readable now:
      // read again with the mounts.
      var reads = false;
      try {
        reads = await _readsGroup(opened);
      } on Object catch (error, stack) {
        AppLog.instance?.record('read who is in the vault', error, stack);
      }
      if (_disposed || generation != _vaultGeneration) return;
      // Typed while the new folder was looked at: it belongs to that page.
      if (!await _saveLeaving(generation)) return;
      // Fast path: assign what a handful of reads can give us right away so
      // the UI is usable immediately, instead of waiting on a full index +
      // search-index rebuild (thousands of sequential reads on SAF vaults).
      feedEvents = [];
      _calendars = {};
      _calendarsUnread = true;
      _calendarsDamaged = false;
      _changedCalendars = null;
      _forgetShown();
      groupReadOnly = reads;
      vault = opened;
      entry = next;
      // The page of the vault before is not one of this vault: it leaves the
      // screen, and no page takes text until today's is read.
      note = null;
      source = '';
      index = null;
      _usedInPages = const {};
      _extensionChoices = const {};
      _aiSetUp = _linksWait = false;
      typstPackagesReady = false;
      typstPackageFiles = const {};
      _mountWarning = null;
      cloud = next.cloud;
      lastSync = null;
      syncConflicts = const [];
      syncReviews = const [];
      lastSyncAt = null;
      lastPollAt = null;
      _lastAutosaveSyncAt = null;
      _firstTransientFailureAt = null;
      _transientFailures = 0;
      syncError = null;
      storageHealthy = null;
      savedRevision = editRevision;
      indexedRevision = editRevision;
      recentWrites.clear();
      _knownOnDisk.clear();
      lastEditAt = null;
      _setDirty(false);
      // A file that does not come back stays for the next start.
      final textBack = _textBack = _bringBackUnsaved(
        opened,
        next.id,
      ).catchError((Object _) {});
      _mountedTextBack = null;
      notifyListeners();
      await textBack;
      if (_disposed || generation != _vaultGeneration) return;
      kindRegistry.value = const {};
      ontologyDomains.value = const [];
      await reloadKindRegistry();
      await reloadClusterSnapshot();
      if (!_owns(opened, generation)) return;
      // The worker owns the production index cache. Decoding the complete
      // compressed index here duplicates its work and can stall the root
      // isolate before the editor is usable; in-process callers still retain
      // the warm-cache fast path.
      final cached = _useWorker ? null : await opened.loadIndex();
      final loaded =
          cached?.notesByPath.keys.any((p) => p.startsWith('ext/')) == true
          ? null
          : cached;
      if (_disposed || generation != _vaultGeneration) return;
      index = loaded;
      _openingTasks =
          loaded == null &&
              cached != null &&
              cached.version == kVaultIndexVersion
          ? localTasks(cached)
          : [];
      if (loaded != null) {
        _readUse(loaded);
        _startAutoCluster(loaded);
      }
      // Not via _retainIndex — a new vault must not inherit the previous one's
      // index object. But the resolver still has to exist from the moment the
      // index does: this is the fast path, so the editor starts rendering
      // mention chips well before the first scan finishes, and until now
      // linkResolver stayed null for all of that window.
      linkResolver = index == null ? null : LinkResolver(index!.notes);
      _publishCalendar(loaded);
      validation = null;
      searchIndex = PkmsSearchIndex.empty();
      searchReady = false;
      searchRevision = 0;
      helperSource = await opened.storage.readText(Vault.helperPath);
      if (_disposed || generation != _vaultGeneration) return;
      typstPackageFiles = loadedFiles;
      bibliographySource = await opened.storage.exists(Vault.bibliographyPath)
          ? await opened.storage.readText(Vault.bibliographyPath)
          : '';
      if (_disposed || generation != _vaultGeneration) return;
      zoteroBibSource = await opened.storage.exists(Vault.zoteroBibPath)
          ? await opened.storage.readText(Vault.zoteroBibPath)
          : '';
      if (_disposed || generation != _vaultGeneration) return;
      projectBibSources = await loadProjectBibliographies(
        opened.storage,
        onUnread: () => projectBibsUnread = true,
      );
      if (_disposed || generation != _vaultGeneration) return;
      syncConflicts = await loadSyncConflicts(opened);
      syncReviews = await waitingSyncReviews(opened.storage);
      if (_disposed || generation != _vaultGeneration) return;
      await _finishRenamedFiles(opened, generation);
      if (_disposed || generation != _vaultGeneration) return;
      final initialRead = await readNoteSnapshot(today);
      startupMark('today-readable');
      if (_disposed || generation != _vaultGeneration) return;
      // Not when another page was opened meanwhile.
      if (note == null) {
        note = today;
        source = initialRead.source;
      }
      status = _mountWarning ?? 'Box opened — indexing…';
      notifyListeners();
      startupMark('fast-path-done');
      _startVaultWatch(opened, storage ?? next.storage, generation);
      unawaited(_loadVendoredPackages(opened, generation));
      moduleUpdates.clear();
      if (onDevice) {
        unawaited(checkModuleUpdates(automatic: true));
      }
      if (inspector == null) {
        unawaited(refreshCalendarFeeds(force: true));
        _feedTimer = Timer.periodic(
          const Duration(hours: 1),
          (_) => unawaited(refreshCalendarFeeds()),
        );
      }
      unawaited(_sweepSafBackups(opened));
      if (onDevice && !_openCopiesSwept) {
        _openCopiesSwept = true;
        unawaited(sweepOpenCopies());
      }
      unawaited(reloadReadingState(opened: opened, generation: generation));
      if (_useWorker && storage == null) {
        final worker = await VaultWorkerClient.spawn(
          entry: next,
          deviceId: deviceId,
        );
        if (!_owns(opened, generation)) {
          await worker.dispose();
          return;
        }
        _worker = worker;
      }
      // No usable cache on disk: this open faces a full Typst pass over the
      // whole vault unless another device's index donor is already here.
      final coldIndex = _useWorker
          ? !await opened.storage.exists(Vault.indexPath)
          : index == null || index!.version != kVaultIndexVersion;
      Future<void>? firstSync;
      if (next.cloud?.isReady ?? false) {
        if (trigger != null) {
          firstSync = syncNow(trigger: trigger);
          unawaited(firstSync);
        }
      }
      // Gates itself: an account, or a Nextcloud Desktop folder (revisions).
      startCloudPolling();
      // Heavy index + search-index build runs in the background, using the
      // on-disk cache/fingerprints (force: false) so it's much faster than a
      // full rebuild.
      //
      // A cold index waits for that first sync, because the sync is what
      // carries the peers' donors. Started in parallel it would read an empty
      // donor directory and spend ~17 minutes re-querying Typst for notes
      // another device already inspected. The UI is already usable from the
      // fast path above, so the wait costs nothing visible. whenComplete, not
      // then: a failed sync must still leave the vault indexed.
      // A storage override can't be rebuilt from `next` inside the isolate, so
      // that (test-only) path stays in-process.
      // One startup scan, after the mounts load so it covers them: started
      // beside reloadMounts, the mount rescan queued a second full pass on
      // every launch (A24, 2026-11-29: 4.8 s + 6.4 s).
      final mountsLoaded = reloadMounts(rescan: false);
      _mountedTextBack = () async {
        try {
          await mountsLoaded;
          if (!_owns(opened, generation)) return;
          await _bringBackUnsaved(opened, next.id, mounted: true);
        } on Object catch (error, stack) {
          AppLog.instance?.record('read the repositories', error, stack);
        }
      }();
      unawaited(() async {
        await mountsLoaded;
        if (!_owns(opened, generation)) return;
        // The mounts this open found; one added while the scan runs refreshes
        // through its own add path.
        final githubMounts = [
          for (final mount in mounts)
            if (mount.source.kind == 'github') mount,
        ];
        if (coldIndex && firstSync != null) {
          try {
            await firstSync;
          } catch (_) {
            // The startup scan also proceeds after a failed sync.
          }
          if (!_owns(opened, generation)) return;
          await _activeScan;
          if (!_owns(opened, generation)) return;
          if (_mountPaths.isNotEmpty ||
              index == null ||
              index!.version != kVaultIndexVersion) {
            await _scan(opened, generation: generation, showProgress: true);
          }
        } else {
          await _scan(opened, generation: generation, showProgress: true);
        }
        if (!_owns(opened, generation)) return;
        unawaited(
          _finishLeftRenames(opened, generation).then(
            (_) =>
                _startPageRequests(opened, storage ?? next.storage, generation),
          ),
        );
        for (final mount in githubMounts) {
          unawaited(refreshMount(mount, automatic: true));
        }
      }());
    } catch (error) {
      if (!_disposed && generation == _vaultGeneration) {
        if (!await _saveLeaving(generation)) return;
        close(failedLine(kOpenFailed, error), nextCloud: next.cloud);
      }
    }
  }

  /// A second try, a moment later: what is missing here is missing until the
  /// vault is opened again.
  static Future<T> _again<T>(Future<T> Function() read) async {
    try {
      return await read();
    } on Object {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      return read();
    }
  }

  Future<void> _loadVendoredPackages(Vault opened, int generation) async {
    final loadedFiles = <String, Uint8List>{};
    // Load user-vendored Typst packages (e.g. @preview/<name>:<ver> dropped
    // into _system/packages/<name>/<ver>/...) so notes can import them.
    // Managed tylog files are loaded afterward and take precedence on any
    // key collision. Walk one directory level at a time for SAF vaults.
    var hasPackages = false;
    try {
      hasPackages = await _again(
        () => opened.storage.exists('_system/packages'),
      );
    } catch (_) {
      // Treat an unreadable package directory like unreadable package files.
    }
    if (hasPackages) {
      if (_disposed || generation != _vaultGeneration) return;
      final directories = <String>['_system/packages'];
      while (directories.isNotEmpty) {
        final dir = directories.removeLast();
        List<VaultStorageEntry> entries;
        try {
          entries = await _again(() => opened.storage.list(path: dir));
          if (_disposed || generation != _vaultGeneration) return;
        } catch (_) {
          continue;
        }
        for (final entry in entries) {
          if (entry.isDirectory) {
            directories.add(entry.path);
            continue;
          }
          try {
            final bytes = await _again(
              () => opened.storage.readBytes(entry.path),
            );
            if (_disposed || generation != _vaultGeneration) return;
            loadedFiles[entry.path] = bytes;
            loadedFiles['/${entry.path}'] = bytes;
          } catch (_) {
            // Skip unreadable vendored package files; don't abort open.
          }
        }
      }
    }
    if (!_owns(opened, generation)) return;
    // Not the files as they were when the box opened: a sync may have brought
    // others meanwhile.
    loadedFiles.addAll(typstPackageFiles);
    typstPackageFiles = loadedFiles;
    typstPackagesReady = true;
    notifyListeners();
  }

  /// What the preview and the PDF are made with, after a sync changed [paths].
  Future<void> _reloadTypstFiles(
    Vault opened,
    int generation,
    Set<String> paths,
  ) async {
    final changed = <String, Uint8List?>{};
    for (final path in paths) {
      try {
        final bytes = await opened.storage.exists(path)
            ? await _again(() => opened.storage.readBytes(path))
            : null;
        if (!_owns(opened, generation)) return;
        if (path == Vault.bibliographyPath) {
          bibliographySource = utf8.decode(bytes ?? const []);
        } else if (path == Vault.zoteroBibPath) {
          zoteroBibSource = utf8.decode(bytes ?? const []);
        } else {
          changed[path] = changed['/$path'] = bytes;
        }
        if (path == Vault.helperPath && bytes != null) {
          helperSource = utf8.decode(bytes);
        }
      } catch (error, stack) {
        // The one before stays until the box is opened again.
        unawaited(AppLog.instance?.record('read $path again', error, stack));
      }
    }
    // On the files as they are now: opening the box may have read more meanwhile.
    typstPackageFiles = {
      for (final MapEntry(:key, :value) in typstPackageFiles.entries)
        if (!changed.containsKey(key)) key: value,
      for (final MapEntry(:key, :value) in changed.entries) key: ?value,
    };
    notifyListeners();
  }

  Future<void> _reloadClusterSnapshot() async {
    final opened = vault;
    Map<String, List<String>>? snapshot;
    try {
      if (opened != null &&
          await opened.storage.exists('_system/clusters/snapshot.json')) {
        final json =
            jsonDecode(
                  await opened.storage.readText(
                    '_system/clusters/snapshot.json',
                  ),
                )
                as Map;
        final raw = json['clusters'];
        if (json['schema'] == 1 &&
            raw is Map &&
            raw.entries.every(
              (e) =>
                  e.key is String &&
                  e.value is List &&
                  (e.value as List).every((tag) => tag is String),
            )) {
          snapshot = {
            for (final e in raw.entries)
              e.key as String: (e.value as List).cast<String>(),
          };
        }
      }
    } catch (error, stack) {
      snapshot = null; // Malformed snapshot: fall back to computing.
      unawaited(AppLog.instance?.record('read the groups', error, stack));
    }
    final names = opened == null
        ? const <String, String>{}
        : await _readClusterNames(opened);
    if (identical(vault, opened)) {
      _clusterSnapshot = snapshot;
      _clusterNames = names;
    }
  }

  /// Re-reads `_system/clusters/names.json` (schema {"schema": 1, "names": ...})
  /// into memory. Kept alongside [reloadClusterSnapshot] so a user rename stays
  /// in sync with the snapshot. Malformed or unreadable data falls back to {}.
  Future<Map<String, String>> _readClusterNames(Vault opened) async {
    try {
      final json = await readSettingsMap(
        opened.storage,
        '_system/clusters/names.json',
        schema: 1,
      );
      final raw = json?['names'];
      if (raw is Map) {
        return {
          for (final e in raw.entries)
            if (e.key is String && e.value is String)
              e.key as String: e.value as String,
        };
      }
    } catch (error, stack) {
      unawaited(
        AppLog.instance?.record('read the names of groups', error, stack),
      );
    }
    return const {};
  }

  void _startAutoCluster(VaultIndex current) {
    if (!autoCluster || _autoClusterStarted) return;
    _autoClusterStarted = true;
    unawaited(_autoClusterIfStale(current));
  }

  // shortcut: phones skip automatic clustering to avoid concurrent writes to synced vaults.
  Future<void> _autoClusterIfStale(VaultIndex current) async {
    final opened = vault;
    final generation = _vaultGeneration;
    if (opened == null) return;
    try {
      var stale = true;
      if (await opened.storage.exists('_system/clusters/snapshot.json')) {
        try {
          final snapshot = ClusterSnapshot.fromJson(
            jsonDecode(
                  await opened.storage.readText(
                    '_system/clusters/snapshot.json',
                  ),
                )
                as Map,
          );
          stale =
              DateTime.now().toUtc().difference(
                DateTime.parse(snapshot.generatedAt).toUtc(),
              ) >
              const Duration(hours: 24);
        } on Object {
          stale = true;
        }
      }
      if (stale && _owns(opened, generation)) {
        await runClusterStep(opened.storage, current, now: DateTime.now());
        await reloadClusterSnapshot();
        await refreshDerived();
      }
    } catch (_) {
      // Automatic clustering is best-effort; the Incoming action can retry.
    }
  }

  Future<void> _runIdleMaintenance() async {
    if (_disposed || _copyingVault) return;
    if (dirty) return;
    if (lastEditAt != null &&
        _now().difference(lastEditAt!) < const Duration(seconds: 3)) {
      queueCloudSync();
      return;
    }
    if (syncing) {
      _cloudAutosave = Timer(const Duration(seconds: 1), _runIdleMaintenance);
      return;
    }
    if ((cloud?.isReady ?? false) && !SyncWhen.instance.holds(entry?.id)) {
      // Conflicted paths are skipped per-path by the sync loop; see pollTick.
      await syncNow(trigger: 'autosave');
      return;
    }
    await refreshIndex();
  }

  Future<void> _sweepSafBackups(Vault opened) =>
      sweepVaultLeftovers(opened.storage);

  void _cancelTimers() {
    _githubPushTimer?.cancel();
    _roleAgain?.cancel();
    _autosave?.cancel();
    _autosaveLatest?.cancel();
    _autosaveLatest = null;
    _cloudAutosave?.cancel();
    _pageCheckTimer?.cancel();
    _pacedScan?.cancel();
    _pacedScan = null;
    _restedScanAsked = false;
    _restedScanRan = false;
    _lastScanEndedAt = null;
    stopCloudPolling();
  }

  /// The worker, or a new one when it died: a crash must not end indexing and
  /// search until the vault is opened again. Null while the vault has none.
  Future<VaultWorkerClient?> _livingWorker() {
    final worker = _worker;
    if (worker == null || !worker.stopped) return Future.value(worker);
    return _workerRestart ??= _restartWorker(
      worker,
    ).whenComplete(() => _workerRestart = null);
  }

  Future<VaultWorkerClient?> _restartWorker(VaultWorkerClient dead) async {
    unawaited(
      AppLog.instance?.record('vault-worker', 'stopped; starting again', null),
    );
    _workerShutdowns.add(dead.dispose());
    final next = await VaultWorkerClient.spawn(
      entry: entry!,
      deviceId: deviceId,
    );
    if (identical(_worker, dead)) return _worker = next;
    _workerShutdowns.add(next.dispose());
    return _worker;
  }

  void _shutdownWorker() {
    final worker = _worker;
    _worker = null;
    _indexing = false;
    if (worker != null) _workerShutdowns.add(worker.dispose());
  }
}
