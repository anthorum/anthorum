import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/sync_versions.dart';
import 'package:anthorum/vault.dart';
import '../support/dav.dart';

/// Another device deletes a note that was in sync. Its text was only in
/// `.anthorum/local-history`, which no screen shows, so it could not be
/// brought back in the app.
void main() {
  test('a note deleted by another device can be restored here', () async {
    final d = Dav();
    await d.start();
    final tmp = await Directory.systemTemp.createTemp('hard-deleted');
    addTearDown(() async {
      await d.server.close(force: true);
      await tmp.delete(recursive: true);
    });
    final a = Vault(Directory('${tmp.path}/a'));
    final b = Vault(Directory('${tmp.path}/b'));
    await a.ensureCreated();
    await b.ensureCreated();
    Future<SyncResult> sync(Vault v) => NextcloudSync(
      NextcloudConfig(
        serverUrl:
            'http://127.0.0.1:${d.port}/remote.php/dav/files/alice/TyLogVault',
        username: 'alice',
        password: 'x',
      ),
    ).sync(v);
    const p = 'notes/walk.typ';

    await a.saveNote(p, '= Walk\n\nALPHA\n');
    for (var i = 0; i < 2; i++) {
      await sync(a);
      await sync(b);
    }
    final text = await a.readText(p);
    await b.storage.delete(p);
    await sync(b);
    await sync(a);
    expect(await a.storage.exists(p), isFalse);

    final kept = (await listSyncVersions(
      a.storage,
    )).where((v) => v.path == p).toList();
    expect(kept, hasLength(1));
    await restoreSyncVersion(a, kept.single);
    expect(await a.readText(p), text);

    await sync(a);
    await sync(b);
    expect(await b.readText(p), text);
  });

  test('so can one that a paired device deletes here', () async {
    final tmp = await Directory.systemTemp.createTemp('hard-deleted-peer');
    final a = Vault(Directory('${tmp.path}/a'));
    final b = Vault(Directory('${tmp.path}/b'));
    await a.ensureCreated();
    await b.ensureCreated();
    // A leads; B only answers, so the delete reaches B's server.
    final server = VaultDavServer(
      storage: b.storage,
      password: 'x',
      generation: b.writeGeneration,
      onWritten: (path) =>
          b.restoreWriteMarkers(path, stale: true, pendingSync: true),
    );
    final port = await server.start();
    addTearDown(() async {
      await server.close();
      await tmp.delete(recursive: true);
    });
    Future<SyncResult> sync() => NextcloudSync(
      NextcloudConfig(
        serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
        username: 'peer',
        password: 'x',
        kind: 'peer',
        peerId: 'b' * 32,
      ),
    ).sync(a);
    const p = 'notes/walk.typ';

    await a.saveNote(p, '= Walk\n\nALPHA\n');
    await sync();
    await sync();
    final text = await b.readText(p);
    await a.storage.delete(p);
    await sync();
    expect(await b.storage.exists(p), isFalse);

    final kept = (await listSyncVersions(
      b.storage,
    )).where((v) => v.path == p).toList();
    expect(kept, hasLength(1));
    await restoreSyncVersion(b, kept.single);
    expect(await b.readText(p), text);
  });
}
