import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/p2p_node.dart';
import 'package:anthorum/p2p/p2p_service.dart';
import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/p2p/sync_files.dart';
import 'package:anthorum/p2p/sync_overview.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_id.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/settings/sync_parts.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

/// The node without its native part; its port leads to [other]'s server.
class _Node implements P2pNode {
  _Node(this.id);

  final String id;
  int? port;

  @override
  String? unavailable;
  @override
  String get deviceName => 'Device $id';
  @override
  Future<String?> attach(P2pVaultHost host) async => id;
  @override
  Future<void> detach(P2pVaultHost host) async {}
  @override
  void refreshAllowed() {}
  @override
  Future<int> openPort(String peerId) async => port!;
  @override
  Future<String> peerRoute(String peerId) async => 'lan';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// One device: 'a' leads, 'b' serves.
class _Device {
  _Device(this.id, String other, this.folder) : vault = Vault(folder) {
    peers = [
      PeerEntry(
        nodeId: other,
        name: 'Device $other',
        pairedAt: DateTime.utc(2026),
      ),
    ];
    restart();
  }

  final String id;
  final Directory folder;
  Vault vault;
  late List<PeerEntry> peers;
  late _Node node;
  late P2pService service;

  /// Changes that wait here for a person's yes.
  int reviews = 0;

  /// What syncs, instead of the engine.
  Future<bool> Function(NextcloudConfig config)? engine;

  PeerEntry get other => peers.single;

  /// A new start of the app: only what is on the disk is still known.
  void restart() {
    vault = Vault(folder);
    node = _Node(id);
    service = P2pService(
      vaultId: 'v',
      vault: vault,
      peers: () => peers,
      savePeers: (next) async => peers = next,
      syncPeer: (config) async {
        if (engine case final run?) return run(config);
        await NextcloudSync(config).sync(vault, trigger: 'peer');
        return true;
      },
      node: node,
      reviewCount: (_) => reviews,
    );
  }

  Future<Set<String>> waiting() async => service.waitingFor(
    other.nodeId,
    await listSyncFiles(vault.storage),
    known: (await service.knownFiles())[other.nodeId] ?? const {},
  );

