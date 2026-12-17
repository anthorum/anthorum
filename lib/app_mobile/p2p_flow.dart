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

  /// One start or stop at a time: two overlapping starts would each make a
  /// service, and a stop finishing late would switch off the new node.
  Future<void> _startP2p({bool force = false}) =>
      _p2pSteps.run(() => _startP2pNow(force: force));

  Future<void> _stopP2p() => _p2pSteps.run(_stopP2pNow);

  Future<void> _startP2pNow({bool force = false}) async {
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
    await _stopP2pNow();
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

  Future<void> _stopP2pNow() async {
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
        builder: (_) => DevicesPage(
          service: service,
          vaultName: vaultRegistry?.active.name ?? 'this vault',
          noteCount: workspace.index?.notesByPath.length,
          peerErrors: workspace.peerSyncErrors,
        ),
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
          onRemove: _removeDevice,
        ),
      ),
    );
  }

  /// Unpairs a device from every vault it syncs. The open vault goes through
  /// the running node so its keystore secret and port close too.
  Future<void> _removeDevice(String nodeId) async {
    final registry = vaultRegistry;
    if (registry == null) return;
    for (final entry in [...registry.entries]) {
      if (!entry.peers.any((peer) => peer.nodeId == nodeId)) continue;
      final service = _p2p;
      if (entry.id == registry.activeId && service != null) {
        await service.removePeer(nodeId);
      } else {
        await registry.setPeers(entry.id, [
          for (final peer in entry.peers)
            if (peer.nodeId != nodeId) peer,
        ]);
      }
    }
  }
}
