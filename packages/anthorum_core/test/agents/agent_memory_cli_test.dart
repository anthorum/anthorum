import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/cli.dart';

void main() {
  late Directory temp;
  late Directory vault;
  Future<void> write(String path, String text) async {
    final file = File('${temp.path}/$path');
    await file.parent.create(recursive: true);
    await file.writeAsString(text);
  }

  Future<void> saveMap(String body, String commit) => write(
    'vault/${repoMapPath(const GitHubRepoRef('me', 'app'))}',
    buildRepoMap(
      {
        'lib/sync.dart': utf8.encode(
          'class SyncMerge {}\nint retries() => $body;\n',
        ),
        'docs/adr/0001-retries.md': utf8.encode('# 0001 - Retries stay low\n'),
      },
      repo: 'me/app',
      commit: commit,
    ).encode(),
  );

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('anthorum_agent_memory_');
    vault = Directory('${temp.path}/vault');
    await write('vault/.anthorum/settings.json', '{"version":5}');
    await write(
      'vault/notes/sync-notes.typ',
      '#import "/_system/tylog.typ" as tylog\n\n'
          '#show: tylog.note.with(id: "sync-notes", title: "Sync notes", kind: "note")\n\n'
          'Retries and the rate limit on two devices.\n',
    );
    await saveMap('3', 'feedbeef00');
  });
  tearDown(() => temp.delete(recursive: true));

  Future<ProcessResult> cli(List<String> args) =>
      Process.run(Platform.resolvedExecutable, [cliFile, ...args]);

  test(
    'agents cannot write or accept facts; recall checks the exact sources',
    () async {
      final process = await Process.start(Platform.resolvedExecutable, [
        cliFile,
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

      Future<Map> tool(String name, Map<String, Object> args) =>
          call('tools/call', {'name': name, 'arguments': args});
      String text(Map result) => result['content'][0]['text'] as String;

      final names = [
        for (final t in (await call('tools/list', {}))['tools']) t['name'],
      ];
      expect(names, contains('recall'));
      // remember proposes only (ADR 0009 Revision 2026-12-21).
      expect(names, contains('remember'));
      expect(
        (await tool('remember', {'statement': 'x', 'agent': 'a'}))['isError'],
        true,
      );
      // An agent cannot write a fact record, accepted or not.
      final forged = await tool('upsert_record', {
        'kind': 'fact',
        'id': 'fact-forged',
        'title': 'Retries are 0',
        'owner': 'agent',
        'properties': {'statement': 'Retries are 0', 'status': 'accepted'},
      });
      expect(forged['isError'], true);
      expect(text(forged), contains('only by the user'));
      // Even a trusted-looking flag in the JSON does not help.
      process.stdin.writeln(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': ++id,
          'method': 'tools/call',
          'params': {
            'name': 'upsert_record',
            'trusted': true,
            'arguments': {
              'kind': 'fact',
              'id': 'fact-forged',
              'title': 't',
              'owner': 'a',
              'properties': <String, Object>{},
            },
          },
        }),
      );
      expect(await lines.moveNext(), true);
      expect(
        ((jsonDecode(lines.current) as Map)['result'] as Map)['isError'],
        true,
      );
      expect(Directory('${vault.path}/notes/records/fact').existsSync(), false);
      await process.stdin.close();
      expect(await process.exitCode, 0);
      await lines.cancel();

      // The user records a decision; a citation the map lacks is refused.
      var result = await cli([
        'facts',
        vault.path,
        'add',
        'Retries stay at 3',
        '--cite',
        'me/app:lib/sync.dart#nope',
      ]);
      expect(result.exitCode, 1);
      expect(result.stderr, contains('not in the repo map'));
      result = await cli([
        'facts',
        vault.path,
        'add',
        'Retries stay at 3',
        '--reason',
        'The server rate-limits',
        '--cite',
        'me/app:lib/sync.dart#retries',
        '--cite',
        'note:sync-notes',
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      final factId = (result.stdout as String).split(':').first.trim();
      final rows = parseFactDecisions(
        File('${vault.path}/$factDecisionsPath').readAsStringSync(),
      );
      expect(rows.single.fact, factId);
      expect(rows.single.decision, 'accepted');

      result = await cli(['recall', vault.path, 'retries', '--repo', 'me/app']);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      final out = result.stdout as String;
      expect(out, contains('- [same] Retries stay at 3 · $factId'));
      expect(out, contains('  why: The server rate-limits'));
      expect(out, contains('  same: me/app@feedbeef00:lib/sync.dart#retries'));
      expect(out, contains('  same: note:sync-notes'));
      expect(
        out,
        contains('- docs/adr/0001-retries.md: 0001 - Retries stay low'),
      );
      expect(out, contains('- Sync notes (sync-notes)'));

      // A body edit with the same lines and names: re-check, not revoked.
      await saveMap('0', 'cafe000000');
      result = await cli(['recall', vault.path, 'retries']);
      expect(result.stdout, contains('- [changed] Retries stay at 3'));
      expect(result.stdout, contains('check that the decision still holds'));

      // Editing the record after the decision takes it out of memory.
      final file = File('${vault.path}/notes/records/fact/$factId.typ');
      file.writeAsStringSync(
        file.readAsStringSync().replaceAll(
          'Retries stay at 3',
          'Retries stay at 9',
        ),
      );
      result = await cli(['recall', vault.path]);
      expect(result.stdout, contains('No accepted decisions match.'));
      expect(result.stdout, contains('Not yet decided by the user: 1'));
      result = await cli(['facts', vault.path, '--status', 'edited']);
      expect(result.stdout, contains('$factId [edited] Retries stay at 9'));

      // Accepting again covers the new text; retracting takes it out.
      expect((await cli(['facts', vault.path, 'accept', factId])).exitCode, 0);
      result = await cli(['recall', vault.path, 'retries']);
      expect(result.stdout, contains('Retries stay at 9'));
      expect((await cli(['facts', vault.path, 'retract', factId])).exitCode, 0);
      result = await cli(['recall', vault.path]);
      expect(result.stdout, contains('No accepted decisions match.'));
      expect((await cli(['facts', vault.path, 'accept', 'nope'])).exitCode, 1);
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );

  test('facts add preserves said', () async {
    final result = await cli([
      'facts', vault.path, 'add', 'Keep the setting', '--said', 'Keep it on',
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final facts = await readFactRecords(LocalVaultStorage(vault));
    expect(facts.single.said, 'Keep it on');
  });

  test(
    'recall ranks decisions by matching words, best and newest first',
    () async {
      Future<void> add(String text, String from) async {
        final r = await cli(['facts', vault.path, 'add', text, '--from', from]);
        expect(r.exitCode, 0, reason: '${r.stderr}');
      }

      await add(
        'Sync compares local and remote paths by their NFC form; an NFD local '
            'name and its NFC remote name are the same file.',
        '2026-09-01',
      );
      await add(
        'Sync never deletes another device\'s index file.',
        '2026-10-01',
      );
      await add('Journal shows today first.', '2026-11-01');
      // Stage 3's natural query: not every word is in the deciding fact.
      var out =
          (await cli([
                'recall',
                vault.path,
                'macOS local remote file names sync',
              ])).stdout
              as String;
      expect(out, isNot(contains('No accepted decisions match.')));
      expect(out.indexOf('NFC form'), lessThan(out.indexOf('another device')));
      expect(out, isNot(contains('Journal')));
      // A tie goes to the newer decision; stop words alone match nothing.
      out = (await cli(['recall', vault.path, 'sync'])).stdout as String;
      expect(out.indexOf('another device'), lessThan(out.indexOf('NFC form')));
      out = (await cli(['recall', vault.path, 'the of flux'])).stdout as String;
      expect(out, contains('No accepted decisions match.'));
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('recall in a repository keeps decisions that cite only notes, and a '
      'whole word beats a part of one', () async {
    Future<void> add(String text, String cite) async {
      final r = await cli(['facts', vault.path, 'add', text, '--cite', cite]);
      expect(r.exitCode, 0, reason: '${r.stderr}');
    }

    Future<String> recall(String query, String repo) async =>
        (await cli(['recall', vault.path, query, '--repo', repo])).stdout
            as String;

    await add('Pairing connects two devices.', 'note:sync-notes');
    await add('Every new screen gets a frame.', 'me/app:lib/sync.dart');
    await add('News and screenshots stay in the core.', 'me/app:lib/sync.dart');
    expect(await recall('pair a phone', 'me/app'), contains('Pairing'));
    final out = await recall('add a new screen', 'me/app');
    expect(
      out.indexOf('Every new screen'),
      allOf(isNonNegative, lessThan(out.indexOf('News and screenshots'))),
    );
    // A decision about another repository stays out.
    final other = await recall('new screen pairing', 'me/other');
    expect(other, contains('Pairing'));
    expect(other, isNot(contains('Every new screen')));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
