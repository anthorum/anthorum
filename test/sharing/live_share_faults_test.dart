import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/p2p/live_share.dart';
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
            request.response.statusCode = request.uri.path.endsWith('big.png')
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
    // Later it is looked at anew.
    final before = storage.notesRead;
    await version(at.add(const Duration(minutes: 5)));
    expect(storage.notesRead, greaterThan(before));
  });
}
