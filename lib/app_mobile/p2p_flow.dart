part of '../app_mobile.dart';

/// P2P sync for the open vault. The node runs only while the vault has
/// paired devices or the Devices page is pairing one: an idle iroh endpoint
/// still costs network and battery.
extension _P2pFlow on _HomeScreenState {
  /// Devices paired with the open vault; 0 while no vault is registered.
  int get _pairedDeviceCount {
    final registry = vaultRegistry;
    if (registry == null) return 0;
    for (final entry in registry.entries) {
      if (entry.id == registry.activeId) return entry.peers.length;
    }
    return 0;
  }

  Future<void> _startP2p({bool force = false}) async {
    final registry = vaultRegistry;
    final opened = workspace.vault;
    if (registry == null || opened == null) return;
    final entry = registry.active;
    final current = _p2p;
    if (current != null &&
        current.vaultId == entry.id &&
        identical(current.vault, opened)) {
      if (!current.running) await current.start();
      return;
    }
    await _stopP2p();
    if (!force && entry.peers.isEmpty && entry.shareRecipients.isEmpty) {
      return;
    }
    late final P2pService service;
    service = P2pService(
      vaultId: entry.id,
      vault: opened,
      peers: () => registry.entries
          .firstWhere((item) => item.id == entry.id, orElse: () => entry)
          .peers,
      savePeers: (peers) => registry.setPeers(entry.id, peers),
      syncPeer: (config) =>
          workspace.syncNow(trigger: 'peer', configOverride: config),
      onPeerWrote: (_) => _queueP2pRescan(),
      onPeerAsked: (id) => unawaited(service.syncWith(id)),
      recipients: () => registry.entries
          .firstWhere((item) => item.id == entry.id, orElse: () => entry)
          .shareRecipients,
      saveRecipients: (recipients) =>
          registry.setShareRecipients(entry.id, recipients),
      sharePackage: (id) async {
        final current = workspace.index;
        if (current == null || !identical(workspace.vault, opened)) {
          return readLivePackage(opened.storage, id);
        }
        return currentLivePackage(opened.storage, current, id);
      },
    );
    _p2p = service;
    workspace.peerConfigFor = service.configForConflict;
    await service.start();
    _p2pTimer?.cancel();
    _p2pTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (_p2p == service && service.running) unawaited(service.syncAll());
    });
    unawaited(service.syncAll());
  }

  /// A peer's writes arrive in bursts; one rescan after they settle.
  void _queueP2pRescan() {
    _p2pRescanTimer?.cancel();
    _p2pRescanTimer = Timer(
      const Duration(seconds: 2),
      () =>
          unawaited(workspace.refreshIndex(updateStatus: false, always: true)),
    );
  }

  Future<void> _stopP2p() async {
    _p2pRescanTimer?.cancel();
    _p2pTimer?.cancel();
    _p2pTimer = null;
    final service = _p2p;
    _p2p = null;
    workspace.peerConfigFor = null;
    if (service != null) {
      await service.stop();
      service.dispose();
    }
  }

  Future<void> _showDevices() async {
    await _startP2p(force: true);
    final service = _p2p;
    if (!mounted || service == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            DevicesPage(service: service, peerErrors: workspace.peerSyncErrors),
      ),
    );
    // Pairing opened the node; keep it only if a device is now paired.
    final active = vaultRegistry?.active;
    if (_p2p == service &&
        (active == null ||
            (active.peers.isEmpty && active.shareRecipients.isEmpty))) {
      await _stopP2p();
    }
  }

  /// Every vault and paired device on one screen (Settings > Devices).
  Future<void> _showSyncOverview() async {
    final registry = vaultRegistry;
    if (registry == null || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SyncOverviewPage(
          load: () async {
            final opened = workspace.vault;
            return SyncOverview.build(
              registry.entries,
              activeId: registry.activeId,
              tags: registry.deviceTags,
              pending: {
                if (opened != null)
                  for (final peer in registry.active.peers)
                    peer.nodeId: opened
                        .pendingSyncWritesFor(peer.nodeId)
                        .length,
              },
              errors: workspace.peerSyncErrors,
            );
          },
          onSetTags: registry.setDeviceTags,
          onPair: workspace.vault == null ? null : _showDevices,
          onSyncNow: (nodeId) async {
            await _startP2p();
            return await _p2p?.syncWith(nodeId) ?? false;
          },
        ),
      ),
    );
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
  Future<void> _syncClosedP2p() async {
    final registry = vaultRegistry;
    if (registry == null) return;
    final wanted = {
      for (final entry in registry.entries)
        if (entry.id != registry.activeId &&
            entry.shareSource == null &&
            (entry.peers.isNotEmpty || entry.shareRecipients.isNotEmpty))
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
      service = P2pService(
        vaultId: entry.id,
        vault: vault,
        peers: () => registry.entries
            .firstWhere((item) => item.id == entry.id, orElse: () => entry)
            .peers,
        savePeers: (peers) => registry.setPeers(entry.id, peers),
        syncPeer: (config) => _syncClosedVault(vault, config),
        onPeerAsked: (id) => unawaited(service.syncWith(id)),
        recipients: () => registry.entries
            .firstWhere((item) => item.id == entry.id, orElse: () => entry)
            .shareRecipients,
        saveRecipients: (recipients) =>
            registry.setShareRecipients(entry.id, recipients),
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
    _p2pClosedTimer = Timer.periodic(_closedSyncEvery, (_) {
      for (final service in _p2pClosed.values.toList()) {
        if (service.running) unawaited(service.syncAll());
      }
    });
    for (final service in _p2pClosed.values.toList()) {
      unawaited(service.syncAll());
    }
  }

  Future<void> _stopClosedP2p() async {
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
  Future<bool> _syncClosedVault(Vault vault, NextcloudConfig config) async {
    final storage = vault.storage;
    if (!await VaultLock.acquire(
      storage,
      'service',
      validFor: const Duration(minutes: 5),
    )) {
      return false;
    }
    var handover = false;
    final watch = Timer.periodic(const Duration(seconds: 2), (_) async {
      handover |= await VaultLock.handoverRequested(storage);
    });
    try {
      await NextcloudSync(
        config,
      ).sync(vault, trigger: 'peer-closed', isCancelled: () => handover);
      return !handover;
    } on Object {
      return false;
    } finally {
      watch.cancel();
      await VaultLock.release(storage, 'service');
    }
  }
}
