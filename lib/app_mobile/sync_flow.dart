part of '../app_mobile.dart';

extension _SyncFlow on _HomeScreenState {
  Future<void> _syncNow({String trigger = 'manual', bool prompt = true}) async {
    try {
      await workspace.syncNow(trigger: trigger);
    } on WorkspaceSyncNotConfigured {
      if (prompt) await _showSyncSettings();
    }
  }

  Future<bool> _showSyncSettings() async {
    if (workspace.syncing) {
      showSnack(context, 'Sync already in progress');
      return false;
    }
    final vaultId = vaultRegistry?.activeId;
    final opened = vault;
    var cfg =
        await NextcloudConfig.load(vaultId: vaultId) ??
        cloud ??
        (opened == null
            ? null
            : (await readNextcloudHint(opened.storage))?.toConfig()) ??
        await NextcloudConfig.load();
    if (!mounted) return false;
    while (true) {
      if (!mounted) return false;
      if (workspace.syncing) {
        showSnack(context, 'Sync already in progress');
        return false;
      }
      final saved = await showDialog<NextcloudConfig>(
        context: context,
        builder: (context) => NextcloudConnectDialog(config: cfg),
      );
      if (saved == null || !mounted) return false;
      cfg = saved;
      final opened = vault;
      final registry = vaultRegistry;
      if (opened == null || registry == null) return false;
      try {
        final local = await inspectLocalSync(opened);
        final remote = await NextcloudSync(saved).inspectRemoteVault();
        if (!mounted) return false;
        if (remote.kind == RemoteVaultKind.nonVault) {
          await _showNextcloudSetupError(
            'This cloud folder contains files but is not an Anthorum vault. Choose another folder.',
          );
          continue;
        }
        final mode = await _confirmInitialSync(local, remote);
        if (mode == null || !mounted) return false;
        await registry.setCloud(registry.active, saved);
        if (!mounted) return false;
        // The first sync is long; ask for notifications so it shows.
        unawaited(_askKeepSyncingOnce());
        _rebuild(() {
          cloud = saved;
          status = 'Nextcloud connected · starting initial sync';
        });
        final connected = await workspace.syncNow(
          trigger: 'setup',
          configOverride: saved,
          initialMode: mode,
        );
        if (!connected) return false;
        _rebuild(() {
          status = 'Nextcloud connected';
        });
        _startCloudPolling();
        return true;
      } catch (error) {
        if (!mounted) return false;
        await _showNextcloudSetupError(friendlySyncError(error));
      }
    }
  }

  Future<InitialSyncMode?> _confirmInitialSync(
    LocalSyncInspection local,
    RemoteVaultInspection remote,
  ) async {
    final localHasData = local.hasUserContent;
    final remoteHasData =
        remote.kind == RemoteVaultKind.validVault && remote.userFileCount > 0;
    final mode = initialSyncModeFor(
      localHasData: localHasData,
      remoteHasData: remoteHasData,
    );
    final (title, message, action) = switch ((localHasData, remoteHasData)) {
      (false, false) => (
        'Start new cloud sync?',
        'Both vaults are empty. Anthorum will create the cloud folder and upload the starter vault.',
        'Start sync',
      ),
      (true, false) => (
        'Upload local vault?',
        'The local vault has ${local.userFileCount} user files and the cloud folder is empty.',
        'Upload local vault',
      ),
      (false, true) => (
        'Use cloud vault?',
        'The cloud vault has ${remote.userFileCount} user files. Anthorum will download them and replace only untouched starter notes.',
        'Use cloud vault',
      ),
      (true, true) => (
        'Merge both vaults?',
        'Unique files will copy both ways. Different files at the same path become conflicts; nothing is deleted.',
        'Safe merge',
      ),
    };
    final confirmed = await showConfirmDialog(
      context,
      title: title,
      message: message,
      confirmLabel: action,
      barrierDismissible: false,
    );
    return confirmed ? mode : null;
  }

