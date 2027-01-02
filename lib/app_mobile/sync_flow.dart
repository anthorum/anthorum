import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_ui/ds/guarded.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_version.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import '../diagnostics/redact.dart';
import 'package:anthorum_ui/ds/dialogs.dart';
import 'package:anthorum_ui/ds/snack.dart';
import '../live/live_setting.dart';
import '../nextcloud_sync.dart';
import '../p2p/p2p_service.dart';
import '../sync_review.dart';
import '../sync_when.dart';
import '../nextcloud_sync/conflict_choice.dart';
import '../nextcloud_sync/page_check.dart';
import '../nextcloud_sync/vault_hint.dart';
import '../settled_pages.dart';
import '../sync_notices.dart' show syncErrorNotice;
import '../sync_versions.dart' show keepSyncVersion;
import '../vault.dart';
import '../vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import '../widgets/nextcloud_connect_dialog.dart';
import '../widgets/save_or_share.dart';
import '../widgets/settings/sync_review_page.dart';
import '../widgets/sync_conflict_dialog.dart';
import '../widgets/sync_dashboard.dart';
import '../workspace_controller.dart';
import 'home_flow.dart';

/// What [SyncFlow] needs from the home screen besides [HomeHost].
abstract interface class SyncHost implements HomeHost {
  VaultEntry? get activeRegistryEntry;

  Future<void> askKeepSyncingOnce();

  Future<String?> existingBackup(String? location);

  Directory? get localVaultDirectory;

  P2pService? get p2pService;

  Future<void> setLiveOn(bool on);

  Future<void> showSyncOverview();

  void startCloudPolling();
}

/// Nextcloud sync: its settings, its page and a sync now.
class SyncFlow extends HomeFlow<SyncHost> {
  SyncFlow(super.home);

  /// The open vault's Nextcloud hint, re-read at most every 10 s: the Sync
  /// page reloads twice a second and a SAF read is slow.
  ({String vaultId, DateTime at, NextcloudHint? hint})? _cloudHintCache;

  final _syncTrace = VaultTraceReader();

  // What was said already: polling notifies again and again while nothing
  // changed.
  String? _saidError;
  int _saidConflicts = 0;
  int _saidReviews = 0;
  List<SettledPage> _saidSettled = const [];

  /// Says a new sync failure, a new conflict, and what sync settled by itself.
  void sayNews() {
    final settled = workspace.settledPages;
    if (settled.isNotEmpty && !identical(settled, _saidSettled)) {
      _saySettled(settled);
    }
    _saidSettled = settled;
    final error = workspace.syncError;
    if (error != null && error != _saidError) {
      showSnack(context, syncErrorNotice(error));
    }
    _saidError = error;
    final conflicts = workspace.syncConflicts.length;
    if (conflicts > _saidConflicts) {
      showSnack(
        context,
        conflicts == 1
            ? 'Sync conflict needs attention'
            : '$conflicts sync conflicts need attention',
      );
    }
    _saidConflicts = conflicts;
    final reviews = workspace.syncReviews.length;
    if (reviews > _saidReviews) {
      showSnack(context, 'A big sync waits for you. Tap the sync icon.');
    }
    _saidReviews = reviews;
  }

  void _saySettled(List<SettledPage> settled) {
    final v = vault;
    if (v == null) return;
    if (settled.length > 1) {
      showSnack(
        context,
        '${settled.length} pages had two versions that nobody typed twice. '
        'The other copies are in Kept copies.',
      );
      return;
    }
    final page = settled.single;
    final name =
        index?.notesByPath[page.path]?.title ?? conflictPageName(page.path);
    final other = remoteName(page.peerId);
    showUndoSnack(
      context,
      page.keptHere
          ? '$name: kept the copy on this device, not the one from $other'
          : '$name: took the copy from $other',
      () => unawaited(_undoSettled(v, page)),
    );
  }

  Future<void> _undoSettled(Vault v, SettledPage page) =>
      guarded(context, 'put the other copy back', () async {
        if (!identical(vault, v)) return null;
        final back = await undoSettledPage(
          v.storage,
          page,
          mutate: workspace.mutateNote,
        );
        if (!context.mounted) return null;
        _sayPutBack(back);
        return null;
      });

  void _sayPutBack(PutBack back) {
    showSnack(context, back.said);
    if (back == PutBack.done) queueCloudSync();
  }

