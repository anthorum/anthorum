import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/vault.dart';
import '../support/dav.dart';

/// Both devices add an entry to one daily note and sync merges the two. The
/// upload of the merged text was refused (412) on a server that compresses
/// downloads, whose ETag "…-gzip" went back in If-Match, and is refused when a
/// third text arrives in between. It then counted as sent and never left.
void main() {
  for (final gzip in [true, false]) {
    test(
      'merged lines reach the other device (${gzip ? 'gzip downloads' : 'server moved during the merge'})',
      () async {
        final d = Dav()..gzipGets = gzip;
        await d.start();
        final tmp = await Directory.systemTemp.createTemp('hard-merge');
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
        const p = 'daily/2026/12/2026-12-24.typ';
        Future<void> add(Vault v, String line) async =>
            v.saveNote(p, '${await v.readText(p)}$line\n');

        await add(a, '- 09:00 start');
        await sync(a);
        await sync(a);
        await sync(b);
        await sync(b);
        await add(a, '- 10:00 ALPHA');
        await add(b, '- 11:00 BRAVO');
        await sync(b);
        if (!gzip) {
          // Another device writes while A merges.
          var once = true;
          d.before = (method, path) {
            if (method == 'PUT' && path == p && once) {
              once = false;
              d.put(
                p,
                utf8.encode(
                  '${utf8.decode(d.files[p]!.bytes)}- 12:00 CHARLIE\n',
                ),
              );
            }
          };
        }
        await sync(a);
        expect(
          await a.readText(p),
          allOf(contains('ALPHA'), contains('BRAVO')),
        );
        for (var i = 0; i < 3; i++) {
          await sync(a);
          await sync(b);
        }
        final server = utf8.decode(d.files[p]!.bytes);
        await add(b, '- 13:00 later on B');
        for (var i = 0; i < 2; i++) {
          await sync(b);
          await sync(a);
        }
        final copies = [
          for (final e in await a.storage.list(
            path: '.anthorum/undo',
            recursive: true,
          ))
            if (!e.isDirectory) await a.storage.readText(e.path),
        ];
        expect(
          server,
          contains('ALPHA'),
          reason: 'the merge never reached the server',
        );
        expect(
          await a.readText(p),
          contains('ALPHA'),
          reason:
              'lost on A; in copies: ${copies.any((c) => c.contains('ALPHA'))}',
        );
        expect(await b.readText(p), contains('ALPHA'));
      },
    );
  }

  test('a merged note that 0.49.1 recorded as sent goes out', () async {
    final d = Dav();
    await d.start();
    final tmp = await Directory.systemTemp.createTemp('hard-heal');
    addTearDown(() async {
      await d.server.close(force: true);
      await tmp.delete(recursive: true);
    });
    final a = Vault(Directory('${tmp.path}/a'));
    await a.ensureCreated();
    NextcloudSync engine() => NextcloudSync(
      NextcloudConfig(
        serverUrl:
            'http://127.0.0.1:${d.port}/remote.php/dav/files/alice/TyLogVault',
        username: 'alice',
        password: 'x',
      ),
    );
    const p = 'daily/2026/12/2026-12-24.typ';
    await a.saveNote(p, '${await a.readText(p)}- 09:00 start\n');
    await engine().sync(a);
    await engine().sync(a);
    final base = await a.readText(p);
    d.put(p, utf8.encode('$base- 11:00 BRAVO\n'));
    await a.storage.writeText(p, '$base- 10:00 ALPHA\n- 11:00 BRAVO\n');
    final state = await loadSyncStateForTesting(engine(), a);
    final stat = (await a.storage.stat(p))!;
    await saveSyncStateForTesting(engine(), a, {
      ...state.cursors,
      p: SyncCursor(
        localMillis: stat.modified!.millisecondsSinceEpoch,
        localSize: stat.size,
        remoteMillis: d.files[p]!.modified.millisecondsSinceEpoch,
        localSha256: await a.storage.hash(p),
        uploadedSha256: state.cursors[p]!.uploadedSha256,
        remoteEtag: d.files[p]!.etag.replaceAll('"', ''),
      ),
    });
    await a.saveNote('notes/other.typ', 'x');
    await engine().sync(a);
    final server = utf8.decode(d.files[p]!.bytes);
    expect(server, allOf(contains('ALPHA'), contains('BRAVO')));
    expect(await a.readText(p), server);
    expect(await loadSyncConflicts(a), isEmpty);
  });
}
