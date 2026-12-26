import 'dart:async';
import 'dart:io';

import 'package:anthorum_ui/http_limits.dart';
import 'package:anthorum/p2p/p2p_node.dart';
import 'package:anthorum/p2p/p2p_service.dart';
import 'package:anthorum/p2p/partial_files.dart';
import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_p2p.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:typst_flutter/typst_flutter.dart' show PairedPeer;

import '../support/temp_dir.dart';

/// The node without its native part: 'a' is this device, so it leads every
/// other one.
class _Node implements P2pNode {
  final ports = <String, int>{};
  final asked = <String>[];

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
  Future<String> pairingCode(P2pVaultHost owner) async => 'code';

  @override
  Future<int> openPort(String peerId) async {
    asked.add(peerId);
    return ports[peerId] ?? (throw StateError('no port for $peerId'));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Vault vault;
  late _Node node;
  late List<PeerEntry> peers;
  late List<PeerEntry> recipients;
  late List<String> synced;
  late P2pService service;

  PeerEntry peer(String id) =>
      PeerEntry(nodeId: id, name: 'Device $id', pairedAt: DateTime.utc(2026));

  setUp(() async {
    // The binding's stand-in client answers 400 to everything.
    HttpOverrides.global = null;
    FlutterSecureStorage.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('p2p-service-');
    addTearDown(() => deleteTempDir(root));
    vault = Vault(await Directory('${root.path}/v').create());
    await vault.ensureCreated();
    node = _Node();
    peers = [];
    recipients = [];
    synced = [];
    service = P2pService(
      vaultId: 'v1',
      vault: vault,
      peers: () => peers,
      savePeers: (next) async => peers = next,
      recipients: () => recipients,
      saveRecipients: (next) async => recipients = next,
      syncPeer: (config) async {
        synced.add(config.peerId!);
        return true;
      },
      node: node,
    );
    addTearDown(service.stop);
  });

  Future<int> status(
    String path, {
    required String user,
    required String password,
    String method = 'GET',
  }) async {
    final front = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    front.listen((request) => unawaited(service.davServer!.handle(request)));
    final client = HttpClient();
    try {
      final request = await client.openUrl(
        method,
        Uri.parse('http://127.0.0.1:${front.port}$path'),
      );
      request.headers.set(
        HttpHeaders.authorizationHeader,
        basicAuth(user, password),
      );
      final response = await request.close();
      await response.drain<void>();
      return response.statusCode;
    } finally {
      client.close(force: true);
      await front.close(force: true);
    }
  }

  test('one device\'s fault does not keep the next from its sync', () async {
    peers = [peer('b'), peer('c')];
    final reachable = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => reachable.close(force: true));
    reachable.listen((request) => request.response.close());
    node.ports['c'] = reachable.port;
    await service.start();
    await service.syncAll();
    expect(node.asked, containsAllInOrder(['b', 'c']));
    expect(synced, ['c']);
  });

  test('a removed device leaves neither a way in nor a sync record', () async {
    peers = [peer('b')];
    await P2pService.saveSecret('v1', 'b', 'secret-b');
    await service.start();
    const note = '${VaultDavServer.rootPath}notes/a.typ';
    await vault.saveNote('notes/a.typ', '= A\n');
    expect(await status(note, user: 'b', password: 'secret-b'), 200);
    const state = '.anthorum/sync_state.peer-b.json';
    await vault.storage.writeText(state, '{}');
    final parts = await Directory.systemTemp.createTemp('p2p_parts');
    addTearDown(() => deleteTempDir(parts));
    final folder = PartialFiles.folder;
    PartialFiles.folder = () async => parts;
    addTearDown(() => PartialFiles.folder = folder);
    final part = await PartialFiles.of('b', 'half');
    await part.writeAsString('half a file');
    final other = await PartialFiles.of('c', 'half');
    await other.writeAsString('half a file');

    await service.removePeer('b');
    expect(await part.exists(), isFalse);
    expect(await other.exists(), isTrue);
    expect(peers, isEmpty);
    expect(await status(note, user: 'b', password: 'secret-b'), 401);
    expect(await vault.storage.exists(state), isFalse);
  });

  test('a share recipient reaches its share and nothing else', () async {
    final code = await service.shareInviteCode('family');
    await service.start();
    await service.paired(PairedPeer(code: code, nodeId: 'r', name: 'Mama'));
    expect(peers, isEmpty);
    expect(recipients.single.shares, ['family']);
    final secret = (await const FlutterSecureStorage().read(
      key: 'p2p-share-v1-r',
    ))!;
    const share = VaultDavServer.sharePath;
    // No package is built here: allowed, and not found.
    expect(await status('${share}family', user: 'r', password: secret), 404);
    expect(await status('${share}other', user: 'r', password: secret), 403);
    expect(
      await status(VaultDavServer.rootPath, user: 'r', password: secret),
      403,
    );
    await service.removeRecipient('r', shareId: 'family');
    expect(recipients, isEmpty);
    expect(await status('${share}family', user: 'r', password: secret), 401);
  });

  group('an offered vault', () {
    late VaultRegistry registry;
    final offer = PendingVaultOffer(
      from: 'b',
      fromName: 'Mac',
      vaultName: 'Family',
      offeredAt: DateTime.utc(2026),
    );

    setUp(() async {
      registry = VaultRegistry(File('${root.path}/vaults.json'), [], '');
      await registry.addVaultOffer(offer);
      await P2pService.holdOfferSecret(offer, 'pair-secret');
    });

    test('is paired with the device that offered it', () async {
      expect(
        await acceptVaultOffer(registry, offer, supportDirectory: root),
        isTrue,
      );
      final entry = registry.entries.single;
      expect(entry.name, 'Family');
      expect(entry.peers.single.nodeId, 'b');
      expect(registry.vaultOffers, isEmpty);
      expect(await P2pService.offerSecret(offer), isNull);
      expect(
        await const FlutterSecureStorage().read(key: 'p2p-dav-${entry.id}-b'),
        'pair-secret',
      );
    });

    test('stays when the vault cannot be made', () async {
      // A file where the folder of vaults should be.
      final blocked = File('${root.path}/blocked')..createSync();
      await expectLater(
        acceptVaultOffer(
          registry,
          offer,
          supportDirectory: Directory(blocked.path),
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(registry.entries, isEmpty);
      expect(registry.vaultOffers.single.id, offer.id);
      expect(await P2pService.offerSecret(offer), 'pair-secret');
    });

    test('says so when its secret is gone', () async {
      await P2pService.forgetOfferSecret(offer);
      expect(
        await acceptVaultOffer(registry, offer, supportDirectory: root),
        isFalse,
      );
      expect(registry.entries, isEmpty);
      expect(registry.vaultOffers, isEmpty);
    });
  });
}