  Future<void> _showNextcloudSetupError(String message) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Nextcloud not connected'),
      content: Text(message),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Back to setup'),
        ),
      ],
    ),
  );

  Future<void> _showSyncDashboard() async {
    // A conflict may have self-healed on disk since the last sync without
    // this screen's data being refreshed; catch it up before showing.
    await workspace.refreshSyncConflicts();
    if (!mounted) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => SyncDashboardScreen(
          load: _loadSyncDashboard,
          onSync: () => _syncNow(),
          onConfigure: _showSyncSettings,
          onResolve: _resolveSyncConflict,
          onResolveAll: _resolveAllSyncConflicts,
          remoteNameOf: _conflictOtherSide,
          onCopyDiagnostics: _copySyncDiagnostics,
          onDevices: _showSyncOverview,
          onLive: _setLiveOn,
        ),
      ),
    );
  }

  Future<SyncDashboardData> _loadSyncDashboard() async {
    final v = vault;
    if (v == null) {
      final active = _activeRegistryEntry;
      final error = syncError ?? (status == 'Opening vault...' ? null : status);
      return SyncDashboardData(
        storageName: active?.name ?? 'Vault not open',
        storageLocation: vaultEntryLocation(active) ?? '',
        cloud: active?.cloud ?? cloud,
        syncing: syncing,
        stage: syncStage == null ? null : syncStageLabel(syncStage!),
        error: error,
        result: lastSync,
        lastSyncAt: lastSyncAt,
        vaultOpen: false,
        desktopManaged: false,
        storageHealthy: false,
        conflicts: const [],
        events: const [],
      );
    }
    const tracePath = '.anthorum/sync_trace.jsonl';
    final events = <Map<String, Object?>>[];
    final local = await deviceLocalStorage(v.storage);
    if (await local.exists(tracePath)) {
      for (final line in (await local.readText(tracePath)).split('\n')) {
        if (line.trim().isEmpty) continue;
        try {
          events.add((jsonDecode(line) as Map).cast<String, Object?>());
        } catch (_) {}
      }
    }
    final entry = vaultRegistry!.active;
    final healthy = storageHealthy ?? await workspace.probeStorage();
    final hint = await _cloudHintFor(entry, v);
    return SyncDashboardData(
      storageName: entry.name,
      storageLocation: switch (entry.storageKind) {
        'android-tree' => entry.treeUri ?? entry.name,
        'app-local' => 'App storage',
        _ => entry.path,
      },
      backupPath: await _existingBackup(entry.backupPath),
      cloud: cloud,
      syncing: syncing,
      stage: syncStage == null ? null : syncStageLabel(syncStage!),
      error: syncError,
      result: lastSync,
      lastSyncAt: lastSyncAt,
      vaultOpen: true,
      desktopManaged:
          _localVaultDirectory != null &&
          isNextcloudManagedVault(_localVaultDirectory!),
      storageHealthy: healthy,
      conflicts: syncConflicts,
      events: events.reversed.toList(),
      pairedDevices: entry.peers.length,
      liveOn: entry.peers.isEmpty ? null : await readLiveOn(v.storage),
      cloudHint: hint,
      cloudVia: hint == null ? null : cloudHintVia(hint, entry.peers),
    );
  }

  /// The vault's Nextcloud hint when this device has no server of its own.
  Future<NextcloudHint?> _cloudHintFor(VaultEntry entry, Vault opened) async {
    if (cloud?.isReady ?? false) return null;
    final cached = _cloudHintCache;
    final now = DateTime.now();
    if (cached != null &&
        cached.vaultId == entry.id &&
        now.difference(cached.at) < const Duration(seconds: 10)) {
      return cached.hint;
    }
    final hint = await readNextcloudHint(opened.storage);
    _cloudHintCache = (vaultId: entry.id, at: now, hint: hint);
    return hint;
  }

  /// Nextcloud, or the paired device a conflict came from.
  String _conflictRemoteName(String? peerId) => conflictRemoteName(
    peerId: peerId,
    cloudReady: cloud?.isReady ?? false,
    webDav: cloud?.isWebDav ?? false,
    peers: {
      for (final peer in vaultRegistry?.active.peers ?? const <PeerEntry>[])
        peer.nodeId: peer.name,
    },
  );

  String _conflictOtherSide(SyncConflict conflict) => conflict.local
      ? 'another app or device'
      : _conflictRemoteName(conflict.peerId);

  Future<void> _resolveAllSyncConflicts(
    SyncConflictResolution resolution,
  ) async {
    final pending = workspace.syncConflicts.length;
    if (pending == 0) return;
    final keepingLocal = resolution == SyncConflictResolution.keepLocal;
    final names = {
      for (final conflict in workspace.syncConflicts)
        _conflictOtherSide(conflict),
    };
    final remote = names.length == 1 ? names.single : 'the other side';
    final confirmed = await showConfirmDialog(
      context,
      title: 'Resolve $pending conflicts?',
      message: keepingLocal
          ? "This sends this device's copy of $pending files, replacing what "
                'is on $remote. Anything the other side added to them is lost.'
          : 'This overwrites this device\'s copy of $pending files with what '
                'is on $remote. Anything you changed here is lost.',
      confirmLabel: 'Resolve $pending',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    final resolved = await workspace.resolveAllConflicts(resolution);
    if (!mounted) return;
    final left = workspace.syncConflicts.length;
    showSnack(
      context,
      left == 0
          ? 'Resolved $resolved conflicts'
          : 'Resolved $resolved; $left still need review',
    );
  }

  Future<void> _resolveSyncConflict(SyncConflict conflict) async {
    final v = vault;
    if (v == null) return;
    if (note == conflict.path && dirty && !await _save(syncAfter: false)) {
      if (mounted) showSnack(context, 'Could not save the open note.');
      return;
    }
    final localBytes = await v.storage.exists(conflict.path)
        ? await v.storage.readBytes(conflict.path)
        : null;
    // The record decides whether a remote side exists at all; the snapshot of a
    // deleted remote must never be presented as "the Nextcloud version".
    final remoteBytes = conflictRemoteBytesToShow(
      conflict,
      conflict.remoteSnapshot == null
          ? null
          : await v.storage.readBytes(conflict.remoteSnapshot!),
    );
    if (!mounted) return;
    final decision = await showDialog<ConflictDecision>(
      context: context,
      builder: (context) => SyncConflictDialog(
        path: conflict.path,
        localText: conflict.isText ? conflictText(localBytes) : null,
        remoteText: conflict.isText ? conflictText(remoteBytes) : null,
        localBytes: localBytes?.length,
        remoteBytes: remoteBytes?.length,
        remoteExists: conflict.remoteExists,
        readsAsPage: (text) => typstReadsPage(v.storage, conflict.path, text),
        localTime: conflict.localModified,
        remoteTime: conflict.remoteModified,
        remoteName: _conflictOtherSide(conflict),
      ),
    );
    if (decision != null) {
      try {
        final resolved = await workspace.resolveConflict(
          conflict,
          decision.resolution,
          mergedText: decision.text,
          shown: remoteBytes,
        );
        // The card with the reason is at the top of the page, out of sight
        // from the row that was tapped.
        if (!resolved && mounted) {
          showSnack(context, workspace.syncError ?? 'Conflict not resolved.');
        }
      } catch (error) {
        if (mounted) {
          _rebuild(() => syncError = friendlySyncError(error));
          showSnack(context, friendlySyncError(error));
        }
      }
    }
  }

  Future<void> _copySyncDiagnostics() async {
    final v = vault;
    if (v == null) return;
    const path = '.anthorum/sync_trace.jsonl';
    final local = await deviceLocalStorage(v.storage);
    final trace = await local.exists(path)
        ? await local.readText(path)
        : 'No sync trace is available.\n';
    // A hung run never finishes, so the trace file is never written for it;
    // surface the live state up front so a stuck sync is still diagnosable.
    final state =
        'state: syncing=$syncing stage=${syncStage ?? '-'} '
        'lastSyncAt=${lastSyncAt ?? '-'}\n\n';
    final appLogFile = AppLog.instance?.file;
    final appLog = appLogFile != null && await appLogFile.exists()
        ? await appLogFile.readAsString()
        : 'No app errors recorded.\n';
    final text = redactHomePaths(
      'Anthorum ${await appVersion()}\n'
      'Platform: ${Platform.operatingSystem}\n'
      '$state== sync_trace.jsonl\n$trace\n== app_log.jsonl\n$appLog',
      Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'],
    );
    if (!mounted) return;
    // A phone clipboard cannot carry half a megabyte usefully (#45).
    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(
      ShareParams(
        files: [
          XFile.fromData(
            Uint8List.fromList(utf8.encode(text)),
            mimeType: 'text/plain',
            name: 'anthorum-diagnostics.txt',
          ),
        ],
        fileNameOverrides: const ['anthorum-diagnostics.txt'],
        subject: 'Anthorum diagnostics',
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  }
}