  String get line => deviceState(
    SyncOverview.build([
      VaultEntry(id: 'v', name: 'Journal', path: folder.path, peers: peers),
    ], activeId: 'v').devices.single,
  );
}

void main() {
  late _Device a, b;
  late HttpServer front;

  /// Answers a request to b before its server does: an older app, a fault.
  late bool Function(HttpRequest request)? before;

  void notFound(HttpRequest request) {
    request.response.statusCode = HttpStatus.notFound;
    unawaited(request.response.close());
  }

  Future<void> connect() async {
    a.node.port = front.port;
    await a.service.start();
    await b.service.start();
  }

  setUp(() async {
    HttpOverrides.global = null;
    FlutterSecureStorage.setMockInitialValues({});
    final root = await Directory.systemTemp.createTemp('sync-confirm-');
    addTearDown(() => deleteTempDir(root));
    a = _Device('a', 'b', await Directory('${root.path}/a').create());
    b = _Device('b', 'a', await Directory('${root.path}/b').create());
    await a.vault.ensureCreated();
    await b.vault.ensureCreated();
    await P2pService.saveSecret('v', 'a', 'secret');
    await P2pService.saveSecret('v', 'b', 'secret');
    before = null;
    front = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    front.listen((request) {
      if (before?.call(request) ?? false) return;
      final server = b.service.davServer;
      if (server == null) return notFound(request);
      unawaited(server.handle(request));
    });
    addTearDown(() => front.close(force: true));
    addTearDown(() => Future.wait([a.service.stop(), b.service.stop()]));
    await connect();
  });

  test(
    'both say Synced once both ended the run, and have one vault id',
    () async {
      expect(a.line, 'Not synced yet');
      await a.vault.saveNote('notes/a.typ', 'from a');
      await b.vault.saveNote('notes/b.typ', 'from b');
      expect(await a.service.syncWith('b'), isTrue);
      expect(a.line, 'Synced just now');
      expect(b.other.confirmedAt, isNotNull);
      expect(await a.waiting(), isEmpty);
      expect(await b.waiting(), isEmpty);
      final id = await readVaultId(a.vault.storage);
      expect(id, hasLength(32));
      expect(await readVaultId(b.vault.storage), id);
    },
  );

  test('a run that stopped halfway is contact, not Synced', () async {
    a.engine = (config) async {
      await NextcloudSync(config).sync(a.vault);
      return false;
    };
    expect(await a.service.syncWith('b'), isFalse);
    expect(a.other.confirmedAt, isNull);
    // The serving side counts a quiet line as the end of the contact.
    await Future<void>.delayed(const Duration(milliseconds: 3300));
    expect(b.other.lastSyncAt, isNotNull);
    expect(b.other.confirmedAt, isNull);
    expect(b.line, 'Not confirmed yet');
  });

  test('no Synced here when the answer to the end got lost', () async {
    var posts = 0;
    before = (request) {
      if (request.uri.path != VaultDavServer.confirmPath || ++posts < 2) {
        return false;
      }
      request.response.statusCode = HttpStatus.internalServerError;
      unawaited(request.response.close());
      return true;
    };
    expect(await a.service.syncWith('b'), isTrue);
    expect(a.line, 'Not confirmed yet');
    before = null;
    await a.service.syncWith('b');
    expect(a.line, 'Synced just now');
  });

  test('an older app that serves syncs, and is said to be older', () async {
    before = (request) {
      if (request.uri.path != VaultDavServer.confirmPath) return false;
      notFound(request);
      return true;
    };
    await a.vault.saveNote('notes/a.typ', 'from a');
    expect(await a.service.syncWith('b'), isTrue);
    expect(await b.vault.storage.exists('notes/a.typ'), isTrue);
    expect(a.line, 'Needs an app update');
    expect(await a.waiting(), isEmpty);
    // It was updated.
    before = null;
    await a.service.syncWith('b');
    expect(a.line, 'Synced just now');
  });

  test('an older app that leads is said to be older', () async {
    // What it does: the engine alone, without the two messages.
    await NextcloudSync(await a.service.peerConfig('b')).sync(a.vault);
    await Future<void>.delayed(const Duration(milliseconds: 3300));
    expect(b.line, 'Needs an app update');
  });

  test('days away and a restart: Synced stays, a change waits', () async {
    await a.vault.saveNote('notes/a.typ', 'from a');
    await b.vault.saveNote('notes/b.typ', 'from b');
    await a.service.syncWith('b');
    await Future.wait([a.service.stop(), b.service.stop()]);
    a.restart();
    b.restart();
    await connect();
    final away = DateTime.now().subtract(const Duration(days: 3));
    a.peers = [a.other.copyWith(confirmedAt: away, lastSyncAt: away)];
    // What came in the last run is not taken for new.
    expect(await a.waiting(), isEmpty);
    expect(await b.waiting(), isEmpty);
    expect(a.line, 'Synced 3 d ago');
    // Written by another program, so only the disk knows.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    for (final device in [a, b]) {
      await File(
        '${device.folder.path}/notes/${device.id}.typ',
      ).writeAsString('changed');
      expect(await device.waiting(), {'notes/${device.id}.typ'});
    }
  });

  test('a change made during the run waits on both sides', () async {
    await a.vault.saveNote('notes/a.typ', 'from a');
    await b.vault.saveNote('notes/b.typ', 'from b');
    a.engine = (config) async {
      await NextcloudSync(config).sync(a.vault);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await File('${a.folder.path}/notes/a.typ').writeAsString('later a');
      await File('${b.folder.path}/notes/b.typ').writeAsString('later b');
      return true;
    };
    await a.service.syncWith('b');
    expect(await a.waiting(), {'notes/a.typ'});
    expect(await b.waiting(), {'notes/b.typ'});
  });

  test('a conflict is left on both sides until it is settled', () async {
    await a.vault.saveNote('notes/x.typ', 'one');
    await a.service.syncWith('b');
    await a.vault.saveNote('notes/x.typ', 'mine');
    await b.vault.saveNote('notes/x.typ', 'theirs');
    final synced = a.other.confirmedAt;
    await a.service.syncWith('b');
    expect((a.other.left, b.other.left), (1, 1));
    expect(a.other.confirmedAt, synced);
    expect(a.line, '1 change waiting');
    // Still open in the next run.
    await a.service.syncWith('b');
    expect((a.other.left, b.other.left), (1, 1));
  });

  test('a long run ends well although another pass came meanwhile', () async {
    a.engine = (config) async {
      a.engine = (_) async => false;
      await a.service.syncAll();
      return true;
    };
    await a.service.syncWith('b');
    expect(a.line, 'Synced just now');
  });

