import 'dart:async';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart' show groupSpacePath;
import 'package:material_ui/material_ui.dart';
import 'package:typst_flutter/typst_flutter.dart';

import 'package:anthorum_ui/desktop.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/progress_dialog.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/secure_storage.dart' show SecretNotKept;
import '../box_facts.dart';
import '../live/live_session.dart';
import '../live/live_setting.dart';
import '../live/live_text.dart';
import '../nextcloud_sync.dart';
import '../sync_review.dart';
import '../thing_delete.dart' show deletionHalfDone;
import '../p2p/live_share.dart' show readLivePackage;
import '../p2p/p2p_node.dart';
import '../p2p/p2p_service.dart';
import '../p2p/pair_secrets.dart';
import '../p2p/pairing_code.dart';
import '../p2p/peer_entry.dart';
import '../p2p/peer_writes.dart';
import '../p2p/serial_runner.dart';
import '../p2p/sync_attention.dart';
import '../p2p/sync_file_lists.dart';
import '../p2p/sync_files.dart';
import '../p2p/sync_history.dart';
import '../p2p/sync_overview.dart';
import '../p2p/sync_record.dart';
import '../platform_file_actions.dart';
import '../rich_editor.dart';
import '../scanner.dart';
import '../share_spaces.dart';
import '../sync_notices.dart';
import '../sync_when.dart';
import '../task_scheduler.dart';
import '../vault.dart';
import '../vault_lock.dart';
import '../vault_p2p.dart';
import '../vault_registry.dart';
import '../widgets/background_sync_notice.dart';
import '../widgets/settings/devices_page.dart';
import '../widgets/settings/sync_changes_page.dart';
import '../widgets/settings/sync_overview_page.dart';
import '../widgets/settings/sync_versions_page.dart';
import '../widgets/virtual_plain_editor.dart';
import '../workspace_controller.dart';
import 'home_flow.dart';

/// What [P2pFlow] needs from the home screen besides [HomeHost].
abstract interface class P2pHost implements HomeHost {
  Future<void> lookGroupEnded();

  Future<void> showAddPage(VaultEntry entry);

  /// The sheet of one person of [entry], with their right.
  Future<void> showPerson(VaultEntry entry, String personId);

  int get controllerRevision;

  set controllerRevision(int value);

  void flushTyping();

  bool get inFront;

  /// Opens the shared vault a scanned code is for. False when it did not open.
  Future<bool> openVaultForCode(PairingCode code);

  Future<void> openAttachment(
    String path, {
    Passage? initialPassage,
    bool asPaper,
    bool createPaper,
  });

  GlobalKey<VirtualPlainEditorState> get plainEditorKey;

  Future<void> refreshNoteAssets(String source, {bool force});

  AnthorumEditingController get richController;

  Future<void> showSyncDashboard();

  Future<void> showVaultPage(VaultEntry entry);

  TextEditingController get sourceController;

  TaskScheduler get taskScheduler;
}

/// P2P sync for the open vault. The node runs only while the vault has
/// paired devices or the Devices page is pairing one: an idle iroh endpoint
/// still costs network and battery.
class P2pFlow extends HomeFlow<P2pHost> {
  P2pFlow(super.home) {
    PairSecrets.onFault = (doing, error) {
      if (!context.mounted) return;
      if (error is SecretNotKept) {
        showSnack(
          context,
          'This device could not keep the key of a connection. It works until '
          'Anthorum closes. Check that the disk is not full, then connect the '
          'devices again.',
        );
      } else if (error is PasswordStoreSilent) {
        showSnack(
          context,
          'The password store of this device did not answer. Close Anthorum, '
          'unlock the store and open Anthorum again before you connect '
          'devices.',
        );
      } else {
        showError(ScaffoldMessenger.of(context), doing, error);
      }
    };
  }

  P2pService? p2pService;

  /// P2P services of the closed vaults that have paired devices, by vault id.
  final _p2pClosed = <String, P2pService>{};

  Timer? _p2pClosedTimer;

  /// The closed box whose pairing page is open: its service stays up even
  /// while it has no device yet.
  String? _p2pPairing;

  /// The syncs of closed vaults that still run.
  final _closedSyncs = <String, Future<bool>>{};

  /// The last sync failure of each closed vault, by vault id then node id.
  final _p2pClosedErrors = <String, Map<String, String>>{};

  /// Closed vaults in which a big sync with a device waits for a yes.
  final _p2pClosedReviews = <String, Set<String>>{};

  final _p2pSteps = SerialRunner();

  Timer? _p2pTimer;

  late final _peerWrites = PeerWrites(
    (paths) => workspace.applyExternalChanges(paths),
  );

  /// Devices paired with the open vault; 0 while no vault is registered.
  int get pairedDeviceCount {
    final registry = vaultRegistry;
    if (registry == null) return 0;
    for (final entry in registry.entries) {
      if (entry.id == registry.activeId) return entry.peers.length;
    }
    return 0;
  }

  /// One start or stop at a time: two overlapping starts would each make a
  /// service, and a stop finishing late would switch off the new node.
  /// [shown]: a person waits for it, and sees that when it takes a while.
  Future<void> startP2p({bool force = false, bool shown = false}) async {
    var done = false;
    final starting = _p2pSteps
        .run(() => _startP2pNow(force: force))
        .whenComplete(() => done = true);
    if (shown) {
      await Future.any([
        starting,
        Future<void>.delayed(const Duration(milliseconds: 400)),
      ]);
      if (context.mounted && !done) {
        return withProgress(
          context,
          'Starting direct device sync',
          (_) => starting,
        );
      }
    }
    return starting;
  }