  Future<void> syncNow({String trigger = 'manual', bool prompt = true}) async {
    try {
      await workspace.syncNow(trigger: trigger);
    } on WorkspaceSyncNotConfigured {
      if (prompt) await showSyncSettings();
    }
  }

  Future<bool> showSyncSettings() async {
    if (workspace.syncing) {
      showSnack(context, 'Sync already in progress');
      return false;
    }
    final vaultId = vaultRegistry?.activeId;
    final opened = vault;
    var cfg =
        await NextcloudConfig.load(vaultId: vaultId) ??
        workspace.cloud ??
        (opened == null
            ? null
            : (await readNextcloudHint(opened.storage))?.toConfig()) ??
        await NextcloudConfig.load();
    if (!context.mounted) return false;
    while (true) {
      if (!context.mounted) return false;
      if (workspace.syncing) {
        showSnack(context, 'Sync already in progress');
        return false;
      }
      var saved = await showDialog<NextcloudConfig>(
        context: context,
        builder: (context) => NextcloudConnectDialog(config: cfg),
      );
      if (saved == null || !context.mounted) return false;
      cfg = saved;
      final opened = vault;
      final registry = vaultRegistry;
      if (opened == null || registry == null) return false;
      final active = registry.activeId;
      try {
        final local = await inspectLocalSync(opened);
        cfg = saved = await withEarlierVault(saved);
        final remote = await NextcloudSync(saved).inspectRemoteVault();
        if (!context.mounted) return false;
        if (remote.kind == RemoteVaultKind.nonVault) {
          await _showNextcloudSetupError(
            'This cloud folder contains files but is not an Anthorum box. Choose another folder.',
            webDav: saved.isWebDav,
          );
          continue;
        }
        // Another vault may be open by now: this is not its server.
        bool moved() {
          if (identical(vault, opened) && registry.activeId == active) {
            return false;
          }
          showSnack(context, 'Not connected: another box was opened.');
          return true;
        }

        if (moved()) return false;
        final mode = await _confirmInitialSync(local, remote);
        if (mode == null || !context.mounted || moved()) return false;
        await registry.setCloud(registry.active, saved);
        if (!context.mounted) return false;
        // The first sync is long; ask for notifications so it shows.
        unawaited(home.askKeepSyncingOnce());
        rebuild(() {
          workspace.cloud = saved;
          workspace.status = 'Nextcloud connected · starting initial sync';
        });
        final connected = await workspace.syncNow(
          trigger: 'setup',
          configOverride: saved,
          initialMode: mode,
        );
        if (!connected) return false;
        rebuild(() {
          workspace.status = 'Nextcloud connected';
        });
        home.startCloudPolling();
        return true;
      } catch (error) {
        if (!context.mounted) return false;
        final webDav = cfg?.isWebDav ?? false;
        await _showNextcloudSetupError(
          friendlySyncError(error, webDav: webDav),
          webDav: webDav,
        );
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
        'Both boxes are empty. Anthorum will create the cloud folder and upload the starter box.',
        'Start sync',
      ),
      (true, false) => (
        'Upload local box?',
        'The local box has ${local.userFileCount} user files and the cloud folder is empty.',
        'Upload local box',
      ),
      (false, true) => (
        'Use cloud box?',
        'The cloud box has ${remote.userFileCount} user files. Anthorum will download them and replace only untouched starter pages.',
        'Use cloud box',
      ),
      (true, true) => (
        'Merge both boxes?',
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

  Future<void> _showNextcloudSetupError(
    String message, {
    bool webDav = false,
  }) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(!webDav ? 'Nextcloud not connected' : 'Server not connected'),
      content: Text(message),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Back to setup'),
        ),
      ],
    ),
  );

  Future<void> showSyncDashboard() async {
    // A conflict may have self-healed on disk since the last sync without
    // this screen's data being refreshed; catch it up before showing.
    await workspace.refreshSyncConflicts();
    if (!context.mounted) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => SyncDashboardScreen(
          load: _loadSyncDashboard,
          onSync: () => syncNow(),
          onConfigure: showSyncSettings,
          onResolve: _resolveSyncConflict,
          onBigSync: _reviewBigSync,
          onResolveAll: _resolveAllSyncConflicts,
          remoteNameOf: _conflictOtherSide,
          onCopyDiagnostics: _copySyncDiagnostics,
          onDevices: home.showSyncOverview,
          onLive: home.setLiveOn,
        ),
      ),
    );
  }

  Future<SyncDashboardData> _loadSyncDashboard() async {
    final v = vault;
    if (v == null) {
      final active = home.activeRegistryEntry;
      final error =
          workspace.syncError ??
          (workspace.status == 'Opening box...' ? null : workspace.status);
      return SyncDashboardData(
        storageName: active?.name ?? 'Box not open',
        storageLocation: vaultEntryLocation(active) ?? '',
        cloud: active?.cloud ?? workspace.cloud,
        syncing: workspace.syncing,
        stage: workspace.syncStage == null
            ? null
            : syncStageLabel(workspace.syncStage!),
        error: error,
        result: workspace.lastSync,
        lastSyncAt: workspace.lastSyncAt,
        vaultOpen: false,
        desktopManaged: false,
        storageHealthy: false,
        conflicts: const [],
        events: const [],
      );
    }
    final entry = vaultRegistry!.active;
    final healthy = workspace.storageHealthy ?? await workspace.probeStorage();
    final hint = await _cloudHintFor(entry, v);
    return SyncDashboardData(
      storageName: entry.name,
      storageLocation: switch (entry.storageKind) {
        'android-tree' => entry.treeUri ?? entry.name,
        'app-local' => 'App storage',
        _ => entry.path,
      },
      backupPath: await _backupOf(entry),
      cloud: workspace.cloud,
      syncing: workspace.syncing,
      stage: workspace.syncStage == null
          ? null
          : syncStageLabel(workspace.syncStage!),
      error: workspace.syncError,
      result: workspace.lastSync,
      lastSyncAt: workspace.lastSyncAt,
      vaultOpen: true,
      desktopManaged:
          home.localVaultDirectory != null &&
          isNextcloudManagedVault(home.localVaultDirectory!),
      storageHealthy: healthy,
      conflicts: workspace.syncConflicts,
      waiting: workspace.pagesWaiting,
      reviews: workspace.syncReviews,
      events: await _syncTrace.newestFirst(v),
      pairedDevices: entry.peers.length,
      liveOn: entry.peers.isEmpty ? null : await readLiveOn(v.storage),
      cloudHint: hint,
      cloudVia: hint == null ? null : cloudHintVia(hint, entry.peers),
    );
  }

  ({String? location, DateTime at, String? path})? _backupCache;

  /// Where the vault's backup is. The open Sync page asks twice a second, and
  /// on Android the answer is a listing of the whole folder.
  Future<String?> _backupOf(VaultEntry entry) async {
    final cached = _backupCache;
    final now = DateTime.now();
    if (cached != null &&
        cached.location == entry.backupPath &&
        now.difference(cached.at) < const Duration(minutes: 1)) {
      return cached.path;
    }
    final path = await home.existingBackup(entry.backupPath);
    _backupCache = (location: entry.backupPath, at: now, path: path);
    return path;
  }

  /// The vault's Nextcloud hint when this device has no server of its own.
  Future<NextcloudHint?> _cloudHintFor(VaultEntry entry, Vault opened) async {
    if (workspace.cloud?.isReady ?? false) return null;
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

  /// Shows what a big sync would do, and syncs once the person has chosen.
  Future<void> _reviewBigSync(SyncReview review) async {
    final v = vault;
    if (v == null) return;
    final chosen = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => SyncReviewPage(
          review: review,
          remoteName: remoteName(review.remote),
          titleOf: (path) =>
              index?.notesByPath[path]?.title ?? conflictPageName(path),
          onAnswer: (answer) async =>
              identical(vault, v) &&
              await workspace.answerBigSync(review, answer),
        ),
      ),
    );
    if (chosen != true || !identical(vault, v)) return;
    if (review.remote case final peer?) {
      final service = home.p2pService;
      if (service == null) return;
      // Asked for by hand: it does not wait for Wi-Fi or its time.
      SyncWhen.instance.allow(service.vaultId);
      await service.syncWith(peer);
    } else {
      await syncNow();
    }
  }

  /// Nextcloud, or the paired device a conflict came from.
  String _conflictOtherSide(SyncConflict conflict) => conflict.unsaved
      ? 'your unsaved copy'
      : conflict.local
      ? 'another app or device'
      : remoteName(conflict.peerId);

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
    if (!confirmed || !context.mounted) return;
    final resolved = await workspace.resolveAllConflicts(resolution);
    if (!context.mounted) return;
    final left = workspace.syncConflicts.length;
    showSnack(
      context,
      left == 0
          ? 'Resolved $resolved conflicts'
          : 'Resolved $resolved; $left still need a choice',
    );
  }

  /// Each page with two versions, one after another, until one is closed
  /// without a choice.
  Future<void> reviewConflicts() async {
    for (final conflict in [...workspace.syncConflicts]) {
      if (!context.mounted) return;
      if (!workspace.syncConflicts.any((c) => c.id == conflict.id)) continue;
      if (!await _resolveSyncConflict(conflict)) return;
    }
  }

  /// False when it was closed without a choice.
  Future<bool> _resolveSyncConflict(SyncConflict conflict) async {
    final v = vault;
    if (v == null) return false;
    if (note == conflict.path && dirty && !await save(syncAfter: false)) {
      if (context.mounted) showSnack(context, 'Could not save the open page.');
      return false;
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
    if (!context.mounted) return false;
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
        title: index?.notesByPath[conflict.path]?.title,
      ),
    );
    if (decision != null) {
      try {
        final resolved = await workspace.resolveConflict(
          conflict,
          decision.resolution,
          mergedText: decision.text,
          shown: remoteBytes,
          here: (bytes: localBytes),
        );
        if (resolved && context.mounted) {
          await _afterConflict(
            v,
            conflict,
            decision,
            here: localBytes,
            there: remoteBytes,
          );
        }
        // The card with the reason is at the top of the page, out of sight
        // from the row that was tapped.
        if (!resolved && context.mounted) {
          showSnack(context, workspace.syncError ?? 'Conflict not resolved.');
        }
      } catch (error) {
        if (context.mounted) {
          final said = friendlySyncError(
            error,
            webDav: workspace.cloud?.isWebDav ?? false,
          );
          rebuild(() => workspace.syncError = said);
          showSnack(context, said);
        }
      }
    }
    return decision != null;
  }

  /// One whole side of a page was kept: the other one stays in Kept copies,
  /// and Undo puts it back as an edit of this device.
  Future<void> _afterConflict(
    Vault v,
    SyncConflict conflict,
    ConflictDecision decision, {
    required List<int>? here,
    required List<int>? there,
  }) async {
    final keptRemote = decision.resolution == SyncConflictResolution.keepRemote;
    final kept = conflictText(keptRemote ? there : here);
    final other = conflictText(keptRemote ? here : there);
    if (decision.resolution == SyncConflictResolution.merge ||
        !conflict.isText ||
        kept == null ||
        other == null ||
        kept == other) {
      return;
    }
    final path = conflict.path;
    try {
      // Keeping the other side's copy already saved this device's.
      if (!keptRemote) {
        await keepSyncVersion(v.storage, path, utf8.encode(other));
      }
    } catch (error, stack) {
      home.failed('keep the other copy', error, stack);
      return;
    }
    if (!context.mounted) return;
    final from = keptRemote ? _conflictOtherSide(conflict) : 'this device';
    // Only a page has a save path that knows about the open editor.
    if (!path.endsWith('.typ')) {
      showSnack(context, 'Kept the one from $from');
      return;
    }
    showUndoSnack(context, 'Kept the one from $from', () {
      unawaited(
        guarded(context, 'put the other copy back', () async {
          if (!identical(vault, v)) return null;
          final back = await putOtherCopyBack(
            storage: v.storage,
            path: path,
            kept: kept,
            other: other,
            mutate: workspace.mutateNote,
          );
          if (!context.mounted) return null;
          _sayPutBack(back);
          return null;
        }),
      );
    });
  }

  Future<void> _copySyncDiagnostics() =>
      guarded(context, 'share the diagnostics', _shareDiagnostics);

  Future<Object?> _shareDiagnostics() async {
    final v = vault;
    const path = '.anthorum/sync_trace.jsonl';
    final local = v == null ? null : await deviceLocalStorage(v.storage);
    final trace = local == null
        ? 'No box is open.\n'
        : await local.exists(path)
        ? await local.readText(path)
        : 'No sync trace is available.\n';
    // A hung run never finishes, so the trace file is never written for it;
    // surface the live state up front so a stuck sync is still diagnosable.
    final state =
        'state: syncing=${workspace.syncing} stage=${workspace.syncStage ?? '-'} '
        'lastSyncAt=${workspace.lastSyncAt ?? '-'}\n\n';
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
    if (!context.mounted) return null;
    // A phone clipboard cannot carry half a megabyte usefully (#45).
    await shareFile(
      context,
      'anthorum-diagnostics.txt',
      Uint8List.fromList(utf8.encode(text)),
      mimeType: 'text/plain',
      subject: 'Anthorum diagnostics',
    );
    return null;
  }
}