  test('a page deleted where nobody leads waits until the run ends', () async {
    await b.vault.saveNote('notes/b.typ', 'from b');
    await a.service.syncWith('b');
    expect(await b.waiting(), isEmpty);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) => unawaited(a.service.davServer!.handle(r)));
    b.node.port = server.port;
    a.engine = (_) async => false;
    await b.vault.deleteNote('notes/b.typ');
    await b.service.syncAll();
    expect(await b.waiting(), {'notes/b.typ'}, reason: 'asked is not taken');
    await b.service.stop();
    b.restart();
    b.node.port = server.port;
    await b.service.start();
    expect(await b.waiting(), {'notes/b.typ'}, reason: 'after a restart');
    a.engine = null;
    await a.service.syncWith('b');
    expect(await b.waiting(), isEmpty);
    expect(await a.vault.storage.exists('notes/b.typ'), isFalse);
  });

  test('a damaged id is made again', () async {
    await a.vault.storage.writeText(vaultIdPath, '{');
    await ensureVaultId(a.vault.storage);
    expect(await readVaultId(a.vault.storage), hasLength(32));
  });

  test('a big sync that waits for a yes is told, and is not Synced', () async {
    Future<void> told(int count) async {
      for (
        var i = 0;
        i < 100 && (b.service.peerReviews['a'] ?? 0) != count;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(b.service.peerReviews['a'] ?? 0, count);
    }

    a.engine = (_) async => false;
    a.reviews = 1;
    expect(await a.service.syncWith('b'), isFalse);
    await told(1);
    expect(b.other.confirmedAt, isNull);
    a.engine = null;
    a.reviews = 0;
    await a.service.syncWith('b');
    await told(0);
    expect(b.other.confirmedAt, isNotNull);
  });

  test('another vault in its place is not confirmed', () async {
    await a.service.syncWith('b');
    final before = b.other.confirmedAt;
    a.engine = (_) async {
      await b.vault.storage.writeText(vaultIdPath, '{"id": "another"}');
      return true;
    };
    await a.service.syncWith('b');
    expect(b.other.confirmedAt, before);
  });

  test('a poke from the device this one leads is no sync', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) => unawaited(a.service.davServer!.handle(r)));
    a.engine = (_) async => false;
    b.node.port = server.port;
    await b.vault.saveNote('notes/b.typ', 'from b');
    await b.service.syncAll();
    await Future<void>.delayed(const Duration(milliseconds: 3300));
    expect(a.other.lastSyncAt, isNull);
  });

  // SEED=<n> tries another order.
  test('random edits: Synced with nothing waiting is always true', () async {
    final seed = int.parse(Platform.environment['SEED'] ?? '7');
    final random = Random(seed);
    final names = [for (var i = 0; i < 6; i++) 'notes/n$i.typ'];

    Future<Map<String, String>> notes(_Device device) async => {
      for (final file in (await listSyncFiles(device.vault.storage))!)
        if (file.path.startsWith('notes/'))
          file.path: await device.vault.storage.readText(file.path),
    };

    Future<void> edit(_Device device, int step) async {
      // Rarely the other one's page, or open conflicts would end the test.
      final own = device == a ? 0 : 3;
      final name =
          names[random.nextInt(60) == 0
              ? random.nextInt(names.length)
              : own + random.nextInt(3)];
      final file = File('${device.folder.path}/$name');
      switch (random.nextInt(4)) {
        case 0:
          await device.vault.saveNote(name, 'app $step ${device.id}');
        case 1:
          await file.parent.create(recursive: true);
          await file.writeAsString('disk $step ${device.id}');
        case 2 when await file.exists():
          await device.vault.deleteNote(name);
        case _:
      }
    }

    var proven = 0;
    for (var step = 0; step < 25; step++) {
      await edit(a, step);
      await edit(b, step);
      a.engine = (config) async {
        await NextcloudSync(config).sync(a.vault, trigger: 'peer');
        if (random.nextInt(3) == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
          await edit(random.nextBool() ? a : b, step + 1000);
        }
        return random.nextInt(4) > 0;
      };
      final ok = await a.service.syncWith('b');
      if (random.nextInt(6) == 0) {
        await Future.wait([a.service.stop(), b.service.stop()]);
        a.restart();
        b.restart();
        await connect();
      }
      if (!ok || a.other.left > 0 || b.other.left > 0) continue;
      if ((await a.waiting()).isNotEmpty) continue;
      if ((await b.waiting()).isNotEmpty) continue;
      proven++;
      expect(await notes(a), await notes(b), reason: 'seed $seed, $step');
    }
    if (a.other.left == 0) {
      expect(proven, greaterThan(0), reason: 'seed $seed');
    }
    // And once it is quiet nothing goes on waiting, but for a question.
    a.engine = null;
    for (var i = 0; i < 3; i++) {
      await a.service.syncWith('b');
    }
    final open = {for (final c in await loadSyncConflicts(a.vault)) c.path};
    expect(await a.waiting(), everyElement(isIn(open)), reason: 'seed $seed');
    expect(await b.waiting(), everyElement(isIn(open)), reason: 'seed $seed');
    expect((a.other.left, b.other.left), (open.length, open.length));
  });
}
