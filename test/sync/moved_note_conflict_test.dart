import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/vault.dart';
import '../support/dav.dart';

/// A note with an open conflict is moved or renamed outside the app (or in it,
/// just before the app closes). The next sync took the server's other text for
/// the moved file: the two were recorded as equal, and the next edit from the
/// other device replaced this device's text without a copy.
void main() {
  for (final olderRecord in [false, true]) {
    test('moving a note with an open conflict keeps both texts'
        '${olderRecord ? ', also with the record 0.49.1 left' : ''}', () async {
      final d = Dav();
      await d.start();
      final tmp = await Directory.systemTemp.createTemp('hard-move');
      addTearDown(() async {
        await d.server.close(force: true);
        await tmp.delete(recursive: true);
      });
      Vault open(String n) => Vault(Directory('${tmp.path}/$n'));
      var a = open('a');
      final b = open('b');
      await a.ensureCreated();
      await b.ensureCreated();
      String note(String t) =>
          '#import "../_system/tylog.typ" as tylog\n'
          '#show: tylog.note.with(id: "n", title: "N")\n$t\n';
      NextcloudConfig config() => NextcloudConfig(
        serverUrl:
            'http://127.0.0.1:${d.port}/remote.php/dav/files/alice/TyLogVault',
        username: 'alice',
        password: 'x',
      );
      Future<SyncResult> sync(Vault v) => NextcloudSync(config()).sync(v);

      await a.saveNote('notes/n.typ', note('base'));
      await sync(a);
      await sync(b);
      await a.saveNote('notes/n.typ', note('ALPHA'));
      await b.saveNote('notes/n.typ', note('BRAVO'));
      await sync(b);
      expect((await sync(a)).conflicts, 1);
      await sync(a); // the conflict waits through one more sync
      if (olderRecord) {
        final engine = NextcloudSync(config());
        final state = await loadSyncStateForTesting(engine, a);
        final file = d.files['notes/n.typ']!;
        final stat = (await a.storage.stat('notes/n.typ'))!;
        await saveSyncStateForTesting(engine, a, {
          ...state.cursors,
          'notes/n.typ': SyncCursor(
            localMillis: stat.modified!.millisecondsSinceEpoch,
            localSize: stat.size,
            remoteMillis: file.modified.millisecondsSinceEpoch,
            localSha256: await a.storage.hash('notes/n.typ'),
            remoteEtag: file.etag.replaceAll('"', ''),
          ),
        });
      }

      await File(
        '${tmp.path}/a/notes/n.typ',
      ).rename('${tmp.path}/a/notes/m.typ');
      a = open('a');
      await sync(a);
      await sync(b);
      // The other device writes on.
      for (final p in ['notes/n.typ', 'notes/m.typ']) {
        if (await b.exists(p)) {
          await b.saveNote(p, '${await b.readText(p)}more\n');
        }
      }
      for (var i = 0; i < 2; i++) {
        await sync(b);
        await sync(a);
      }

      final where = <String>[];
      for (final e in await a.storage.list(recursive: true)) {
        if (e.isDirectory || e.path.startsWith('.anthorum/local-history/')) {
          continue;
        }
        if (utf8
            .decode(await a.storage.readBytes(e.path), allowMalformed: true)
            .contains('ALPHA')) {
          where.add(e.path);
        }
      }
      expect(where, isNotEmpty, reason: "this device's text is gone");
    });
  }
}
