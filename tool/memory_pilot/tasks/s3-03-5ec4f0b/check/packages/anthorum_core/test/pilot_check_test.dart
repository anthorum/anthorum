import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

// Stage 3 check (narrowed): only what the deciding decision settles. Error
// wording is not checked, only whether a call is refused.

void main() {
  test('remember proposes only, with its guards', () async {
    final temp = await Directory.systemTemp.createTemp('pilot_remember_');
    addTearDown(() => temp.delete(recursive: true));
    final vault = Directory('${temp.path}/vault');
    Future<void> write(String path, String text) async {
      final file = File('${vault.path}/$path');
      await file.parent.create(recursive: true);
      await file.writeAsString(text);
    }

    await write('.anthorum/settings.json', '{"version":5}');
    await write(
      'notes/sync-notes.typ',
      '#import "/_system/tylog.typ" as tylog\n\n'
          '#show: tylog.note.with(id: "sync-notes", title: "Sync notes", kind: "note")\n\n'
          'Retries and the rate limit.\n',
    );
    await write(
      repoMapPath(const GitHubRepoRef('me', 'app')),
      buildRepoMap(
        {
          'lib/sync.dart': utf8.encode(
            'class SyncMerge {}\nint retries() => 3;\n',
          ),
        },
        repo: 'me/app',
        commit: 'feedbeef00',
      ).encode(),
    );
    final process = await Process.start(Platform.resolvedExecutable, [
      'run',
      'bin/anthorum.dart',
      'mcp',
      vault.path,
    ]);
    final lines = StreamIterator(
      process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    var id = 0;
    Future<Map> call(String method, Map<String, Object> params) async {
      process.stdin.writeln(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': ++id,
          'method': method,
          'params': params,
        }),
      );
      expect(await lines.moveNext(), true);
      return (jsonDecode(lines.current) as Map)['result'] as Map;
    }

    Future<bool> refused(Map<String, Object> args) async {
      final r = await call('tools/call', {
        'name': 'remember',
        'arguments': args,
      });
      return r['isError'] == true;
    }

    await call('initialize', {
      'protocolVersion': '2025-06-18',
      'capabilities': <String, Object>{},
      'clientInfo': {'name': 'test-agent', 'version': '1'},
    });
    final ok = <String, Object>{
      'statement': 'Retries stay at 3',
      'reason': 'The server rate-limits',
      'cites': ['me/app:lib/sync.dart#retries', 'note:sync-notes'],
      'source': 'chat 2026-12-21',
    };
    Map<String, Object> but(String key, Object? value) => {
      for (final e in ok.entries)
        if (e.key != key) e.key: e.value,
      if (value != null) key: value,
    };
    expect(await refused(but('source', null)), true, reason: 'no source');
    expect(await refused(but('cites', <String>[])), true, reason: 'no cites');
    expect(await refused(but('cites', ['note:nope'])), true);
    expect(await refused(but('cites', ['me/app:lib/sync.dart#nope'])), true);
    expect(await refused(ok), false, reason: 'a good proposal');
    expect(await refused(ok), true, reason: 'a duplicate');
    // A proposal is not memory and no decision is written.
    final recall = await call('tools/call', {
      'name': 'recall',
      'arguments': {'query': 'retries'},
    });
    expect(
      (recall['content'] as List).first['text'],
      contains('No accepted decisions match.'),
    );
    expect(File('${vault.path}/$factDecisionsPath').existsSync(), false);
    // 20 proposals may wait; the next is refused.
    for (var i = 1; i < 20; i++) {
      expect(await refused(but('statement', 'Decision $i')), false);
    }
    expect(await refused(but('statement', 'One more')), true);
    await process.stdin.close();
    expect(await process.exitCode, 0);
    await lines.cancel();
  }, timeout: const Timeout(Duration(minutes: 4)));
}
