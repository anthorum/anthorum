// GF.4b: valid time on facts, as-of recall, and remember as a proposal
// only (ADR 0009 Revision 2026-12-21).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  AgentFact fact({String? from, String? until, String? replaces}) =>
      AgentFact.fromRecord(
        id: 'fact-1',
        path: 'notes/records/fact/fact-1.typ',
        title: 'Retries stay at 3',
        properties: {
          'statement': 'Retries stay at 3',
          'reason': 'The server rate-limits',
          'cites': ['me/app@feedbeef00:lib/sync.dart#retries', 'note:n1'],
          'cite_shas': ['0123456789abcdef', ''],
          'valid_from': ?from,
          'valid_until': ?until,
          'replaces': ?replaces,
        },
      );

  group('valid time', () {
    test('a fact without dates keeps the hash it had before GF.4b', () {
      // Computed with the pre-GF.4b formula; accepted facts stay accepted.
      expect(
        fact().contentHash,
        'd777d21b5a9c8930bfe74afa461232918294fc4ddd8f8e26cbbf0c77d5790a60',
      );
      expect(fact(replaces: 'fact-0').contentHash, fact().contentHash);
      expect(fact(from: '2026-01-01').contentHash, isNot(fact().contentHash));
      expect(
        fact(until: '2026-01-01').contentHash,
        isNot(fact(from: '2026-01-01').contentHash),
      );
      // Anything but YYYY-MM-DD is not a date.
      expect(fact(from: 'soon').validFrom, isNull);
      expect(isFactDay('2026-02-31'), false);
      expect(isFactDay('2026-02-28'), true);
      expect(fact(until: '2026-02-30').validUntil, isNull);
    });

    test('valid_from is inclusive, valid_until exclusive', () {
      final f = fact(from: '2026-03-01', until: '2026-04-01');
      expect(f.validOn('2026-02-28'), false);
      expect(f.validOn('2026-03-01'), true);
      expect(f.validOn('2026-03-31'), true);
      expect(f.validOn('2026-04-01'), false);
      expect(fact().validOn('1999-01-01'), true);
    });

    test('memory on a day follows that day\'s latest decision', () {
      final f = fact(from: '2026-01-01');
      FactDecision row(String decision, String at) =>
          FactDecision(f.id, decision, f.contentHash, at);
      final rows = [
        row('accepted', '2026-06-01T10:00:00Z'),
        row('retracted', '2026-09-01T10:00:00Z'),
      ];
      bool on(String day) => factIsMemoryOn(f, rows, day, asOf: true);
      expect(on('2026-05-31'), false, reason: 'not yet accepted');
      expect(on('2026-06-01'), true);
      expect(on('2026-08-31'), true);
      expect(on('2026-09-01'), false, reason: 'retracted that day');
      expect(factIsMemoryOn(f, rows, '2026-12-21'), false);
      expect(factIsMemoryOn(f, rows.take(1).toList(), '2026-12-21'), true);
      // Not valid yet on the day: not memory, whatever the decision.
      expect(factIsMemoryOn(f, rows.take(1).toList(), '2025-12-31'), false);
      // Ending it (supersede --by) keeps the acceptance on earlier days;
      // any other edit since the decision does not.
      final ended = fact(from: '2026-01-01', until: '2026-12-01');
      expect(
        factIsMemoryOn(ended, rows.take(1).toList(), '2026-07-01', asOf: true),
        true,
      );
      final edited = AgentFact.fromRecord(
        id: 'fact-1',
        path: f.path,
        title: 'Retries stay at 9',
        properties: {
          'statement': 'Retries stay at 9',
          'valid_from': '2026-01-01',
        },
      );
      expect(
        factIsMemoryOn(edited, rows.take(1).toList(), '2026-07-01', asOf: true),
        false,
      );
    });
  });

  group('remember and as-of recall', () {
    late Directory temp;
    late Directory vault;
    Future<void> write(String path, String text) async {
      final file = File('${temp.path}/$path');
      await file.parent.create(recursive: true);
      await file.writeAsString(text);
    }

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('anthorum_gf4b_');
      vault = Directory('${temp.path}/vault');
      await write('vault/.anthorum/settings.json', '{"version":5}');
      await write(
        'vault/notes/sync-notes.typ',
        '#import "/_system/tylog.typ" as tylog\n\n'
            '#show: tylog.note.with(id: "sync-notes", title: "Sync notes", kind: "note")\n\n'
            'Retries and the rate limit.\n',
      );
      await write(
        'vault/${repoMapPath(const GitHubRepoRef('me', 'app'))}',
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
    });
    tearDown(() => temp.delete(recursive: true));

    Future<ProcessResult> cli(List<String> args) => Process.run(
      Platform.resolvedExecutable,
      ['run', 'bin/anthorum.dart', ...args],
    );
    File decisions() => File('${vault.path}/$factDecisionsPath');

    test(
      'remember proposes only, with every guard; no tool writes decisions',
      () async {
        final process = await Process.start(Platform.resolvedExecutable, [
          'run',
          'bin/anthorum.dart',
          'mcp',
          vault.path,
        ]);
        final lines = StreamIterator(
          process.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter()),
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

        Future<Map> remember(Map<String, Object> args) =>
            call('tools/call', {'name': 'remember', 'arguments': args});
        String text(Map result) => result['content'][0]['text'] as String;
        Future<void> refused(Map<String, Object> args, String reason) async {
          final result = await remember(args);
          expect(result['isError'], true, reason: text(result));
          expect(text(result), contains(reason));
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
          key: ?value,
        };
        await refused(but('source', null), 'Invalid arguments');
        await refused(but('source', '  '), 'needs a source');
        await refused(but('cites', <String>[]), 'at least one citation');
        await refused(but('cites', ['garbage']), 'Cannot read citation');
        await refused(but('cites', ['note:nope']), 'No note with id nope');
        await refused(but('cites', ['other/repo:lib/x.dart']), 'No repo map');
        await refused(
          but('cites', ['me/app:lib/sync.dart#nope']),
          'not in the repo map',
        );
        await refused(but('valid_from', 'May'), 'Not a date');
        await refused({
          ...ok,
          'valid_from': '2026-02-01',
          'valid_until': '2026-01-01',
        }, 'before valid_until');

        final made = await remember(ok);
        expect(made['isError'], isNot(true), reason: text(made));
        final factId = RegExp(r'Proposed (\S+)\.').firstMatch(text(made))![1]!;
        // The same decision again, spaced differently or pinned: duplicate.
        await refused({
          ...ok,
          'statement': ' retries stay at 3. ',
          'cites': [
            'note:sync-notes',
            'me/app@feedbeef00:lib/sync.dart#retries',
          ],
        }, 'already exists: $factId (proposed)');

        var facts = await readFactRecords(LocalVaultStorage(vault));
        expect(facts.single.agent, 'test-agent');
        expect(facts.single.source, 'chat 2026-12-21');

        // A proposal is never recalled.
        final recall = text(
          await call('tools/call', {
            'name': 'recall',
            'arguments': {'query': 'retries'},
          }),
        );
        expect(recall, contains('No accepted decisions match.'));
        expect(recall, contains('Not yet decided by the user: 1'));

        // Flood guard: 20 waiting proposals refuse the next one.
        for (var i = 1; i < maxWaitingProposals; i++) {
          final r = await remember(but('statement', 'Decision $i'));
          expect(r['isError'], isNot(true), reason: text(r));
        }
        await refused(but('statement', 'One more'), '20 proposals are waiting');

        // Calling every listed tool with any arguments writes no decision.
        final tools = (await call('tools/list', {}))['tools'] as List;
        for (final tool in tools) {
          for (final args in [
            <String, Object>{},
            {'id': factId, 'decision': 'accepted', 'fact': factId},
          ]) {
            await call('tools/call', {'name': tool['name'], 'arguments': args});
          }
        }
        expect(decisions().existsSync(), false);
        facts = await readFactRecords(LocalVaultStorage(vault));
        expect(facts.map((f) => factStatus(f, const [])).toSet(), {'proposed'});
        await process.stdin.close();
        expect(await process.exitCode, 0);
        await lines.cancel();

        // The server code never calls the decision writer.
        expect(
          File('bin/mcp.dart').readAsStringSync(),
          isNot(contains('recordFactDecision(')),
        );

        // The CLI door proposes the same way.
        var result = await cli([
          'facts',
          vault.path,
          'propose',
          'Merge keeps both',
          '--cite',
          'me/app:lib/sync.dart#SyncMerge',
        ]);
        expect(result.exitCode, 1);
        expect(result.stderr, contains('needs a source'));
      },
      timeout: const Timeout(Duration(minutes: 4)),
    );

    test('supersede --by, expired facts and as-of history', () async {
      Future<String> add(String statement, List<String> extra) async {
        final result = await cli([
          'facts',
          vault.path,
          'add',
          statement,
          '--cite',
          'me/app:lib/sync.dart#retries',
          ...extra,
        ]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        return (result.stdout as String).split(':').first.trim();
      }

      var result = await cli([
        'facts',
        vault.path,
        'propose',
        'Merge keeps both',
        '--cite',
        'me/app:lib/sync.dart#SyncMerge',
        '--source',
        'review',
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, contains(': proposed'));

      final old = await add('Retries stay at 3', ['--from', '2026-01-01']);
      final next = await add('Retries stay at 5', []);
      final gone = await add('Sync runs hourly', [
        '--from',
        '2026-01-01',
        '--until',
        '2026-02-01',
      ]);
      final dropped = await add('Retries log twice', []);
      expect(
        (await cli(['facts', vault.path, 'retract', dropped])).exitCode,
        0,
      );
      result = await cli(['facts', vault.path, 'supersede', old, '--by', 'x']);
      expect(result.exitCode, 1);
      result = await cli(['facts', vault.path, 'supersede', old, '--by', next]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, contains('$old: superseded by $next'));

      final today = DateTime.now().toIso8601String().substring(0, 10);
      final storage = LocalVaultStorage(vault);
      var facts = {for (final f in await readFactRecords(storage)) f.id: f};
      var rows = await readFactDecisions(storage);
      expect(facts[next]!.replaces, old);
      expect(facts[old]!.validUntil, today);
      expect(factStatus(facts[old]!, rows), 'superseded');
      // `replaces` is outside the hash: the new fact stays accepted.
      expect(factStatus(facts[next]!, rows), 'accepted');

      result = await cli(['recall', vault.path]);
      var out = result.stdout as String;
      expect(out, contains('Retries stay at 5'));
      expect(out, isNot(contains('Retries stay at 3')));
      expect(out, isNot(contains('Sync runs hourly')));
      expect(out, isNot(contains('Retries log twice')));
      expect(out, contains('2 earlier decisions (ask with as_of)'));
      expect(out, contains('Not yet decided by the user: 1'));

      // Backdate the history: accepted in spring, retracted in autumn.
      String at(String fact, String decision) => switch ((fact, decision)) {
        (_, 'accepted') when fact == old || fact == dropped =>
          '2026-06-01T10:00:00Z',
        (_, 'accepted') when fact == gone => '2026-01-10T10:00:00Z',
        (_, 'retracted') => '2026-09-01T10:00:00Z',
        _ => '${today}T10:00:00Z',
      };
      decisions().writeAsStringSync(
        [
          for (final line in decisions().readAsLinesSync())
            if (line.trim().isNotEmpty)
              jsonEncode({
                ...jsonDecode(line) as Map,
                'at': at(
                  (jsonDecode(line) as Map)['fact'] as String,
                  (jsonDecode(line) as Map)['decision'] as String,
                ),
              }),
        ].join('\n'),
      );

      result = await cli(['recall', vault.path, '--as-of', '2026-07-01']);
      out = result.stdout as String;
      expect(out, contains('Memory as of 2026-07-01'));
      expect(out, contains('not as of 2026-07-01'));
      expect(out, contains('Retries stay at 3'));
      expect(out, contains('Retries log twice'));
      expect(out, isNot(contains('Retries stay at 5')));
      expect(out, isNot(contains('Sync runs hourly')));
      expect(out, isNot(contains('earlier decisions')));

      result = await cli(['recall', vault.path, '--as-of', '2026-01-15']);
      out = result.stdout as String;
      expect(out, contains('Sync runs hourly'));
      expect(out, isNot(contains('Retries stay at 3')));

      result = await cli(['recall', vault.path, '--as-of', '2026-10-01']);
      expect(result.stdout, contains('Retries stay at 3'));
      expect(result.stdout, isNot(contains('Retries log twice')));
      expect(
        (await cli(['recall', vault.path, '--as-of', 'yesterday'])).exitCode,
        isNot(0),
      );

      // A human edit that adds dates makes the fact `edited`.
      final file = File('${vault.path}/${facts[next]!.path}');
      file.writeAsStringSync(
        file.readAsStringSync().replaceFirst(
          '("statement":',
          '("valid_from": "2026-03-01", "statement":',
        ),
      );
      facts = {for (final f in await readFactRecords(storage)) f.id: f};
      rows = await readFactDecisions(storage);
      expect(facts[next]!.validFrom, '2026-03-01');
      expect(factStatus(facts[next]!, rows), 'edited');
    }, timeout: const Timeout(Duration(minutes: 4)));
  });
}
