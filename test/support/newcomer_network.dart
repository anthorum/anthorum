// Two phones without a network: a stand-in for each one's node, which hands
// requests to the other on this computer, and the second phone itself.
import 'dart:async';
import 'dart:io';

import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/p2p_node.dart';
import 'package:anthorum/p2p/p2p_service.dart';
import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/vault.dart';
import 'package:typst_flutter/typst_flutter.dart' show PairedPeer;

class StandInNode implements P2pNode {
  StandInNode(this.id, this.name);

  /// Node ids are long; the device with the smaller one syncs.
  final String id;
  final String name;
  StandInNode? other;
  HttpServer? _front;
  P2pVaultHost? host;
  P2pVaultHost? _codeOwner;

  @override
  bool get running => _front != null;

  @override
  String? get unavailable => null;

  @override
  String get nodeId => id;

  @override
  String get deviceName => name;

  @override
  Future<String?> attach(P2pVaultHost host) async {
    this.host = host;
    if (_front == null) {
      final front = _front = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      front.listen((request) {
        final server = this.host?.davServer;
        if (server != null) return unawaited(server.handle(request));
        // The vault is gone from this phone.
        request.response.statusCode = HttpStatus.serviceUnavailable;
        unawaited(request.response.close());
      });
    }
    return id;
  }

  @override
  Future<void> detach(P2pVaultHost host) async {}

  @override
  void refreshAllowed() {}

  @override
  Future<void> releasePort(String peerId) async {}

  @override
  Future<String> pairingCode(P2pVaultHost owner) async {
    _codeOwner = owner;
    return 'code-of-$id';
  }

  @override
  Future<PairedPeer> pair(String code) async {
    final owner = other!._codeOwner;
    if (owner == null) throw StateError('that code is gone');
    other!._codeOwner = null;
    await owner.paired(PairedPeer(nodeId: id, name: name, code: code));
    return PairedPeer(nodeId: other!.id, name: other!.name, code: code);
  }

  @override
  void retireCode(String code) => _codeOwner = null;

  @override
  Future<int> openPort(String peerId) async => other!._front!.port;

  @override
  Future<String> peerRoute(String peerId) async => 'lan';

  Future<void> close() async => _front?.close(force: true);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The other person's phone: the sync of the app, without its screens.
class SecondPhone {
  SecondPhone(this.folder, this.first) : vault = Vault(folder) {
    node = StandInNode('a' * 64, 'Galaxy of Oskar');
    node.other = first;
    first.other = node;
    service = P2pService(
      vaultId: 'second',
      vault: vault,
      peers: () => _peers,
      savePeers: (next) async => _peers = next,
      syncPeer: (config) async {
        await NextcloudSync(config).sync(vault);
        return true;
      },
      node: node,
      onPeerAsked: (id) => unawaited(service.syncWith(id)),
    );
  }

  final Directory folder;
  final Vault vault;
  final StandInNode first;
  late final StandInNode node;
  late final P2pService service;
  var _peers = <PeerEntry>[];

  /// Whether the first phone shows a code to scan.
  bool get seesCode => first._codeOwner != null;

  /// Scans the code on the first phone's page.
  Future<void> scan() async {
    await vault.ensureCreated();
    await service.start();
    await service.pair('code-of-${first.id}');
  }

  /// The code this phone shows for its vault.
  Future<String> showCode() async {
    await vault.ensureCreated();
    await service.start();
    return service.pairingCode();
  }

  Future<void> sync() => service.syncAll();

  Future<void> close() async {
    await service.stop();
    service.dispose();
    await node.close();
  }
}

/// The network of a job: this computer only, where the two phones meet.
class ThisComputerOnly extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..connectionFactory = (url, proxyHost, proxyPort) {
          if (url.host != InternetAddress.loopbackIPv4.address) {
            throw SocketException('no network in a job: ${url.host}');
          }
          return Socket.startConnect(url.host, url.port);
        };
}
