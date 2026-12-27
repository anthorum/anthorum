import 'dart:io';

import 'package:anthorum/p2p/p2p_node.dart';
import 'package:anthorum/p2p/p2p_service.dart';
import 'package:anthorum/p2p/pair_secrets.dart';
import 'package:anthorum/p2p/partial_files.dart';
import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/vault.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:typst_flutter/typst_flutter.dart' show PairedPeer;

import '../support/temp_dir.dart';

class _Node implements P2pNode {
  @override
  String? unavailable;

  @override
  Future<String?> attach(P2pVaultHost host) async => 'a';

  @override
  Future<void> detach(P2pVaultHost host) async {}

  @override
  void refreshAllowed() {}

  @override
  Future<void> releasePort(String peerId) async {}

  @override
  Future<int> openPort(String peerId) async => 1;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test('a pairing whose key is not kept works until the app closes', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(code: 'locked'),
    );
    final told = <String>[];
    PairSecrets.onFault = (doing, error) => told.add('$error');
    addTearDown(() {
      PairSecrets.onFault = null;
      messenger.setMockMethodCallHandler(channel, null);
    });
    final root = await Directory.systemTemp.createTemp('pair-secrets-');
    addTearDown(() => deleteTempDir(root));
    final folder = PartialFiles.folder;
    PartialFiles.folder = () async => Directory('${root.path}/partial');
    addTearDown(() => PartialFiles.folder = folder);
    final vault = Vault(root);
    await vault.ensureCreated();
    var peers = <PeerEntry>[];
    final service = P2pService(
      vaultId: 'v1',
      vault: vault,
      peers: () => peers,
      savePeers: (next) async => peers = next,
      syncPeer: (_) async => true,
      node: _Node(),
    );
    addTearDown(service.stop);
    await service.start();
    // The other device made its key at the same moment and counts on it.
    await service.paired(
      const PairedPeer(nodeId: 'b', name: 'Device b', code: 'code'),
    );
    expect(peers.single.nodeId, 'b');
    expect(told.single, contains('could not keep'));
    final password = (await service.peerConfig('b')).password;
    expect(password, isNotEmpty);
    // Another part of the app has the keys read again.
    await service.refreshPeers();
    expect((await service.peerConfig('b')).password, password);
    await P2pService.forgetSecret('v1', 'b');
    expect(await PairSecrets.read('p2p-dav-v1-b'), isNull);
  });
}
