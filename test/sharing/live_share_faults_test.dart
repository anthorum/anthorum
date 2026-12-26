import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/index_views.dart';
import 'package:anthorum/p2p/live_share.dart';
import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/share_spaces.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

/// Counts what is read, to see whether a package was built again.
class _Counting extends LocalVaultStorage {
  _Counting(super.root);
  var notesRead = 0;

  @override
  Future<String> readText(String path) {
    if (path.startsWith('notes/')) notesRead++;
    return super.readText(path);
  }
}

void main() {
  Future<Directory> temp(String name) async {
    final dir = await Directory.systemTemp.createTemp(name);
    addTearDown(() => deleteTempDir(dir));
    return dir;
  }

  Future<LocalVaultStorage> space() async {
    final storage = LocalVaultStorage(await temp('live-space-'));
    await storage.writeText(
      '_system/share.json',
      jsonEncode(
        const ShareSpaceRecord(
          id: 'class',
          name: 'Class',
          owner: 'Ana',
          ownerId: '0123456789abcdef0123456789abcdef',
          version: 1,
          builtAt: '2026-12-15T00:00:00.000Z',
          files: {},
        ).toJson(),
      ),
    );
    return storage;
  }

  Future<String> serve(void Function(HttpRequest request) answer) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      await request.drain<void>();
      answer(request);
      await request.response.close();
    });
    return 'http://127.0.0.1:${server.port}';
  }

  test('a damaged package is told, not thrown', () async {
    final base = await serve((request) {
      request.response.headers.set(VaultDavServer.shareVersionHeader, '2');
      if (request.method == 'GET') request.response.write('<html>');
    });
    final fetched = await fetchLiveShare(
      space: await space(),
      baseUrl: base,
      user: 'u',
      password: 'p',
    );
    expect(fetched.status, LiveShareStatus.unavailable);
    expect(fetched.error, contains('damaged'));
  });

  test(
    'screenshots: what is never taken is left out, a fault is thrown',
    () async {
      var status = HttpStatus.created;
      final base = await serve(
        (request) =>
            request.response.statusCode = request.uri.path.contains('/big-')
            ? HttpStatus.requestEntityTooLarge
            : status,
      );
      final storage = await space();
      Future<int> send() => sendLiveShareDrops(
        space: storage,
        baseUrl: base,
        user: 'u',
        password: 'p',
        files: [('big.png', Uint8List(1)), ('a.png', Uint8List(1))],
      );
      expect(await send(), 1);
      status = HttpStatus.internalServerError;
      await expectLater(send(), throwsA(isA<HttpException>()));
    },
  );

  test('a big file gets the time it needs on a slow line', () async {
    final storage = await space();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      await request.drain<void>();
      await Future<void>.delayed(const Duration(milliseconds: 400));
      request.response.statusCode = HttpStatus.created;
      await request.response.close();
    });
    final base = 'http://127.0.0.1:${server.port}';
    Future<int> send(int size) => sendLiveShareDrops(
      space: storage,
      baseUrl: base,
      user: 'u',
      password: 'p',
      files: [('a.wav', Uint8List(size))],
      timeout: const Duration(milliseconds: 100),
    );
    await expectLater(send(1), throwsA(isA<TimeoutException>()));
    // One more second for each 30 KB.
    expect(await send(60 * 1024), 1);
    expect(notSentText(TimeoutException(null), 1, 'Ana'), contains('too slow'));
  });

  test(
    'a check waits for the owner to save a device that just joined',
    () async {
      var asked = 0;
      final base = await serve((request) {
        if (++asked < 3) {
          request.response.statusCode = HttpStatus.unauthorized;
        } else {
          request.response.headers.set(VaultDavServer.shareVersionHeader, '1');
        }
      });
      final fetched = await fetchLiveShare(
        space: await space(),
        baseUrl: base,
        user: 'u',
        password: 'p',
        knock: Duration.zero,
      );
      expect(fetched.status, LiveShareStatus.upToDate);
    },
  );

  test('a closed link says that the owner may not share any more', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((socket) => socket.destroy());
    final fetched = await fetchLiveShare(
      space: await space(),
      baseUrl: 'http://127.0.0.1:${server.port}',
      user: 'u',
      password: 'p',
    );
    expect(fetched.error, contains('no longer shares with this device'));
  });

  test('messages name the person, not their computer', () async {
    final source = PeerEntry(
      nodeId: 'n',
      name: 'Desk.local',
      pairedAt: DateTime.utc(2026),
    );
    expect(ownerName(await readShareSpace(await space()), source), 'Ana');
    expect(ownerName(null, source), 'Desk.local');
  });

  test('says how many files arrived before the sending stopped', () async {
    var asked = 0;
    final base = await serve((request) {
      request.response.statusCode = ++asked == 1
          ? HttpStatus.created
          : HttpStatus.internalServerError;
    });
    final one = Uint8List.fromList([1]);
    final Exception error;
    try {
      await sendLiveShareDrops(
        space: await space(),
        baseUrl: base,
        user: 'u',
        password: 'p',
        files: [('a.png', one), ('b.png', one), ('c.png', one)],
      );
      fail('nothing thrown');
    } on DropsCut catch (cut) {
      error = cut;
    }
    expect(notSentText(error, 3, 'Desk'), startsWith('Sent 1 of 3, then Desk'));
    expect(
      notSentText(const DropsCut(1, DropRefused('Full')), 3, 'Desk'),
      'Sent 1 of 3: Full',
    );
  });

  test('a check never cuts a sending that still runs', () async {
    final turns = LiveShareTurns();
    final sending = Completer<void>();
    var stopped = 0;
    Future<void> idle() async => stopped++;
    final sent = turns.run(() => sending.future, idle: idle);
    await turns.run(() async {}, idle: idle);
    expect(stopped, 0);
    sending.complete();
    await sent;
    expect(stopped, 1);
  });

  test('a check says when the notes could not be fetched', () {
    const same = LiveShareFetch(LiveShareStatus.upToDate, version: 2);
    expect(
      liveShareNews('Desk', same, null, quiet: false),
      startsWith('Could not get the pages from Desk'),
    );
    expect(
      liveShareNews('Desk', same, ['a'], quiet: true),
      '1 page back from Desk, in Library',
    );
    expect(liveShareNews('Desk', same, const [], quiet: true), isNull);
  });

  test('a check and the download after it build the package once', () async {
    final storage = _Counting(await temp('live-owner-'));
    await storage.writeText(
      'notes/a.typ',
      '''#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "a",
  title: "A",
  kind: "note",
  date: none,
  tags: ("class", ),
  aliases: (),
  project: none,
  properties: (:),
)
Text
''',
    );
    await storage.writeText(
      'boards/plan.board.json',
      '{"schema": 2, "cards": []}',
    );
    final index = await scanVaultStorage(storage);
    const record = ShareRecord(
      id: 'class',
      name: 'Class',
      select: ShareSelect(tags: ['class']),
      boards: ['plan'],
    );
    await writeShareRecord(storage, record);
    final at = DateTime.utc(2026, 12, 15);
    Future<int?> version(DateTime now) async =>
        (await currentLivePackage(storage, index, 'class', now: now))?.version;

    final first = await version(at);
    final reads = storage.notesRead;
    expect(await version(at.add(const Duration(seconds: 5))), first);
    expect(storage.notesRead, reads);

    // A board is not in the index: a change of it still counts at once.
    await storage.writeText(
      'boards/plan.board.json',
      '{"schema": 2, "cards": [{"id": "c", "type": "text", "text": "x"}]}',
    );
    expect(await version(at.add(const Duration(seconds: 9))), first! + 1);
    // Checks in the next minutes cost nothing either.
    var before = storage.notesRead;
    await version(at.add(const Duration(minutes: 5)));
    expect(storage.notesRead, before);
    // A changed index counts at once, and later it is looked at anew.
    index.viewsChanged();
    await version(at.add(const Duration(minutes: 6)));
    expect(storage.notesRead, greaterThan(before));
    before = storage.notesRead;
    await version(at.add(const Duration(minutes: 20)));
    expect(storage.notesRead, greaterThan(before));
  });
}
