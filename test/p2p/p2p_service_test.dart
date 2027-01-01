import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum_ui/http_limits.dart';
import 'package:anthorum/p2p/p2p_node.dart';
import 'package:anthorum/p2p/p2p_service.dart';
import 'package:anthorum/p2p/partial_files.dart';
import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/sync_review.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_p2p.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        GroupMember,
        GroupRole,
        GroupSpace,
        createGroupSpace,
        groupDeviceId,
        groupSpacePath,
        markGroupLeft,
        readGroupSpace,
        settleGroupRoles,
        writeGroupMe;
import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:typst_flutter/typst_flutter.dart'
    show PairedPeer, PeerError, PeerErrorKind;

import '../support/temp_dir.dart';

/// The node without its native part: 'a' is this device, so it leads every
/// other one.
class _Node implements P2pNode {
  final ports = <String, int>{};
  final asked = <String>[];

  @override
  String? unavailable;

  String route = 'offline';

  @override
  Future<String> peerRoute(String peerId) async => route;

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
  late List<String> written;
  late P2pService service;
  late List<bool> bigFiles;
  Future<void> Function()? onSavePeers;
  final paused = <String>{};
  var held = false;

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
    written = [];
    bigFiles = [];
    onSavePeers = null;
    paused.clear();
    held = false;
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
      onBigFile: bigFiles.add,
      onPeerWrote: written.add,
    );
    addTearDown(service.stop);
  });

  Future<int> status(
    String path, {
    required String user,
    required String password,
    String method = 'GET',
    List<int> body = const [],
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
      request.add(body);
      final response = await request.close();
      await response.drain<void>();
      return response.statusCode;
    } finally {
      client.close(force: true);
      await front.close(force: true);
    }
  }

  test('a vault that is closed ends its connections to the end', () async {
    await service.start();
    final faults = <Object>[];
    await runZonedGuarded(() async {
      service.dispose();
      await service.stop();
      await pumpEventQueue();
    }, (error, _) => faults.add(error));
    expect(faults, isEmpty);
    expect(service.running, isFalse);
  });

  /// The other device, answering on a port: it lets this one in once
  /// [letsIn] says so.
  Future<List<String>> other(bool Function(int asked) letsIn) async {
    final asked = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      await request.drain<void>();
      asked.add(request.uri.path);
      request.response.statusCode =
          request.method == 'POST' && !letsIn(asked.length)
          ? HttpStatus.unauthorized
          : HttpStatus.noContent;
      await request.response.close();
    });
    node.ports['b'] = server.port;
    return asked;
  }

  Future<P2pService> scanning({
    Future<PairedPeer> Function(String code)? answers,
  }) async {
    final wait = P2pService.helloWait;
    P2pService.helloWait = Duration.zero;
    addTearDown(() => P2pService.helloWait = wait);
    final folder = PartialFiles.folder;
    PartialFiles.folder = () async => Directory('${root.path}/partial');
    addTearDown(() => PartialFiles.folder = folder);
    final scanner = P2pService(
      vaultId: 'v1',
      vault: vault,
      peers: () => peers,
      savePeers: (next) async {
        await onSavePeers?.call();
        peers = next;
      },
      syncPeer: (config) async {
        synced.add(config.peerId!);
        return true;
      },
      isPaused: paused.contains,
      isHeld: () => held,
      onConnected: (id) async => paused.remove(id),
      node: node,
      pairNative:
          answers ??
          (code) async =>
              const PairedPeer(nodeId: 'b', name: 'Phone', code: 'code'),
    );
    addTearDown(scanner.stop);
    await scanner.start();
    return scanner;
  }

  test('a first refusal after pairing is asked again', () async {
    final asked = await other((count) => count > 2);
    final scanner = await scanning();
    expect((await scanner.pair('code')).name, 'Phone');
    expect(asked, List.filled(3, VaultDavServer.helloPath));
    expect(peers.map((p) => p.nodeId), ['b']);
  });

  test('a code that no longer works says so and pairs nothing', () async {
    final asked = await other((_) => false);
    final scanner = await scanning();
    await expectLater(
      scanner.pair('code'),
      throwsA(
        isA<PeerError>().having((e) => e.message, 'said', P2pService.staleCode),
      ),
    );
    expect(asked, hasLength(P2pService.helloTries));
    expect(peers, isEmpty);
  });

  test('a stale code leaves an older pairing as it was', () async {
    peers = [peer('b')];
    await P2pService.saveSecret('v1', 'b', 'secret-b');
    const record = '.anthorum/sync_state.peer-b.json';
    await vault.storage.writeText(record, '{"kept": true}');
    await other((_) => false);
    final scanner = await scanning();
    // A sync may start as soon as the pairing works again.
    final recordThere = <bool>[];
    onSavePeers = () async =>
        recordThere.add(await vault.storage.exists(record));
    await expectLater(scanner.pair('code'), throwsA(isA<PeerError>()));
    expect(recordThere, [false, true]);
    expect(peers.single.pairedAt, DateTime.utc(2026));
    expect(await vault.storage.readText(record), '{"kept": true}');
    expect(
      await const FlutterSecureStorage().read(key: 'p2p-dav-v1-b'),
      'secret-b',
    );
  });

  test('a device that does not answer is told in seconds, and a late yes '
      'still connects', () async {
    final limit = P2pService.pairWait;
    P2pService.pairWait = const Duration(milliseconds: 20);
    addTearDown(() => P2pService.pairWait = limit);
    await other((_) => true);
    final answer = Completer<PairedPeer>();
    final scanner = await scanning(answers: (_) => answer.future);
    await expectLater(
      scanner.pair('code'),
      throwsA(
        isA<PeerError>().having((e) => e.message, 'said', P2pService.noAnswer),
      ),
    );
    expect(peers, isEmpty);
    answer.complete(const PairedPeer(nodeId: 'b', name: 'Phone', code: 'code'));
    // The Share page closes this service only after that.
    await scanner.pairingEnds;
    expect(peers.map((p) => p.nodeId), ['b']);
  });

  test('connecting a paused device again ends the pause', () async {
    await other((_) => true);
    final scanner = await scanning();
    paused.add('b');
    await scanner.pair('code');
    expect(paused, isEmpty);
    paused.add('c');
    await scanner.paired(
      const PairedPeer(nodeId: 'c', name: 'Tablet', code: 'mine'),
    );
    expect(paused, isEmpty);
  });

  test('while sync waits nobody is let in and nothing goes out, and then the '
      'other device is asked', () async {
    final asked = await other((_) => true);
    final scanner = await scanning();
    peers = [peer('b')];
    held = true;
    expect(scanner.allowedPeers, isEmpty);
    await scanner.syncAll(ask: true);
    expect(await scanner.syncWith('b'), isFalse);
    expect(asked, isEmpty);
    expect(synced, isEmpty);
    // Not a pause: the person set none.
    expect(scanner.paused('b'), isFalse);

    held = false;
    expect(scanner.allowedPeers, ['b']);
    await scanner.syncAll(ask: true);
    expect(asked.isNotEmpty || synced.isNotEmpty, isTrue);
  });

  test('a sync that did not start says why', () async {
    await other((_) => true);
    final scanner = await scanning();
    peers = [peer('b')];
    Future<String> why(String route) {
      node.route = route;
      return scanner.whyNot(peers.single);
    }

    expect(await why('offline'), contains('can’t be reached'));
    expect(await why('refused'), contains('does not let this device in'));
    expect(await why('lan'), contains('is connected'));
    paused.add('b');
    expect(await why('lan'), 'Syncing with Device b is paused');
  });

  test('a device that does not know this box is told apart', () async {
    await other((_) => false);
    final scanner = await scanning();
    peers = [peer('b')];
    node.route = 'lan';
    expect(await scanner.whyNot(peers.single), contains('not for this box'));
  });

  test('a slow connection is waited for when a person asked', () async {
    final limit = P2pService.probeTimeout;
    P2pService.probeTimeout = const Duration(milliseconds: 50);
    addTearDown(() => P2pService.probeTimeout = limit);
    final slow = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => slow.close(force: true));
    slow.listen((request) async {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await request.response.close();
    });
    peers = [peer('b')];
    await service.start();
    node.ports['b'] = slow.port;
    expect(await service.syncWith('b'), isFalse);
    expect(synced, isEmpty);
    expect(await service.syncWith('b', patient: true), isTrue);
    expect(synced, ['b']);
  });

  test('what the node says of a failed code is said in plain words', () async {
    Future<String> said(PeerErrorKind kind, String message) async {
      final scanner = await scanning(
        answers: (_) async => throw PeerError(kind: kind, message: message),
      );
      try {
        await scanner.pair('code');
      } on PeerError catch (error) {
        return error.message;
      }
      return '';
    }

    expect(
      await said(PeerErrorKind.timeout, 'Device did not answer'),
      P2pService.noAnswer,
    );
    expect(
      await said(PeerErrorKind.unreachable, 'connection lost'),
      P2pService.noAnswer,
    );
    expect(
      await said(PeerErrorKind.pairingRefused, 'Pairing code was already used'),
      P2pService.staleCode,
    );
  });

  test('the question after pairing needs the pair\'s secret', () async {
    peers = [peer('b')];
    await P2pService.saveSecret('v1', 'b', 'secret-b');
    await service.start();
    Future<int> hello(String password) => status(
      VaultDavServer.helloPath,
      user: 'b',
      password: password,
      method: 'POST',
    );
    expect(await hello('secret-b'), 204);
    expect(await hello('wrong'), 401);
  });

  test(
    'a stale code leaves the deletions the other device was asked for',
    () async {
      peers = [peer('b').copyWith(lastSyncAt: DateTime.utc(2026))];
      await P2pService.saveSecret('v1', 'b', 'secret-b');
      await vault.storage.writeText(
        '.anthorum/deleted_waiting.json',
        '{"b": ["notes/gone.typ"]}',
      );
      await other((_) => false);
      final scanner = await scanning();
      expect(scanner.waitingFor('b', null), {'notes/gone.typ'});
      await expectLater(scanner.pair('code'), throwsA(isA<PeerError>()));
      expect(scanner.waitingFor('b', null), {'notes/gone.typ'});
    },
  );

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

  test('the list a reader could not put is shown with their news', () async {
    peers = [peer('b')];
    await P2pService.saveSecret('v1', 'b', 'secret-b');
    final hers = Vault(await Directory('${root.path}/hers').create());
    await hers.ensureCreated();
    for (final (storage, me) in [
      (vault.storage, 'teo'),
      (hers.storage, 'ana'),
    ]) {
      await createGroupSpace(
        storage,
        GroupSpace(
          id: 'trip',
          name: 'Trip',
          rolesAt: 5,
          members: [
            for (final (id, role, node) in const [
              ('teo', GroupRole.owner, 'a'),
              ('ana', GroupRole.read, 'b'),
            ])
              GroupMember(
                id: id,
                name: id,
                role: role,
                knowsRoles: true,
                devices: {groupDeviceId(node): 'Phone $node'},
              ),
          ],
        ),
      );
      await writeGroupMe(storage, me);
      await settleGroupRoles(storage);
    }
    await markGroupLeft(hers.storage, 'ana', now: DateTime.now());
    // A changed app that also says more than a reader may.
    final list =
        jsonDecode(await hers.storage.readText(groupSpacePath))
            as Map<String, Object?>;
    (((list['members']! as List).first as Map)['devices'] as Map)[groupDeviceId(
          'f',
        )] =
        'Tablet';
    await service.start();
    written.clear();

    expect(
      await status(
        '${VaultDavServer.rootPath}$groupSpacePath',
        user: 'b',
        password: 'secret-b',
        method: 'PUT',
        body: utf8.encode(jsonEncode(list)),
      ),
      VaultDavServer.refusedStatus,
    );
    expect((await readGroupSpace(vault.storage))!.member('ana')!.left, isTrue);
    expect(written, [groupSpacePath]);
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
    await saveSyncReview(
      vault.storage,
      SyncReview(remote: 'b', at: DateTime.utc(2026), items: const []),
    );
    await savePutBack(vault.storage, 'b', {'notes/a.typ'});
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
    expect(await waitingSyncReviews(vault.storage), isEmpty);
    expect(await readPutBack(vault.storage, 'b'), isEmpty);
  });

  test('a device paired again starts without the old sync record', () async {
    final folder = PartialFiles.folder;
    PartialFiles.folder = () async => Directory('${root.path}/partial');
    addTearDown(() => PartialFiles.folder = folder);
    peers = [peer('b')];
    await P2pService.saveSecret('v1', 'b', 'secret-b');
    await service.start();
    const state = '.anthorum/sync_state.peer-b.json';
    const other = '.anthorum/sync_state.peer-c.json';
    await vault.storage.writeText(state, '{}');
    await vault.storage.writeText(other, '{}');
    await service.paired(
      const PairedPeer(nodeId: 'b', name: 'Device b', code: 'code'),
    );
    expect(peers.map((p) => p.nodeId), ['b']);
    expect(await vault.storage.exists(state), isFalse);
    expect(await vault.storage.exists(other), isTrue);
  });

  test('an offer that could not be kept is not taken in', () async {
    peers = [peer('b')];
    await P2pService.saveSecret('v1', 'b', 'secret-b');
    final offered = P2pService(
      vaultId: 'v1',
      vault: vault,
      peers: () => peers,
      savePeers: (next) async => peers = next,
      syncPeer: (_) async => true,
      node: node,
      onOffer: (_, _) async => throw const FileSystemException('full'),
    );
    addTearDown(offered.stop);
    await offered.start();
    final front = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => front.close(force: true));
    front.listen((request) => unawaited(offered.davServer!.handle(request)));
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final request = await client.post(
      '127.0.0.1',
      front.port,
      VaultDavServer.offerPath,
    );
    request.headers.set(
      HttpHeaders.authorizationHeader,
      basicAuth('b', 'secret-b'),
    );
    request.write('{"vault": "Family", "secret": "${P2pService.newSecret()}"}');
    final response = await request.close();
    await response.drain<void>();
    expect(response.statusCode, HttpStatus.internalServerError);
  });

  group('while a paired device sends a big file', () {
    final bytes = Uint8List(PartialFiles.minBytes)..fillRange(0, 9, 7);
    final hash = sha256.convert(bytes).toString();
    late HttpServer front;
    late HttpClient client;

    setUp(() async {
      final folder = PartialFiles.folder;
      PartialFiles.folder = () async => Directory('${root.path}/partial');
      addTearDown(() => PartialFiles.folder = folder);
      peers = [peer('b')];
      await P2pService.saveSecret('v1', 'b', 'secret-b');
      await service.start();
      front = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      front.listen((request) => unawaited(service.davServer!.handle(request)));
      client = HttpClient();
      addTearDown(() async {
        client.close(force: true);
        await front.close(force: true);
      });
    });

    Future<HttpClientRequest> put(String path) async {
      final request = await client.openUrl(
        'PUT',
        Uri.parse('http://127.0.0.1:${front.port}$path'),
      );
      request.headers.set(
        HttpHeaders.authorizationHeader,
        basicAuth('b', 'secret-b'),
      );
      return request;
    }

    Future<HttpClientRequest> part() async {
      final request = await put('${VaultDavServer.uploadPath}$hash');
      request.contentLength = bytes.length;
      request.headers.set(VaultDavServer.uploadLengthHeader, '0');
      request.add(Uint8List.sublistView(bytes, 0, 1000));
      await request.flush();
      return request;
    }

    Future<void> until(bool Function() ready) async {
      for (var i = 0; i < 100 && !ready(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(ready(), isTrue);
    }

    test('it is not synced before the file is whole', () async {
      final sending = await part();
      await until(() => service.movesBigFile('b'));
      // Longer than a quiet line needs to count as synced.
      await Future<void>.delayed(const Duration(milliseconds: 3500));
      expect(peers.single.lastSyncAt, isNull);
      sending.add(Uint8List.sublistView(bytes, 1000));
      await (await sending.close()).drain<void>();
      expect(service.movesBigFile('b'), isTrue, reason: 'not in place yet');

      final last = await put('${VaultDavServer.rootPath}assets/film.bin');
      last.contentLength = 0;
      last.headers.set(VaultDavServer.uploadHeader, hash);
      expect((await last.close()).statusCode, 201);
      await until(() => !service.movesBigFile('b'));
      expect(peers.single.lastSyncAt, isNotNull);
      expect(bigFiles, [true, false]);
    });

    test('a broken line counts for a while, then no longer', () async {
      final wait = P2pService.bigFileWait;
      P2pService.bigFileWait = const Duration(milliseconds: 300);
      addTearDown(() => P2pService.bigFileWait = wait);
      final sending = await part();
      unawaited(sending.done.then((_) {}, onError: (_) {}));
      await until(() => service.movesBigFile('b'));
      client.close(force: true);
      await until(() => !service.movesBigFile('b'));
      expect(peers.single.lastSyncAt, isNull);
      expect(bigFiles, [true, false]);
    });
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

    test('is not in the list when it could not be saved', () async {
      final blocked = File('${root.path}/no-folder')..createSync();
      final full = VaultRegistry(File('${blocked.path}/vaults.json'), [], '');
      await expectLater(
        full.addVaultOffer(offer),
        throwsA(isA<FileSystemException>()),
      );
      expect(full.vaultOffers, isEmpty);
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

  test(
    'a device is let in or not from the moment it is paused or resumed',
    () async {
      final entry = VaultEntry(
        id: 'journal',
        name: 'Journal',
        path: root.path,
        peers: [peer('b')],
      );
      final registry = VaultRegistry(File('${root.path}/vaults.json'), [
        entry,
      ], '');
      final made = vaultP2pService(
        registry,
        entry,
        vault,
        syncPeer: (_) async => true,
        onPeerAsked: (_) {},
        onOffer: (_, _) {},
        onUnpaired: (_, _) {},
      );
      expect(made.allowedPeers, ['b']);
      await registry.setDevicePaused('b', true);
      expect(made.allowedPeers, isEmpty);
      await registry.setDevicePaused('b', false);
      expect(made.allowedPeers, ['b']);
    },
  );
}