  Future<void> stopP2p() => _p2pSteps.run(_stopP2pNow);

  bool _syncOpen = true;

  /// Sync got its time or its network, or lost it: other devices are let in or
  /// not, and what waited runs at once.
  void followSyncWhen() {
    P2pNode.instance.refreshAllowed();
    final open = SyncWhen.instance.open;
    if (open == _syncOpen) return;
    _syncOpen = open;
    final paused = vaultRegistry?.pausedVaults ?? const <String>{};
    for (final service in _p2pServices) {
      if (open) {
        if (paused.contains(service.vaultId)) continue;
        unawaited(service.syncAll(patient: true, ask: true));
      } else if (SyncWhen.instance.holds(service.vaultId)) {
        service.liveDisconnect();
      }
    }
    workspace.followSyncWhen();
  }

  Future<void> _startP2pNow({bool force = false}) async {
    final registry = vaultRegistry;
    final opened = workspace.vault;
    if (registry == null || opened == null) return;
    // It would serve the missing files to a device that leads the sync.
    if (deletionHalfDone(opened.storage)) return _stopP2pNow();
    final entry = registry.active;
    final current = p2pService;
    if (current != null &&
        current.vaultId == entry.id &&
        identical(current.vault, opened)) {
      if (!current.running) await current.start();
      current.liveOn = await readLiveOn(opened.storage);
      followLivePeers();
      return;
    }
    await _stopP2pNow();
    if (!force &&
        ((entry.peers.isEmpty && entry.shareRecipients.isEmpty) ||
            registry.pausedVaults.contains(entry.id))) {
      return;
    }
    late final P2pService service;
    service = vaultP2pService(
      registry,
      entry,
      opened,
      syncPeer: (config) async {
        final done = await workspace.syncNow(
          trigger: 'peer',
          configOverride: config,
        );
        if (done) unawaited(home.lookGroupEnded());
        return done;
      },
      onPeerWrote: (path) {
        _peerWrites.add(path);
        if (path == groupSpacePath) unawaited(home.lookGroupEnded());
      },
      onPeerAsked: (id) => unawaited(service.syncWith(id)),
      onOffer: _receiveVaultOffer,
      onUnpaired: _peerUnpaired,
      reviewCount: (id) =>
          workspace.syncReviews.where((r) => r.remote == id).length,
      sharePackage: (id) async {
        final current = workspace.index;
        if (current == null || !identical(workspace.vault, opened)) {
          return readLivePackage(opened.storage, id);
        }
        return currentLivePackage(opened.storage, current, id);
      },
    );
    p2pService = service;
    workspace.peerConfigFor = service.configForConflict;
    await service.start();
    service.liveOn = await readLiveOn(opened.storage);
    followLivePeers();
    _p2pTimer?.cancel();
    _p2pTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (p2pService != service) return;
      if (!service.running) return _startAgain(service);
      unawaited(service.syncAll());
      // A device that was away while the note stayed open here.
      if (workspace.live != null) unawaited(service.liveConnect());
    });
    unawaited(service.syncAll());
  }

  bool _startingAgain = false;

  /// The start went wrong, such as a password store that was still locked:
  /// without another try no device reached this one until the app was closed.
  void _startAgain(P2pService service) {
    if (_startingAgain ||
        service.peers().isEmpty ||
        service.unavailable == P2pNode.notInBuild) {
      return;
    }
    _startingAgain = true;
    unawaited(() async {
      try {
        await startP2p();
        if (p2pService != service || !service.running) return;
        await service.syncAll();
        await syncClosedP2p();
      } on Object catch (error, stack) {
        unawaited(AppLog.instance?.record('p2p-start', error, stack));
      } finally {
        _startingAgain = false;
      }
    }());
  }

  /// Syncs with every connected device and waits at most [limit] for them.
  /// Returns the names of those that did not sync since [at].
  Future<List<String>> tellPeers(
    DateTime at, {
    String? vaultId,
    Duration limit = const Duration(seconds: 12),
  }) async {
    if (vaultId ?? vaultRegistry?.activeId case final id?) {
      SyncWhen.instance.allow(id);
    }
    final service = vaultId == null ? p2pService : _p2pClosed[vaultId];
    // Direct sync is off or did not start: none of them hears it now.
    if (service == null) {
      final entry = vaultId == null
          ? vaultRegistry?.active
          : vaultRegistry?.entries.where((e) => e.id == vaultId).firstOrNull;
      return [for (final p in entry?.peers ?? const <PeerEntry>[]) p.name];
    }
    List<String> waiting() => [
      for (final peer in service.peers())
        // One that can confirm has to: contact alone does not say it has all.
        if (!((peer.confirms == true ? peer.coversTo : peer.lastSyncAt)
                ?.isAfter(at) ??
            false))
          peer.name,
    ];
    final end = DateTime.now().add(limit);
    await service.syncAll().timeout(limit, onTimeout: () {});
    // A device that leads the sync fetches by itself once it was asked.
    while (waiting().isNotEmpty && DateTime.now().isBefore(end)) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    return waiting();
  }

  /// Typing together runs while it is turned on on this device, P2P runs and
  /// the app is in front.
  void followLivePeers() {
    final service = p2pService;
    if (service == null ||
        !service.running ||
        !service.liveOn ||
        !home.inFront) {
      workspace.livePeers = null;
    } else if (!identical(workspace.livePeers?.link, service.live)) {
      workspace.livePeers = LivePeers(
        vault: service.vault,
        link: service.live,
        connect: service.liveConnect,
        disconnect: service.liveDisconnect,
        sync: service.syncAll,
      );
    }
  }

  /// The Sync page's switch: this device's own choice, at once.
  Future<void> setLiveOn(bool on) async {
    final opened = workspace.vault;
    if (opened == null) return;
    await writeLiveOn(opened.storage, on);
    final service = p2pService;
    if (service != null && identical(service.vault, opened)) {
      service.liveOn = on;
    }
    followLivePeers();
  }

  /// Hands over the word being composed and the last 300 ms on a long page,
  /// and leaves the keyboard as it is.
  void flushForLive() {
    if (!mounted) return;
    home.richController.handOverComposition();
    home.plainEditorKey.currentState?.flush();
  }

  void showLiveStopped() {
    if (!mounted) return;
    showSnack(
      context,
      'Typing together stopped: the two texts differ. Sync goes on.',
    );
  }

  void showLiveChange(LiveTextChange change) {
    if (!mounted) return;
    home.sourceController.value = movedValue(
      home.sourceController.value,
      change.text,
    );
    home.controllerRevision = workspace.editRevision;
    home.richController.takeSource(change.text);
    home.plainEditorKey.currentState?.takeSource(home.richController.text);
    home.refreshNoteAssets(change.text);
  }

  Future<void> _stopP2pNow() async {
    _peerWrites.cancel();
    _p2pTimer?.cancel();
    _p2pTimer = null;
    final service = p2pService;
    p2pService = null;
    workspace.livePeers = null;
    workspace.peerConfigFor = null;
    if (service != null) {
      await service.stop();
      service.dispose();
    }
  }

  /// The Share page of the open vault. A [code] for another shared vault is
  /// used there, so the open vault never becomes one with it.
  Future<void> showDevices({PairingCode? code}) async {
    // While vaults change, the registry already names the next one.
    if (workspace.entry case final here?
        when here.id != vaultRegistry?.activeId) {
      return;
    }
    await startP2p(force: true, shown: true);
    final service = p2pService;
    if (!context.mounted || service == null) return;
    SyncWhen.instance.allow(service.vaultId, _pairingTime);
    final other = await Navigator.of(context).push<PairingCode>(
      MaterialPageRoute(
        builder: (_) => DevicesPage(
          service: service,
          vaultName: vaultRegistry?.active.name ?? 'this box',
          noteCount: workspace.index?.notesByPath.length,
          peerErrors: workspace.peerSyncErrors,
          code: code,
        ),
      ),
    );
    await service.pairingEnds;
    // Pairing opened the node; keep it only if a device is now paired.
    final active = vaultRegistry?.active;
    if (p2pService == service &&
        (active == null ||
            (active.peers.isEmpty && active.shareRecipients.isEmpty))) {
      await stopP2p();
    }
    if (other == null || !context.mounted) return;
    if (await home.openVaultForCode(other)) await showDevices(code: other);
  }

  /// The pairing page of a box that stays closed; of the open one, its Share
  /// page.
  Future<void> showDevicesFor(String vaultId) async {
    final registry = vaultRegistry;
    if (registry == null) return;
    if (vaultId == registry.activeId) return showDevices();
    final entry = registry.entries.where((e) => e.id == vaultId).firstOrNull;
    if (entry == null) return;
    PairingCode? other;
    _p2pPairing = vaultId;
    SyncWhen.instance.allow(vaultId, _pairingTime);
    try {
      await syncClosedP2p();
      final service = _p2pClosed[vaultId];
      if (!context.mounted) return;
      if (service == null) {
        showSnack(context, P2pNode.instance.unavailable ?? _noSync);
        return;
      }
      other = await Navigator.of(context).push<PairingCode>(
        MaterialPageRoute(
          builder: (_) => DevicesPage(
            service: service,
            vaultName: entry.name,
            peerErrors: _p2pClosedErrors[vaultId] ?? const {},
          ),
        ),
      );
      await service.pairingEnds;
    } finally {
      // Keeps the service only if the box has a device now.
      _p2pPairing = null;
      await syncClosedP2p();
    }
    if (other == null || !context.mounted) return;
    if (await home.openVaultForCode(other)) await showDevices(code: other);
  }

  /// Every box and paired device on one screen: Settings > Devices opens its
  /// Devices view, the list of boxes its Boxes view.
  Future<void> showSyncOverview({bool boxes = false}) async {
    final registry = vaultRegistry;
    if (registry == null || !mounted) return;
    final pages = syncPages(registry);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SyncOverviewPage(
          boxes: boxes,
          thisDevice: P2pNode.instance.deviceName,
          activity: SyncActivity.instance,
          attention: (data) => syncAttention(
            data,
            failed: {registry.activeId: ?workspace.syncError},
            conflicts: {registry.activeId: workspace.syncConflicts.length},
            peerConflicts: {
              for (final service in _p2pServices)
                service.vaultId: service.peerConflicts,
            },
            peerReviews: {
              for (final service in _p2pServices)
                service.vaultId: service.peerReviews,
            },
            bigSyncs: {
              if (workspace.syncReviews.isNotEmpty) registry.activeId,
              for (final MapEntry(:key, :value) in _p2pClosedReviews.entries)
                if (value.isNotEmpty && key != registry.activeId) key,
            },
            skippedNames: workspace.lastSync?.skippedPaths ?? const [],
            storageHealthy: workspace.storageHealthy ?? true,
            now: DateTime.now().toUtc(),
          ),
          load: pages.load,
          actions: pages.actions,
          onVault: (vaultId) async {
            final entry = registry.entries
                .where((e) => e.id == vaultId)
                .firstOrNull;
            if (entry != null) await home.showVaultPage(entry);
          },
          onAdd: (vaultId) async {
            final entry = registry.entries
                .where((e) => e.id == vaultId)
                .firstOrNull;
            if (entry != null) await home.showAddPage(entry);
          },
          onPerson: (vaultId, personId) async {
            final entry = registry.entries
                .where((e) => e.id == vaultId)
                .firstOrNull;
            if (entry != null) await home.showPerson(entry, personId);
          },
        ),
      ),
    );
  }

  /// The data and the actions of the sync pages, for Settings > Devices and
  /// the page of one vault.
  ({SyncActions actions, Future<SyncOverview> Function() load}) syncPages(
    VaultRegistry registry,
  ) {
    final lists = SyncFileLists();
    Map<String, Map<String, Set<String>>> waiting() => {
      for (final service in _p2pServices)
        if (lists[service.vaultId] case final list?
            when identical(list.vault, service.vault))
          service.vaultId: {
            for (final peer in service.peers())
              peer.nodeId: service.waitingFor(
                peer.nodeId,
                list.files,
                known: list.known[peer.nodeId] ?? const {},
              ),
          },
    };
    return (
      load: () async {
        await lists.refresh(_p2pServices);
        final facts = await boxFacts(registry.entries);
        final overview = SyncOverview.build(
          registry.entries,
          facts: {for (final box in facts) box.entry.id: box},
          seen: await boxSeen(facts),
          activeId: registry.activeId,
          tags: registry.deviceTags,
          waiting: waiting(),
          errors: {
            ..._p2pClosedErrors,
            registry.activeId: workspace.peerSyncErrors,
          },
          offers: registry.vaultOffers,
          pausedDevices: registry.pausedDevices,
          pausedVaults: registry.pausedVaults,
          cloudSyncAt: workspace.cloudSyncedAt,
        );
        return withKeptCloudTimes(overview, registry.entries);
      },
      actions: SyncActions(
        openSync: home.showSyncDashboard,
        openActivity: _showSyncActivity,
        setTags: registry.setDeviceTags,
        addDevice: workspace.vault == null ? null : () => showDevices(),
        syncNow: _syncDeviceNow,
        syncVault: _syncVaultNow,
        waiting: () => [
          for (final MapEntry(key: vaultId, value: devices)
              in waiting().entries)
            for (final MapEntry(key: nodeId, value: paths) in devices.entries)
              for (final path in paths.toList()..sort())
                SyncWaitingFile(vaultId: vaultId, nodeId: nodeId, path: path),
        ],
        openVersions: _showSyncVersions,
        openFolder: isDesktopPlatform ? _openVaultFolder : null,
        vaultSize: (vaultId) async {
          final storage = _vaultFor(vaultId)?.storage;
          if (storage == null) return null;
          final files = lists[vaultId]?.files ?? await listSyncFiles(storage);
          // Only the record says it for a folder too slow to list.
          if (files == null) return readSyncRecordSize(storage);
          return (
            files: files.length,
            bytes: files.fold<int>(0, (sum, file) => sum + file.size),
          );
        },
        when: SyncWhen.instance,
        skippedNames: (vaultId) => vaultId == registry.activeId
            ? workspace.lastSync?.skippedPaths ?? const []
            : const [],
        giveVault: giveVault,
        answerOffer: _answerVaultOffer,
        remove: _removeDevice,
        rename: registry.renameDevice,
        pauseDevice: (nodeId, paused) async {
          await registry.setDevicePaused(nodeId, paused);
          P2pNode.instance.refreshAllowed();
          if (!paused) {
            for (final service in _p2pServices) {
              unawaited(service.syncAll());
            }
          }
        },
        pauseVault: (vaultId, paused) async {
          await registry.setVaultPaused(vaultId, paused);
          if (vaultId == registry.activeId) {
            if (paused) {
              await stopP2p();
            } else {
              await startP2p();
            }
          }
          await syncClosedP2p();
        },
        probe: (nodeId) async {
          // The node runs only while some vault has devices.
          if (!P2pNode.instance.running) return 'offline';
          final route = await P2pNode.instance.peerRoute(nodeId);
          // A line full of a big file has no room for the question.
          return (route == 'offline' || route == 'refused') &&
                  _p2pServices.any((s) => s.movesBigFile(nodeId))
              ? 'online'
              : route;
        },
      ),
    );
  }

  /// The open vault, a closed one its service holds, or its folder; null
  /// when this device no longer has it.
  Vault? _vaultFor(String vaultId) {
    final registry = vaultRegistry;
    if (registry == null) return null;
    final open = vaultId == registry.activeId ? workspace.vault : null;
    if (open != null) return open;
    final closed = _p2pClosed[vaultId]?.vault;
    if (closed != null) return closed;
    final entry = registry.entries.where((e) => e.id == vaultId).firstOrNull;
    return entry == null ? null : Vault.withStorage(entry.storage);
  }

  /// Syncs every vault shared with [nodeId]. Returns why one did not, or null.
  Future<String?> _syncDeviceNow(String nodeId) async {
    await startP2p();
    String? why;
    var tried = false;
    for (final service in _p2pServices) {
      for (final peer in service.peers()) {
        if (peer.nodeId != nodeId) continue;
        tried = true;
        final failed = await _syncWith(service, peer);
        why ??= failed;
      }
    }
    if (tried) return why;
    final registry = vaultRegistry;
    final boxes = [
      for (final entry in registry?.entries ?? const <VaultEntry>[])
        if (entry.peers.any((peer) => peer.nodeId == nodeId)) entry.id,
    ];
    if (boxes.isNotEmpty && boxes.every(registry!.pausedVaults.contains)) {
      return 'Syncing of its boxes is paused';
    }
    return P2pNode.instance.unavailable ?? _noSync;
  }

  /// A pairing code works for 10 minutes, and the first sync follows it.
  static const _pairingTime = Duration(minutes: 15);

  static const _noSync =
      'Direct device sync is not running. Close Anthorum and open it again.';

  Future<String?> _syncWith(P2pService service, PeerEntry peer) async {
    SyncWhen.instance.allow(service.vaultId);
    try {
      if (await service.syncWith(peer.nodeId, patient: true)) return null;
    } on Object catch (error, stack) {
      unawaited(AppLog.instance?.record('sync now', error, stack));
    }
    final errors = service.vaultId == vaultRegistry?.activeId
        ? workspace.peerSyncErrors
        : _p2pClosedErrors[service.vaultId];
    return errors?[peer.nodeId] ?? await service.whyNot(peer);
  }

  /// Syncs [vaultId] with each of its devices that is not paused. Returns why
  /// one did not, or null.
  Future<String?> _syncVaultNow(String vaultId) async {
    final registry = vaultRegistry;
    if (registry == null) return _noSync;
    if (vaultId == registry.activeId) await startP2p();
    final service = vaultId == registry.activeId
        ? p2pService
        : _p2pClosed[vaultId];
    if (service == null || !service.running) {
      return P2pNode.instance.unavailable ?? _noSync;
    }
    String? why;
    var tried = false;
    for (final peer in service.peers()) {
      if (_devicePaused(peer.nodeId)) continue;
      tried = true;
      final failed = await _syncWith(service, peer);
      why ??= failed;
    }
    return tried ? why : 'Syncing with its devices is paused';
  }

  Future<void> _openVaultFolder(String vaultId) async {
    final storage = _vaultFor(vaultId)?.storage;
    final folder = storage == null ? null : localVaultFolder(storage);
    final opened =
        folder != null &&
        await launchExternalUri(Uri.directory(folder.syncIdentity));
    if (!opened && context.mounted) {
      showSnack(context, 'Could not open the folder');
    }
  }

  /// Older versions of one vault. The open page is saved first, and reloaded
  /// after a restore or its undo, as after a sync download.
  Future<void> _showSyncVersions(String vaultId) async {
    final vault = _vaultFor(vaultId);
    if (vault == null || !context.mounted) return;
    final open = identical(vault, workspace.vault);
    if (open) {
      home.flushTyping();
      if (dirty && !await save(syncAfter: false)) {
        if (context.mounted) {
          showSnack(context, 'Could not save the open page.');
        }
        return;
      }
      if (!context.mounted) return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SyncVersionsPage(
          vault: vault,
          deviceNames: {
            for (final entry in vaultRegistry?.entries ?? const <VaultEntry>[])
              if (entry.id == vaultId)
                for (final peer in entry.peers) peer.nodeId: peer.name,
          },
          onChanged: open
              ? (path) {
                  if (!identical(workspace.vault, vault)) return;
                  queueCloudSync();
                  unawaited(workspace.applyRestored(path));
                }
              : null,
        ),
      ),
    );
  }

  /// The history of synced files in every vault (Devices > Activity).
  Future<void> _showSyncActivity({String? nodeId, String? vaultId}) async {
    final registry = vaultRegistry;
    if (registry == null || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (pageContext) => SyncChangesPage(
          nodeId: nodeId,
          vaultId: vaultId,
          deviceNames: {
            for (final entry in registry.entries)
              for (final peer in [...entry.shareRecipients, ...entry.peers])
                peer.nodeId: peer.name,
          },
          vaultNames: {
            for (final entry in registry.entries) entry.id: entry.name,
          },
          load: () async {
            final changes = <SyncChangeEntry>[];
            final unread = <String>[];
            Object? failed;
            for (final entry in registry.entries) {
              final open = entry.id == registry.activeId;
              final storage = open ? workspace.vault?.storage : null;
              final List<SyncChange> history;
              try {
                history = await readSyncHistory(storage ?? entry.storage);
              } on Object catch (error, stack) {
                AppLog.instance?.record('read the sync history', error, stack);
                unread.add(entry.name);
                failed = error;
                continue;
              }
              for (final change in history) {
                changes.add(
                  SyncChangeEntry(
                    vaultId: entry.id,
                    change: change,
                    title: open
                        ? workspace.index?.notesByPath[change.path]?.title
                        : null,
                  ),
                );
              }
            }
            if (failed != null) {
              // Nothing to show beside it: the page says it and has Retry.
              if (changes.isEmpty) throw failed;
              if (pageContext.mounted) {
                showSnack(
                  pageContext,
                  'The changes of ${unread.join(', ')} could not be read.',
                );
              }
            }
            return changes;
          },
          onOpen: (item) async {
            final path = item.change.path;
            final name = path.split('/').last;
            final opened = workspace.vault;
            if (opened == null || item.vaultId != registry.activeId) {
              final vault = registry.entries
                  .where((entry) => entry.id == item.vaultId)
                  .firstOrNull;
              return vault == null
                  ? 'The box of $name is no longer on this device.'
                  : 'Open the box ${vault.name} to see $name.';
            }
            if (!await opened.storage.exists(path)) {
              return '$name is no longer here.';
            }
            // Only pages open in the editor.
            if (!path.toLowerCase().endsWith('.typ')) {
              await home.openAttachment(path, asPaper: false);
              return null;
            }
            if (!pageContext.mounted) return null;
            Navigator.of(pageContext).popUntil((route) => route.isFirst);
            await openPath(path);
            return null;
          },
        ),
      ),
    );
  }

  bool _devicePaused(String nodeId) =>
      vaultRegistry?.pausedDevices.contains(nodeId) ?? false;

  /// Unpairs a device from every vault it syncs. The open vault goes through
  /// the running node so its keystore secret and port close too.
  Future<void> _removeDevice(String nodeId) async {
    final registry = vaultRegistry;
    if (registry == null) return;
    // Tell the device first, while the pairing still opens its port, so it
    // drops this one too. Offline devices keep it until they are removed
    // there (bounded, so Remove never hangs on them).
    await Future.wait([
      for (final service in _p2pServices)
        if (service.peers().any((peer) => peer.nodeId == nodeId))
          service.tellUnpaired(nodeId),
    ]).timeout(const Duration(seconds: 8), onTimeout: () => const []);
    for (final entry in [...registry.entries]) {
      if (!entry.peers.any((peer) => peer.nodeId == nodeId)) continue;
      final service = entry.id == registry.activeId
          ? p2pService
          : _p2pClosed[entry.id];
      if (service != null) {
        await service.removePeer(nodeId);
      } else {
        await registry.setPeers(entry.id, [
          for (final peer in entry.peers)
            if (peer.nodeId != nodeId) peer,
        ]);
        await P2pService.forgetSecret(entry.id, nodeId);
        await P2pService.forgetSyncState(entry.storage, nodeId);
      }
      _p2pClosedReviews[entry.id]?.remove(nodeId);
    }
    if (registry.pausedDevices.contains(nodeId)) {
      await registry.setDevicePaused(nodeId, false);
    }
    await registry.setDeviceTags(nodeId, const []);
    await workspace.refreshSyncConflicts();
  }

  /// How often closed vaults sync with their devices. Slower on phones,
  /// where the node costs battery.
  static Duration get _closedSyncEvery => Platform.isAndroid || Platform.isIOS
      ? const Duration(minutes: 5)
      : const Duration(minutes: 2);

  /// Keeps one background P2P service per closed vault that has paired
  /// devices or share recipients: it serves the vault to them and syncs with
  /// the devices this one leads, so a vault keeps syncing while another one
  /// is open (SO.3).
  Future<void> syncClosedP2p() async {
    final registry = vaultRegistry;
    if (registry == null) return;
    final wanted = {
      for (final entry in registry.entries)
        if (entry.id != registry.activeId &&
            entry.shareSource == null &&
            (entry.id == _p2pPairing ||
                !registry.pausedVaults.contains(entry.id) &&
                    (entry.peers.isNotEmpty ||
                        entry.shareRecipients.isNotEmpty)))
          entry.id: entry,
    };
    for (final id in _p2pClosed.keys.toList()) {
      if (wanted.containsKey(id)) continue;
      final service = _p2pClosed.remove(id)!;
      await service.stop();
      service.dispose();
    }
    for (final entry in wanted.values) {
      if (_p2pClosed.containsKey(entry.id)) continue;
      final vault = Vault.withStorage(entry.storage);
      late final P2pService service;
      service = vaultP2pService(
        registry,
        entry,
        vault,
        syncPeer: (config) => _syncClosedVault(entry, vault, config),
        onPeerAsked: (id) => unawaited(service.syncWith(id)),
        onOffer: _receiveVaultOffer,
        onUnpaired: _peerUnpaired,
        reviewCount: (id) =>
            (_p2pClosedReviews[entry.id]?.contains(id) ?? false) ? 1 : 0,
      );
      _p2pClosed[entry.id] = service;
      await service.start();
      if (!service.running) {
        _p2pClosed.remove(entry.id);
        service.dispose();
      }
    }
    _p2pClosedTimer?.cancel();
    _p2pClosedTimer = null;
    if (_p2pClosed.isEmpty) return;
    _p2pClosedTimer = Timer.periodic(
      _closedSyncEvery,
      (_) => _syncClosed(running: true),
    );
    _syncClosed();
  }

  /// A paused box has a service only while a new device is paired with it.
  void _syncClosed({bool running = false}) {
    final paused = vaultRegistry?.pausedVaults ?? const <String>{};
    for (final service in _p2pClosed.values.toList()) {
      if (paused.contains(service.vaultId) || running && !service.running) {
        continue;
      }
      unawaited(service.syncAll(patient: true));
    }
  }

  /// Before a closed vault is disconnected or deleted: its devices would send
  /// the files into the empty folder again.
  Future<void> leaveClosedVault(String id) async {
    final service = _p2pClosed.remove(id);
    if (service != null) {
      await service.stop();
      service.dispose();
    }
    // A file still arriving would be written into the folder that is gone.
    await _closedSyncs[id]?.timeout(const Duration(seconds: 10));
  }

  Future<void> stopClosedP2p() async {
    _p2pClosedTimer?.cancel();
    _p2pClosedTimer = null;
    for (final service in _p2pClosed.values.toList()) {
      await service.stop();
      service.dispose();
    }
    _p2pClosed.clear();
  }

  /// One sync of a closed vault with a peer, without the workspace: the same
  /// engine and lock as the Android background service, handing the vault
  /// over as soon as the app opens it. Its index catches up on open.
  Future<bool> _syncClosedVault(
    VaultEntry entry,
    Vault vault,
    NextcloudConfig config,
  ) {
    if (!_p2pClosed.containsKey(entry.id)) return Future.value(false);
    final before = _closedSyncs[entry.id];
    final run = _syncClosedVaultNow(entry, vault, config);
    late final Future<bool> all;
    final ended = run.then((_) => true, onError: (_) => false);
    all = Future.wait([?before, ended]).then((_) => true).whenComplete(() {
      if (identical(_closedSyncs[entry.id], all)) _closedSyncs.remove(entry.id);
    });
    _closedSyncs[entry.id] = all;
    return run;
  }

  Future<bool> _syncClosedVaultNow(
    VaultEntry entry,
    Vault vault,
    NextcloudConfig config,
  ) async {
    final storage = vault.storage;
    if (!await VaultLock.acquire(
      storage,
      'service',
      validFor: const Duration(minutes: 5),
    )) {
      return false;
    }
    var handover = false;
    bool stopped() =>
        handover ||
        !_p2pClosed.containsKey(entry.id) ||
        SyncWhen.instance.holds(entry.id);
    final watch = Timer.periodic(const Duration(seconds: 2), (_) async {
      handover |= await VaultLock.handoverRequested(storage);
    });
    // The Android notification starts only once files move, like the open
    // vault's peer syncs.
    var foreground = false;
    DateTime? lastNotice;
    final source = entry.peers
        .where((peer) => peer.nodeId == config.peerId)
        .firstOrNull
        ?.name;
    try {
      final result = await NextcloudSync(
        config,
        onProgress: (stage, path) {
          if (stage == 'idle') return;
          final now = DateTime.now();
          if (lastNotice != null &&
              now.difference(lastNotice!) < const Duration(milliseconds: 500)) {
            return;
          }
          lastNotice = now;
          final label = syncStageLabel(stage);
          SyncActivity.instance.progress(entry.name, label);
          if (foreground) {
            unawaited(SyncForeground.update('${entry.name} · $label'));
          } else if (Platform.isAndroid && stage.startsWith('sync-file')) {
            foreground = true;
            unawaited(SyncForeground.acquire('${entry.name} · $label'));
          }
        },
      ).sync(vault, trigger: 'peer-closed', isCancelled: () => stopped());
      _p2pClosedErrors[entry.id]?.remove(config.peerId);
      _p2pClosedReviews[entry.id]?.remove(config.peerId);
      unawaited(
        SyncNotices.instance.syncFinished(
          vaultId: entry.id,
          vault: entry.name,
          source: source,
          received: result.downloadedContent,
          conflicts: result.conflicts,
          stillWaits: (await waitingSyncReviews(storage)).isNotEmpty,
        ),
      );
      return !stopped();
    } on SyncNeedsReview {
      _p2pClosedErrors[entry.id]?.remove(config.peerId);
      (_p2pClosedReviews[entry.id] ??= {}).add(config.peerId!);
      unawaited(
        SyncNotices.instance.syncFinished(
          vaultId: entry.id,
          vault: entry.name,
          source: source,
          waits: true,
        ),
      );
      return false;
    } on Object catch (error) {
      // An offline peer is normal, not a failure, and a handover or an edit
      // only puts the sync off: the last failure stays as it was.
      final unreachable =
          error is PeerError ||
          error is SocketException ||
          error is TimeoutException ||
          error is HttpException &&
              !RegExp(r'\b[1-5]\d{2}\b').hasMatch(error.message);
      if (!stopped() && !unreachable && error is! SyncDeferred) {
        (_p2pClosedErrors[entry.id] ??= {})[config.peerId!] = friendlySyncError(
          error,
          peer: true,
        );
      }
      return false;
    } finally {
      SyncActivity.instance.finished(
        entry.name,
        error: _p2pClosedErrors[entry.id]?.values.lastOrNull,
      );
      if (foreground) await SyncForeground.release();
      watch.cancel();
      await VaultLock.release(storage, 'service');
    }
  }

  /// Running P2P services, the open vault's first.
  List<P2pService> get _p2pServices => [
    if (p2pService case final service? when service.running) service,
    for (final service in _p2pClosed.values)
      if (service.running) service,
  ];

  /// A paired device removed this one; the vault's service already forgot
  /// it. Once no vault pairs it, its tags and pause go too, like Remove here.
  void _peerUnpaired(String nodeId, String name) {
    final registry = vaultRegistry;
    if (registry == null) return;
    unawaited(workspace.refreshSyncConflicts());
    if (registry.entries.any(
      (entry) => entry.peers.any((peer) => peer.nodeId == nodeId),
    )) {
      return;
    }
    unawaited(() async {
      if (registry.pausedDevices.contains(nodeId)) {
        await registry.setDevicePaused(nodeId, false);
      }
      await registry.setDeviceTags(nodeId, const []);
      if (context.mounted) showSnack(context, '$name removed this device.');
    }());
  }

  /// A paired device offered this one a vault: keep it until the user
  /// answers in Settings > Devices.
  Future<void> _receiveVaultOffer(String from, VaultOffer offer) async {
    final registry = vaultRegistry;
    if (registry == null) return;
    final known = [
      for (final entry in registry.entries)
        for (final peer in entry.peers)
          if (peer.nodeId == from) peer.name,
    ];
    if (known.isEmpty) return;
    final pending = PendingVaultOffer(
      from: from,
      fromName: known.first,
      vaultName: offer.vaultName,
      offeredAt: DateTime.now().toUtc(),
    );
    try {
      // The secret first: an offer on the screen without it can't be accepted.
      await P2pService.holdOfferSecret(pending, offer.secret);
      await registry.addVaultOffer(pending);
    } on Object catch (error, stack) {
      PairSecrets.fault('keep the offer of ${pending.fromName}', error, stack);
      // The other device hears that the offer did not arrive.
      rethrow;
    }
    if (context.mounted) {
      showSnack(
        context,
        '${pending.fromName} offers the box ${pending.vaultName}. '
        'Answer in Settings > Devices.',
      );
    }
  }

  /// Gives [vaultId] to [nodeIds] (a tag's devices, SO.2): a new pair secret
  /// per device, offered through a vault it already syncs. Returns how many
  /// devices took the offer in.
  Future<int> giveVault(String vaultId, List<String> nodeIds) async {
    final registry = vaultRegistry;
    if (registry == null) return 0;
    final entry = registry.entries.where((e) => e.id == vaultId).firstOrNull;
    if (entry == null) return 0;
    var offered = 0;
    for (final nodeId in nodeIds) {
      final via = _p2pServices
          .where((service) => service.peers().any((p) => p.nodeId == nodeId))
          .firstOrNull;
      if (via == null) continue;
      SyncWhen.instance
        ..allow(vaultId)
        ..allow(via.vaultId);
      final name = via.peers().firstWhere((p) => p.nodeId == nodeId).name;
      final secret = P2pService.newSecret();
      // The device makes a new vault for it, also when it had this one before.
      await P2pService.forgetSyncState(entry.storage, nodeId);
      await P2pService.saveSecret(vaultId, nodeId, secret);
      final current = registry.entries.firstWhere((e) => e.id == vaultId);
      await registry.setPeers(vaultId, [
        for (final peer in current.peers)
          if (peer.nodeId != nodeId) peer,
        PeerEntry(nodeId: nodeId, name: name, pairedAt: DateTime.now().toUtc()),
      ]);
      bool ok;
      try {
        ok = await via.offerVault(
          nodeId,
          vaultName: entry.name,
          secret: secret,
        );
      } on Object {
        ok = false;
      }
      if (ok) {
        offered++;
        continue;
      }
      await P2pService.forgetSecret(vaultId, nodeId);
      final latest = registry.entries.firstWhere((e) => e.id == vaultId);
      await registry.setPeers(vaultId, [
        for (final peer in latest.peers)
          if (peer.nodeId != nodeId || current.peers.contains(peer)) peer,
      ]);
    }
    if (offered > 0) await _refreshVaultP2p(vaultId);
    return offered;
  }

  /// Accepts an offered vault as a new app-storage vault paired with the
  /// device that offered it, or declines it.
  Future<bool> _answerVaultOffer(PendingVaultOffer offer, bool accept) async {
    final registry = vaultRegistry;
    if (registry == null) return false;
    if (!accept) {
      await declineVaultOffer(registry, offer);
      return true;
    }
    final had = {for (final entry in registry.entries) entry.id};
    if (!await acceptVaultOffer(registry, offer)) return false;
    for (final entry in registry.entries) {
      if (!had.contains(entry.id)) SyncWhen.instance.allow(entry.id);
    }
    await syncClosedP2p();
    return true;
  }

  /// Lets a device just added to [vaultId] in: the open vault's service or
  /// the closed vault's background one re-reads its secrets.
  Future<void> _refreshVaultP2p(String vaultId) async {
    final registry = vaultRegistry;
    if (registry == null) return;
    if (vaultId == registry.activeId) {
      final service = p2pService;
      if (service != null && service.vaultId == vaultId) {
        await service.refreshPeers();
      } else {
        await startP2p();
      }
      return;
    }
    final closed = _p2pClosed[vaultId];
    if (closed != null) {
      await closed.refreshPeers();
    } else {
      await syncClosedP2p();
    }
  }

  /// Android, once per install: when any vault syncs (Nextcloud or another
  /// device) and battery saving may stop Anthorum, ask to let it run.
  ///
  /// Also asks for notifications first: without them Android hides the sync's
  /// progress notification, so a 30,000-file first sync ran with no sign in
  /// the shade (owner, 20 Dec 2026). Android shows its own prompt only while
  /// the permission is undecided, so asking at every vault open is harmless.
  Future<void> askKeepSyncingOnce() async {
    final registry = vaultRegistry;
    if (registry == null) return;
    final syncs = registry.entries.any(
      (entry) => entry.cloud != null || entry.peers.isNotEmpty,
    );
    if (!syncs) return;
    if (Platform.isAndroid) {
      try {
        await home.taskScheduler.requestPermission();
      } on Object {
        // No notifications: sync still runs, just without the shade entry.
      }
    }
    if (registry.keepSyncingAsked || !context.mounted) return;
    final status = await backgroundSyncStatus();
    if (status == null || status.ignoring || !context.mounted) return;
    // After the vault's first frame, not over the opening screen, and not over
    // another question, page or a message still to be read.
    do {
      await Future<void>.delayed(const Duration(seconds: 3));
      if (!context.mounted || registry.keepSyncingAsked) return;
    } while (Navigator.of(context).canPop() || snackShowing(context));
    registry.keepSyncingAsked = true;
    await registry.save();
    if (!context.mounted) return;
    final open = await showDialog<bool>(
      context: context,
      builder: (_) => KeepSyncingDialog(manufacturer: status.manufacturer),
    );
    if (open == true) {
      try {
        await openBatterySettings();
      } on Object {
        if (context.mounted) {
          showSnack(context, 'Battery settings are unavailable');
        }
      }
    }
  }
}
