import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/sync_history.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_core/storage.dart';

import '../support/temp_dir.dart';

const _file = '.anthorum/sync_history.jsonl';

SyncChange _change(String path, {int minute = 0}) => SyncChange(
  at: DateTime.utc(2026, 1, 1, 10, minute),
  path: path,
  kind: SyncChangeKind.changed,
  incoming: true,
  remote: 'node-a',
);

class _Unreadable extends LocalVaultStorage {
  _Unreadable(super.root);

  @override
  Future<bool> exists(String path) async => true;

  @override
  Future<Uint8List> readBytes(String path) async =>
      throw FileSystemException('Refused', path);
}

Future<Vault> _open(String name) async {
  final root = await Directory.systemTemp.createTemp('sync-history-$name-');
  addTearDown(() => deleteTempDir(root));
  final vault = Vault(root);
  await vault.ensureCreated();
  return vault;
}

void main() {
  test('a change survives JSON; a damaged one is null', () {
    final back = SyncChange.fromJson(_change('notes/a.typ').toJson())!;
    expect(back.at, DateTime.utc(2026, 1, 1, 10));
    expect(back.path, 'notes/a.typ');
    expect(back.kind, SyncChangeKind.changed);
    expect(back.incoming, isTrue);
    expect(back.remote, 'node-a');
    expect(SyncChange.fromJson(null), isNull);
    expect(SyncChange.fromJson({'path': 'notes/a.typ'}), isNull);
    expect(
      SyncChange.fromJson(_change('a').toJson()..['kind'] = 'eaten'),
      isNull,
    );
  });

  test('newest first, damaged lines and app files left out', () async {
    final vault = await _open('read');
    expect(await readSyncHistory(vault.storage), isEmpty);
    await appendSyncHistory(vault, const []);
    await appendSyncHistory(vault, [
      _change('_index/x.json'),
      _change('_system/index/x.json'),
      _change('_system/revisions/note-x.json'),
      _change('_system/reading/x.json'),
      _change('.anthorum/x.json'),
    ]);
    expect(await vault.storage.exists(_file), isFalse);

    await appendSyncHistory(vault, [_change('notes/new.typ', minute: 5)]);
    await vault.storage.writeText(
      _file,
      '${await vault.storage.readText(_file)}{"at": "cut',
    );
    await appendSyncHistory(vault, [_change('notes/old.typ', minute: 1)]);
    expect((await readSyncHistory(vault.storage)).map((c) => c.path), [
      'notes/new.typ',
      'notes/old.typ',
    ]);
  });

  test('a file that cannot be read is an error, not an empty list', () async {
    final root = await Directory.systemTemp.createTemp('sync-history-unread-');
    addTearDown(() => deleteTempDir(root));
    final storage = _Unreadable(root);
    await expectLater(
      readSyncHistory(storage),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('trims to 5000 lines only above 6000', () async {
    final vault = await _open('trim');
    await appendSyncHistory(vault, [
      for (var i = 0; i < 6000; i++) _change('notes/n$i.typ'),
    ]);
    expect(await readSyncHistory(vault.storage), hasLength(6000));
    await appendSyncHistory(vault, [_change('notes/last.typ')]);
    final kept = await readSyncHistory(vault.storage);
    expect(kept, hasLength(5000));
    expect(kept.first.path, 'notes/last.typ');
    expect(kept.last.path, 'notes/n1001.typ');
  });

  test('two writes at once lose nothing', () async {
    final vault = await _open('race');
    await Future.wait([
      for (var i = 0; i < 10; i++)
        appendSyncHistory(vault, [_change('notes/n$i.typ')]),
    ]);
    expect(await readSyncHistory(vault.storage), hasLength(10));
  });

  test('a sync run records each direction on both sides', () async {
    final a = await _open('a');
    final b = await _open('b');
    final served = <(String, String, SyncChangeKind)>[];
    final server = VaultDavServer(
      storage: a.storage,
      password: 'secret',
      onServed: (user, path, kind) => served.add((user, path, kind)),
    );
    final port = await server.start();
    addTearDown(server.close);
    const peerId = 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6';
    final config = NextcloudConfig(
      serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
      username: 'peer',
      password: 'secret',
      kind: 'peer',
      peerId: peerId,
    );

    // A -> B
    await a.saveNote('notes/from-a.typ', 'from a');
    await NextcloudSync(config).sync(b);
    var history = await readSyncHistory(b.storage);
    final received = history.singleWhere((c) => c.path == 'notes/from-a.typ');
    expect(received.incoming, isTrue);
    expect(received.kind, SyncChangeKind.changed);
    expect(received.remote, peerId);

    // B -> A
    served.clear();
    await b.saveNote('notes/from-b.typ', 'from b');
    await NextcloudSync(config).sync(b);
    history = await readSyncHistory(b.storage);
    final sent = history.singleWhere((c) => c.path == 'notes/from-b.typ');
    expect(sent.incoming, isFalse);
    expect(
      served,
      contains(('peer', 'notes/from-b.typ', SyncChangeKind.changed)),
    );

    served.clear();
    await b.storage.delete('notes/from-a.typ');
    await NextcloudSync(config).sync(b);
    history = await readSyncHistory(b.storage);
    expect(
      history.where((c) => c.kind == SyncChangeKind.deleted && !c.incoming),
      hasLength(1),
    );
    expect(
      served,
      contains(('peer', 'notes/from-a.typ', SyncChangeKind.deleted)),
    );
  });

  test('a file fetched again without a change is not received again', () async {
    final a = await _open('again-a');
    final b = await _open('again-b');
    var restarts = 0;
    final server = VaultDavServer(
      storage: a.storage,
      password: 'secret',
      // As after a restart: other etags for the same files.
      generation: (_) => restarts,
    );
    final port = await server.start();
    addTearDown(server.close);
    final config = NextcloudConfig(
      serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
      username: 'peer',
      password: 'secret',
      kind: 'peer',
      peerId: 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6',
    );
    await a.saveNote('notes/a.typ', 'from a');
    await NextcloudSync(config).sync(b);
    Future<int> received() async => (await readSyncHistory(
      b.storage,
    )).where((c) => c.path == 'notes/a.typ').length;
    expect(await received(), 1);
    restarts++;
    await NextcloudSync(config).sync(b);
    expect(await received(), 1);
  });

  test(
    'the serving side hears what was fetched, written and deleted',
    () async {
      final a = await _open('exchange-a');
      final b = await _open('exchange-b');
      final heard = <(String, bool, bool)>[];
      final told = <(String, int)>[];
      final server = VaultDavServer(
        storage: a.storage,
        password: 'secret',
        onExchanged: (user, path, modified, {required fetched}) =>
            heard.add((path, modified != null, fetched)),
        onConflicts: (from, count, _) => told.add((from, count)),
      );
      final port = await server.start();
      addTearDown(server.close);
      final config = NextcloudConfig(
        serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
        username: 'peer',
        password: 'secret',
        kind: 'peer',
        peerId: 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6',
      );
      await a.saveNote('notes/a.typ', 'from a');
      await b.saveNote('notes/b.typ', 'from b');
      await NextcloudSync(config).sync(b);
      expect(heard, contains(('notes/a.typ', true, true)));
      expect(heard, contains(('notes/b.typ', true, false)));
      await b.storage.delete('notes/a.typ');
      await NextcloudSync(config).sync(b);
      expect(heard, contains(('notes/a.typ', false, false)));

      Future<int> tell(String body) async {
        final client = HttpClient();
        final request = await client.postUrl(
          Uri.parse('http://127.0.0.1:$port${VaultDavServer.conflictsPath}'),
        );
        request.headers.set(
          HttpHeaders.authorizationHeader,
          'Basic ${base64Encode(utf8.encode('peer:secret'))}',
        );
        request.write(body);
        final response = await request.close();
        await response.drain<void>();
        client.close();
        return response.statusCode;
      }

      expect(await tell('{"count": 2}'), HttpStatus.noContent);
      expect(await tell('{"count": -1}'), HttpStatus.badRequest);
      expect(told, [('peer', 2)]);
    },
  );
}
