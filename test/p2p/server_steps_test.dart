import 'dart:convert';
import 'dart:io';

import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/server_steps.dart';
import 'package:anthorum/sync_review.dart';
import 'package:anthorum/sync_versions.dart';
import 'package:anthorum/vault.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';
import '../sync/support/webdav_server.dart';

const _page = 'notes/page.typ';

/// Two paired devices that also both sync with one server.
class _World {
  final files = <String, RemoteFile>{};
  late final Directory root;
  late final HttpServer server;
  late final Vault a, b;
  late final NextcloudConfig _pair;
  late final Vault _asks;

  /// [asks] is the device that runs the pass between the two. With
  /// [olderApp] the other one is an app that knows no server steps.
  static Future<_World> open({String asks = 'a', bool olderApp = false}) async {
    final world = _World();
    world.root = await Directory.systemTemp.createTemp('server-steps-');
    addTearDown(() => deleteTempDir(world.root));
    world.server = await webDavServer(world.files);
    addTearDown(() => world.server.close(force: true));
    world.a = Vault(await Directory('${world.root.path}/a').create());
    world.b = Vault(await Directory('${world.root.path}/b').create());
    await world.a.ensureCreated();
    await world.b.ensureCreated();
    world._asks = asks == 'a' ? world.a : world.b;
    final other = asks == 'a' ? world.b : world.a;
    final served = VaultDavServer(storage: other.storage, password: 'secret');
    var port = await served.start();
    addTearDown(served.close);
    if (olderApp) port = await _withoutServerSteps(port);
    world._pair = NextcloudConfig(
      serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
      username: 'peer',
      password: 'secret',
      kind: 'peer',
      peerId: 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6',
    );
    return world;
  }

  Future<void> write(Vault vault, String text, [String path = _page]) async {
    await vault.storage.writeText(path, text);
    vault.restoreWriteMarkers(path, stale: true, pendingSync: true);
  }

  Future<String?> read(Vault vault, [String path = _page]) async =>
      await vault.storage.exists(path)
      ? await vault.storage.readText(path)
      : null;

  String? onServer([String path = _page]) =>
      files[path] == null ? null : utf8.decode(files[path]!.bytes);

  Future<SyncResult> aServer() =>
      NextcloudSync(nextcloudConfig(server)).sync(a);
  Future<SyncResult> bServer() =>
      NextcloudSync(nextcloudConfig(server)).sync(b);
  Future<SyncResult> pair() => NextcloudSync(_pair).sync(_asks);
  Future<SyncResult> pairOverSlowLine() =>
      NextcloudSync(_pair.overSlowLine(512 * 1024)).sync(_asks);

  Future<SyncResult> Function() step(String name) => switch (name) {
    'A-S' => aServer,
    'B-S' => bServer,
    _ => pair,
  };

  /// Three rounds, after which a fourth moves nothing and asks nothing.
  Future<void> settle(List<String> order) async {
    for (var round = 0; round < 3; round++) {
      for (final name in order) {
        await step(name)();
      }
    }
    for (final name in order) {
      final result = await step(name)();
      expect(
        result.uploadedContent +
            result.downloadedContent +
            result.deletedLocal +
            result.deletedRemote,
        0,
        reason: '$name still moves files',
      );
    }
    expect(await loadSyncConflicts(a), isEmpty);
    expect(await loadSyncConflicts(b), isEmpty);
  }

  /// The page is the same and agreed on everywhere.
  Future<void> agree(String text) async {
    await write(a, text);
    await aServer();
    await bServer();
    await pair();
  }

  Future<List<String>> olderVersions() async => [
    for (final vault in [a, b])
      for (final version in await listSyncVersions(vault.storage))
        await vault.storage.readText(version.copyPath),
  ];
}

/// A way to the server on [port] that loses the header an older app does not
/// send.
Future<int> _withoutServerSteps(int port) async {
  final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final client = HttpClient()..autoUncompress = false;
  addTearDown(() async {
    client.close(force: true);
    await proxy.close(force: true);
  });
  proxy.listen((request) async {
    final onward = await client.openUrl(
      request.method,
      request.uri.replace(scheme: 'http', host: '127.0.0.1', port: port),
    );
    onward.followRedirects = false;
    request.headers.forEach((name, values) {
      if (name == 'host' || name == VaultDavServer.serverStepHeader) return;
      for (final value in values) {
        onward.headers.add(name, value);
      }
    });
    await onward.addStream(request);
    final answer = await onward.close();
    request.response.statusCode = answer.statusCode;
    answer.headers.forEach((name, values) {
      if (name == VaultDavServer.serverStepHeader ||
          name == HttpHeaders.transferEncodingHeader) {
        return;
      }
      for (final value in values) {
        request.response.headers.add(name, value);
      }
    });
    if (request.method == 'HEAD') {
      request.response.contentLength = answer.contentLength;
    }
    await request.response.addStream(answer);
    await request.response.close();
  });
  return proxy.port;
}

