import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/sync_history.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/vault.dart';

import '../support/temp_dir.dart';

const _file = '.anthorum/sync_history.jsonl';

SyncChange _change(String path, {int minute = 0}) => SyncChange(
  at: DateTime.utc(2026, 1, 1, 10, minute),
  path: path,
  kind: SyncChangeKind.changed,
  incoming: true,
  remote: 'node-a',
);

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
}
