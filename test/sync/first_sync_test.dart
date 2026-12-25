import 'dart:convert';
import 'dart:io';

import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/vault.dart';
import 'package:flutter_test/flutter_test.dart';

import '../sync_hard/dav.dart';

/// The first sync of a vault that already has files (RC.3): no record says
/// what both sides last agreed on. Files the app or an agent writes, and notes
/// where one copy only has more, never ask. File times decide nothing: copying
/// a vault, or a download, can set them to now.
void main() {
  String record(String status) =>
      '#show: anthorum.note.with(\n  id: "item",\n  kind: "news-item",\n'
      '  properties: ("status": "$status", "owner": "news-bot",),\n)\n\nText\n';

  /// Path to the copy here, the copy there, and what both must hold after.
  final settled = {
    '_system/clusters/snapshot.json': (
      '{"at":"2026-12-17T10:00:00Z","a":1}',
      '{"at":"2026-12-18T10:00:00Z","b":2}',
    ),
    '_system/clusters/proposals.json': ('{"p":{"x":1}}', '{"p":{"y":2}}'),
    '_system/workers/Mac.json': ('{"beat":1}', '{"beat":2}'),
    '_system/enrich/queue.json': ('{"done":["a"]}', '{"done":["b"]}'),
    '_system/reading/articles.json': (
      '{"at":"2026-12-17T10:00:00Z"}',
      '{"at":"2026-12-18T10:00:00Z"}',
    ),
    '_system/decisions/log.jsonl': (
      '{"at":"2026-12-17T10:00:00Z","n":1}\n',
      '{"at":"2026-12-18T10:00:00Z","n":2}\n',
    ),
    'notes/records/news-item/item.typ': (record('pending'), record('done')),
    'notes/longer-there.typ': ('= A\none\n', '= A\none\ntwo\n'),
    'notes/longer-here.typ': ('= A\none\ntwo\n', '= A\none\n'),
    'daily/2026/12/2026-12-17.typ': (
      '= Day\n- 09:00 here\n',
      '= Day\n- 10:00 there\n',
    ),
  };

  for (final newerHere in [true, false]) {
    test('files nobody edited do not ask (newer file times '
        '${newerHere ? 'here' : 'there'})', () async {
      final server = Dav();
      await server.start();
      final dir = await Directory.systemTemp.createTemp('first-sync-');
      addTearDown(() async {
        await server.server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();
      void there(String path, String text) {
        final parts = path.split('/');
        for (var i = 1; i < parts.length; i++) {
          server.folders.putIfAbsent(parts.take(i).join('/'), server.tag);
        }
        server.put(path, utf8.encode(text));
      }

      Future<void> here(String path, String text) async {
        final file = File('${dir.path}/$path');
        await file.parent.create(recursive: true);
        await file.writeAsString(text);
        await file.setLastModified(
          DateTime.now().add(Duration(days: newerHere ? 3 : -3)),
        );
      }

      for (final MapEntry(key: path, value: (mine, theirs))
          in settled.entries) {
        await here(path, mine);
        there(path, theirs);
      }
      // The same words rewritten on both sides: only a person can choose.
      const asks = 'notes/rewritten.typ';
      await here(asks, '= Plan\nMonday\n');
      there(asks, '= Plan\nTuesday\n');

      Future<SyncResult> sync() => NextcloudSync(
        NextcloudConfig(
          serverUrl: 'http://127.0.0.1:${server.port}',
          username: 'alice',
          password: 'x',
        ),
      ).sync(vault);
      await sync();
      await sync();

      expect((await loadSyncConflicts(vault)).map((c) => c.path), [asks]);
      expect(await vault.readText(asks), contains('Monday'));
      expect(utf8.decode(server.files[asks]!.bytes), contains('Tuesday'));
      for (final path in settled.keys) {
        expect(
          utf8.decode(server.files[path]!.bytes),
          await vault.readText(path),
          reason: path,
        );
      }
      for (final path in ['longer-here', 'longer-there']) {
        expect(await vault.readText('notes/$path.typ'), '= A\none\ntwo\n');
      }
      expect(
        await vault.readText('daily/2026/12/2026-12-17.typ'),
        '= Day\n- 09:00 here\n- 10:00 there\n',
      );
      expect(
        await vault.readText('notes/records/news-item/item.typ'),
        record('done'),
      );
    });
  }
}