void main() {
  test('the last step of a path is where the device stands', () {
    const steps = <ServerStep>[
      (path: 'x', from: [], to: 'e1', hash: 'h1'),
      (path: 'y', from: [], to: 'f1', hash: 'h9'),
      (path: 'x', from: ['e1'], to: 'e2', hash: 'h2'),
    ];
    expect(standing(steps, 'x')?.to, 'e2');
    expect(standing(steps, 'z'), isNull);
  });

  test('a version that was replaced and not taken back', () {
    const steps = <ServerStep>[
      (path: 'x', from: [], to: 'e1', hash: 'h1'),
      (path: 'x', from: ['e1'], to: 'e2', hash: 'h2'),
      (path: 'y', from: ['e2'], to: null, hash: null),
    ];
    expect(replaced(steps, 'x', 'e1'), isTrue);
    expect(replaced(steps, 'x', 'e2'), isFalse);
    expect(replaced(steps, 'x', 'e0'), isFalse);
    expect(
      replaced(
        [
          ...steps,
          (path: 'x', from: ['e2'], to: 'e1', hash: 'h1'),
        ],
        'x',
        'e1',
      ),
      isFalse,
    );
  });

  test('a damaged file is no steps and the newest 500 rows stay', () async {
    final root = await Directory.systemTemp.createTemp('server-steps-');
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    await vault.ensureCreated();
    await vault.storage.writeText(serverStepsPath, '[{"path":');
    expect(await loadServerSteps(vault.storage), isEmpty);
    await addServerSteps(vault.storage, [
      for (var i = 0; i < 501; i++)
        (path: 'p$i', from: const <String>[], to: 'e$i', hash: 'h'),
    ]);
    final kept = await loadServerSteps(vault.storage);
    expect(kept, hasLength(500));
    expect(kept.first.path, 'p1');
  });

  for (final asks in ['a', 'b']) {
    // One device holds the older text Q exactly as it took it from the server;
    // the other has since put P back there.
    for (final (order, holder) in [
      (['A-S', 'B-S', 'A-B'], 'a'),
      (['B-S', 'A-S', 'A-B'], 'b'),
    ]) {
      test('an older server version never wins: ${order.join(', ')}, '
          '$asks asks', () async {
        final world = await _World.open(asks: asks);
        final (holds, replaces) = holder == 'a'
            ? (world.a, world.b)
            : (world.b, world.a);
        Future<void> sync(Vault vault) =>
            vault == world.a ? world.aServer() : world.bServer();
        await world.agree('text P\n');
        await world.write(replaces, 'text Q\n');
        await sync(replaces);
        await sync(holds);
        await world.write(replaces, 'text P\n');

        await world.settle(order);

        expect(await world.read(world.a), 'text P\n');
        expect(await world.read(world.b), 'text P\n');
        expect(world.onServer(), 'text P\n');
      });
    }

    test('the replaced text stays in Older versions, $asks asks', () async {
      final world = await _World.open(asks: asks);
      await world.agree('text P\n');
      await world.write(world.b, 'text Q\n');
      await world.bServer();
      await world.aServer();
      await world.write(world.b, 'text R\n');
      await world.bServer();

      await world.settle(['A-B', 'A-S', 'B-S']);

      expect(await world.read(world.a), 'text R\n');
      expect(world.onServer(), 'text R\n');
      expect(await world.olderVersions(), contains('text Q\n'));
    });

    test('a page deleted on one device stays deleted, $asks asks', () async {
      final world = await _World.open(asks: asks);
      await world.agree('text P\n');
      await world.write(world.b, 'text Q\n');
      await world.bServer();
      await world.aServer();
      await world.b.storage.delete(_page);

      await world.settle(['A-S', 'B-S', 'A-B']);

      expect(await world.read(world.a), isNull);
      expect(await world.read(world.b), isNull);
      expect(world.onServer(), isNull);
    });

    test(
      'a new page deleted right after it came stays deleted, $asks asks',
      () async {
        final world = await _World.open(asks: asks);
        await world.write(world.b, 'text P\n');
        await world.bServer();
        await world.aServer();
        await world.b.storage.delete(_page);

        await world.settle(['B-S', 'A-B', 'A-S']);

        expect(await world.read(world.a), isNull);
        expect(await world.read(world.b), isNull);
        expect(world.onServer(), isNull);
      },
    );

    for (final deletes in ['a', 'b']) {
      test('a new page deleted on $deletes before the server and the other '
          'device know of it stays deleted, $asks asks', () async {
        // 2026-12-30: the other device had the page from the server only, and
        // sent it back seconds before the deletion reached the server.
        final world = await _World.open(asks: asks);
        await world.agree('text P\n');
        const fresh = 'notes/fresh.typ';
        await world.write(world.a, 'text Q\n', fresh);
        await world.aServer();
        await world.bServer();
        final here = deletes == 'a' ? world.a : world.b;
        await here.storage.delete(fresh);
        await world.pair();
        expect(await world.read(here, fresh), isNull);

        await world.settle(['A-S', 'B-S', 'A-B']);
        for (final vault in [world.a, world.b]) {
          expect(await world.read(vault, fresh), isNull);
        }
        expect(world.onServer(fresh), isNull);
      });

      test('a new page changed on one device while $deletes deletes it is not '
          'lost, $asks asks', () async {
        final world = await _World.open(asks: asks);
        await world.agree('text P\n');
        const fresh = 'notes/fresh.typ';
        await world.write(world.a, 'text Q\n', fresh);
        await world.aServer();
        await world.bServer();
        final here = deletes == 'a' ? world.a : world.b;
        final other = deletes == 'a' ? world.b : world.a;
        await here.storage.delete(fresh);
        await world.write(other, 'text Q\nand more\n', fresh);
        await world.pair();
        expect(await world.read(other, fresh), 'text Q\nand more\n');
        expect(await world.read(here, fresh), 'text Q\nand more\n');
      });
    }

    test('a page both devices agreed on is deleted between them without the '
        'server, $asks asks', () async {
      final world = await _World.open(asks: asks);
      await world.agree('text P\n');
      await world.pair();
      await world.a.storage.delete(_page);
      await world.pair();
      expect(await world.read(world.b), isNull);
    });

    test('the server text put back after the paired device changed it travels, '
        '$asks asks', () async {
      final world = await _World.open(asks: asks);
      await world.agree('text Q\n');
      await world.write(world.b, 'text P\n');
      await world.bServer();
      await world.pair();
      expect(await world.read(world.a), 'text P\n');
      await world.write(world.a, 'text Q\n');

      await world.pair();

      expect(await world.read(world.a), 'text Q\n');
      expect(await world.read(world.b), 'text Q\n');
      await world.settle(['A-S', 'B-S', 'A-B']);
      expect(world.onServer(), 'text Q\n');
    });

    // Found by reading before 0.54.0: the undo was overwritten, because the
    // device that typed still said that it stood at the server's version.
    for (final (undoes, uploads) in [('b', 'a'), ('a', 'b')]) {
      test('typed on $undoes, sent to the server by $uploads, then undone on '
          '$undoes: the undo travels, $asks asks', () async {
        final world = await _World.open(asks: asks);
        final typist = undoes == 'a' ? world.a : world.b;
        await world.agree('text V\n');
        await world.write(typist, 'text T\n');
        await world.pair();
        await (uploads == 'a' ? world.aServer() : world.bServer());
        await world.write(typist, 'text V\n');

        await world.pair();

        expect(await world.read(world.a), 'text V\n');
        expect(await world.read(world.b), 'text V\n');
        await world.settle(['A-S', 'B-S', 'A-B']);
        expect(world.onServer(), 'text V\n');
      });
    }

    test('an older text that a person puts back travels, $asks asks', () async {
      final world = await _World.open(asks: asks);
      await world.agree('text P\n');
      await world.write(world.a, 'text Q\n');
      await world.settle(['A-S', 'B-S', 'A-B']);
      await world.write(world.a, 'text P\n');
      await world.settle(['A-S', 'B-S', 'A-B']);
      await world.write(world.a, 'text Q\n');

      await world.pair();
      expect(await world.read(world.b), 'text Q\n');
      await world.settle(['A-S', 'B-S', 'A-B']);
      expect(await world.read(world.a), 'text Q\n');
      expect(world.onServer(), 'text Q\n');
    });
  }

  for (final deletes in ['a', 'b']) {
    test('12 pages gone on $deletes come back when the person keeps them, also '
        'with a server between the devices', () async {
      final world = await _World.open();
      final all = [for (var i = 0; i < 30; i++) 'notes/kept$i.typ'];
      final paths = all.take(12);
      for (final path in all) {
        await world.write(world.a, 'text of $path\n', path);
      }
      await world.settle(['A-S', 'B-S', 'A-B']);
      final here = deletes == 'a' ? world.a : world.b;
      for (final path in paths) {
        await here.storage.delete(path);
      }
      await expectLater(world.pair(), throwsA(isA<SyncNeedsReview>()));
      final list = (await waitingSyncReviews(world.a.storage)).single;
      expect(list.count(SyncReviewAction.delete), 12);
      await answerSyncReview(
        world.a.storage,
        list,
        SyncReviewAnswer.keepDeleted,
      );

      await world.pair();
      for (final path in paths) {
        expect(await world.read(here, path), 'text of $path\n');
      }
      await world.settle(['A-S', 'B-S', 'A-B']);
      for (final path in paths) {
        expect(await world.read(world.a, path), 'text of $path\n');
        expect(await world.read(world.b, path), 'text of $path\n');
        expect(world.onServer(path), 'text of $path\n');
      }
    });
  }

  for (final deletes in ['a', 'b']) {
    /// 60 pages everywhere, of which [deletes] lost the first 12, and the
    /// person keeps them. The first is too large for a slow line.
    Future<(_World, Vault, Map<String, String>)> kept() async {
      final world = await _World.open();
      final all = {
        for (var i = 0; i < 60; i++)
          'notes/kept$i.typ': 'text $i\n${i == 0 ? 'word ' * 120000 : ''}',
      };
      for (final MapEntry(key: path, value: text) in all.entries) {
        await world.write(world.a, text, path);
      }
      await world.settle(['A-S', 'B-S', 'A-B']);
      final here = deletes == 'a' ? world.a : world.b;
      for (final path in all.keys.take(12)) {
        await here.storage.delete(path);
      }
      await expectLater(world.pair(), throwsA(isA<SyncNeedsReview>()));
      await answerSyncReview(
        world.a.storage,
        (await waitingSyncReviews(world.a.storage)).single,
        SyncReviewAnswer.keepDeleted,
      );
      return (world, here, all);
    }

    Future<void> allThere(_World world, Map<String, String> all) async {
      for (final MapEntry(key: path, value: text) in all.entries) {
        expect(await world.read(world.a, path) == text, isTrue, reason: path);
        expect(await world.read(world.b, path) == text, isTrue, reason: path);
        expect(world.onServer(path) == text, isTrue, reason: path);
      }
    }

    test('a kept page that waits for a faster line comes back to $deletes '
        'over it', () async {
      final (world, here, all) = await kept();
      final peer = world._pair.peerId;

      await world.pairOverSlowLine();
      expect(await world.read(here, 'notes/kept0.typ'), isNull);
      expect(await world.read(here, 'notes/kept1.typ'), isNotNull);
      expect(await readPutBack(world.a.storage, peer), {'notes/kept0.typ'});

      await world.pair();
      expect(await readPutBack(world.a.storage, peer), isEmpty);
      await world.settle(['A-S', 'B-S', 'A-B']);
      await allThere(world, all);
    });

    test('kept pages come back to $deletes also when another big list came '
        'between', () async {
      final (world, here, all) = await kept();
      for (final path in all.keys.skip(12).take(11)) {
        await here.storage.delete(path);
      }
      await expectLater(world.pair(), throwsA(isA<SyncNeedsReview>()));
      final list = (await waitingSyncReviews(world.a.storage)).single;
      expect(list.count(SyncReviewAction.delete), 11);
      await answerSyncReview(
        world.a.storage,
        list,
        SyncReviewAnswer.keepDeleted,
      );

      await world.pair();
      expect(await readPutBack(world.a.storage, world._pair.peerId), isEmpty);
      await world.settle(['A-S', 'B-S', 'A-B']);
      await allThere(world, all);
    });
  }

  test("an agent's record left to the server counts as different", () async {
    const record = 'notes/records/news/item-1.typ';
    String text(String version) =>
        '#tylog.record(("title": "$version", "owner": "desk"))\n';
    final world = await _World.open();
    await world.write(world.a, text('one'), record);
    await world.settle(['A-S', 'B-S', 'A-B']);
    expect(world.a.leftBySync[world._pair.peerId], isEmpty);
    await world.write(world.a, text('two'), record);
    await world.write(world.b, text('three'), record);

    await world.pair();

    expect(await world.read(world.a, record), text('two'));
    expect(await world.read(world.b, record), text('three'));
    expect(world.a.leftBySync[world._pair.peerId], {record});
  });

  test('an older app on the other side is synced as before', () async {
    final world = await _World.open(olderApp: true);
    await world.agree('text P\n');
    await world.write(world.b, 'text Q\n');
    await world.bServer();
    await world.aServer();
    await world.write(world.b, 'text P\n');
    await world.bServer();

    await world.pair();

    // It cannot say what it replaced, so the changed copy wins, as it did.
    expect(await world.read(world.b), 'text Q\n');
  });
}
