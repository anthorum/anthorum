import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/http_limits.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

/// Sync with a paired device over a line as slow as Bluetooth.
void main() {
  const peerId = 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6';
  late Vault here;
  late Vault there;
  late NextcloudConfig fast;
  late NextcloudConfig slow;

  setUp(() async {
    final root = await Directory.systemTemp.createTemp('slow-line-');
    addTearDown(() => deleteTempDir(root));
    here = Vault(await Directory('${root.path}/here').create());
    there = Vault(await Directory('${root.path}/there').create());
    await here.ensureCreated();
    await there.ensureCreated();
    final server = VaultDavServer(
      storage: there.storage,
      password: 'secret',
      generation: there.writeGeneration,
    );
    final port = await server.start();
    addTearDown(server.close);
    fast = NextcloudConfig(
      serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
      username: 'peer',
      password: 'secret',
      kind: 'peer',
      peerId: peerId,
    );
    slow = fast.overSlowLine(100 * 1024);
  });

  Uint8List picture(int seed, [int size = 200 * 1024]) =>
      Uint8List(size)..fillRange(0, size, seed);

  test('text goes over, large files wait on both sides', () async {
    await there.saveNote('notes/there.typ', 'Written there');
    await there.storage.writeBytes('assets/there.bin', picture(1));
    await here.saveNote('notes/here.typ', 'Written here');
    await here.storage.writeBytes('assets/here.bin', picture(2));
    here.restoreWriteMarkers('assets/here.bin', stale: true, pendingSync: true);

    await NextcloudSync(slow).sync(here);
    expect(await here.storage.readText('notes/there.typ'), 'Written there');
    expect(await there.storage.readText('notes/here.typ'), 'Written here');
    expect(await here.storage.exists('assets/there.bin'), isFalse);
    expect(await there.storage.exists('assets/here.bin'), isFalse);
    // It still counts as not sent.
    expect(here.pendingSyncWritesFor(peerId), contains('assets/here.bin'));

    // A second pass over the slow line sends only text either.
    await here.saveNote('notes/here.typ', 'Written here twice');
    await NextcloudSync(slow).sync(here);
    expect(
      await there.storage.readText('notes/here.typ'),
      'Written here twice',
    );
    expect(await there.storage.exists('assets/here.bin'), isFalse);
    expect(here.pendingSyncWritesFor(peerId), contains('assets/here.bin'));

    await NextcloudSync(fast).sync(here);
    expect(await here.storage.readBytes('assets/there.bin'), picture(1));
    expect(await there.storage.readBytes('assets/here.bin'), picture(2));
    expect(here.pendingSyncWritesFor(peerId), isEmpty);
  });

  test(
    'a large file changed, removed or renamed meanwhile is not lost',
    () async {
      for (final name in ['changed', 'removed', 'renamed']) {
        await there.storage.writeBytes(
          'assets/$name.bin',
          picture(name.length + name.codeUnitAt(2)),
        );
      }
      await NextcloudSync(fast).sync(here);
      final renamed = await there.storage.readBytes('assets/renamed.bin');
      await there.storage.writeBytes(
        'assets/changed.bin',
        picture(9, 210 * 1024),
      );
      await there.storage.delete('assets/removed.bin');
      await there.storage.delete('assets/renamed.bin');
      await there.storage.writeBytes('assets/new name.bin', renamed);

      await NextcloudSync(slow).sync(here);
      for (final name in ['changed', 'removed', 'renamed']) {
        expect(await here.storage.exists('assets/$name.bin'), isTrue);
      }
      expect(await here.storage.exists('assets/new name.bin'), isFalse);

      await NextcloudSync(fast).sync(here);
      expect(
        await here.storage.readBytes('assets/changed.bin'),
        picture(9, 210 * 1024),
      );
      expect(await here.storage.exists('assets/removed.bin'), isFalse);
      expect(await here.storage.exists('assets/renamed.bin'), isFalse);
      expect(await here.storage.readBytes('assets/new name.bin'), renamed);
    },
  );

  test('an edit on both sides asks as on any line', () async {
    await there.saveNote('notes/both.typ', 'First');
    await NextcloudSync(slow).sync(here);
    await there.saveNote('notes/both.typ', 'Theirs');
    await here.saveNote('notes/both.typ', 'Mine');
    await NextcloudSync(slow).sync(here);
    expect(
      (await loadSyncConflicts(here)).map((c) => c.path),
      contains('notes/both.typ'),
    );
    expect(await there.storage.readText('notes/both.typ'), 'Theirs');
  });

  group('the listing', () {
    Future<HttpClientResponse> list(String? known) async {
      final client = HttpClient()..autoUncompress = false;
      addTearDown(() => client.close(force: true));
      final request = await client.openUrl(
        'PROPFIND',
        Uri.parse(fast.serverUrl),
      );
      request.headers
        ..set(HttpHeaders.authorizationHeader, basicAuth('peer', 'secret'))
        ..set('Depth', 'infinity');
      if (known != null) {
        request.headers.set(VaultDavServer.listingHeader, known);
      }
      return request.close();
    }

    Future<int> length(HttpClientResponse response) =>
        response.fold(0, (sum, part) => sum + part.length);

    test('is packed, and not sent again unchanged', () async {
      for (var i = 0; i < 200; i++) {
        await there.saveNote('notes/n$i.typ', 'Note $i');
      }
      final plain = await list(null);
      expect(plain.statusCode, 207);
      expect(plain.headers.value(VaultDavServer.listingHeader), isNull);
      final plainBytes = await length(plain);

      final packed = await list('');
      expect(packed.statusCode, 207);
      final version = packed.headers.value(VaultDavServer.listingHeader)!;
      expect(await length(packed), lessThan(plainBytes ~/ 5));

      final again = await list(version);
      expect(again.statusCode, HttpStatus.notModified);
      expect(await length(again), 0);

      await there.saveNote('notes/n1.typ', 'Changed');
      final changed = await list(version);
      expect(changed.statusCode, 207);
      await changed.drain<void>();
    });

    test('kept from before still finds a change made here', () async {
      await there.saveNote('notes/a.typ', 'One');
      await NextcloudSync(slow).sync(here);
      await NextcloudSync(slow).sync(here);
      await here.saveNote('notes/a.typ', 'Two');
      await NextcloudSync(slow).sync(here);
      expect(await there.storage.readText('notes/a.typ'), 'Two');
      await there.saveNote('notes/a.typ', 'Three');
      await NextcloudSync(slow).sync(here);
      expect(await here.storage.readText('notes/a.typ'), 'Three');
      expect(await loadSyncConflicts(here), isEmpty);
    });
  });
}
