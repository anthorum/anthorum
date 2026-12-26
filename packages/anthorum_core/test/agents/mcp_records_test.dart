import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
    group('upsert_record', () {
    late Directory vault;
    late Process process;
    late StreamIterator<String> responses;
    var requestId = 0;

    Future<Map> call(String name, Map<String, Object> arguments) async {
      process.stdin.writeln(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': ++requestId,
          'method': 'tools/call',
          'params': {'name': name, 'arguments': arguments},
        }),
      );
      expect(await responses.moveNext(), true);
      return (jsonDecode(responses.current) as Map)['result'] as Map;
    }

    Map<String, Object> record({String id = 'n1'}) => {
      'kind': 'news-item',
      'id': id,
      'title': 'First title',
      'owner': 'agent-a',
      'properties': {
        'source': 'Example',
        'status': 'draft',
        'drafted_at': '2026-12-07',
      },
      'body': 'First body',
    };

    File note(String id) =>
        File('${vault.path}/notes/records/news-item/$id.typ');
    File ledger() => File('${vault.path}/_system/decisions/mcp.jsonl');
    Future<List<dynamic>> decisions() async => const LineSplitter()
        .convert(await ledger().readAsString())
        .map(jsonDecode)
        .toList();

    setUp(() async {
      vault = await Directory.systemTemp.createTemp('anthorum_mcp_record_');
      final settings = File('${vault.path}/.anthorum/settings.json');
      await settings.parent.create(recursive: true);
      await settings.writeAsString('{"version":5}');
      await Directory('${vault.path}/notes').create();
      process = await Process.start(Platform.resolvedExecutable, [
        'run',
        'bin/anthorum.dart',
        'mcp',
        vault.path,
      ]);
      responses = StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      );
    });

    tearDown(() async {
      await process.stdin.close();
      expect(await process.exitCode, 0);
      await responses.cancel();
      await vault.delete(recursive: true);
    });

    test('creates a searchable, compilable record and logs creation', () async {
      expect((await call('upsert_record', record()))['isError'], isNot(true));
      final source = await note('n1').readAsString();
      final scanned = scanNote('notes/records/news-item/n1.typ', source);
      expect(scanned.id, 'n1');
      expect(scanned.kind, 'news-item');
      expect(scanned.title, 'First title');
      expect(scanned.properties, containsPair('source', 'Example'));
      expect(scanned.properties, containsPair('status', 'draft'));
      expect(scanned.properties, containsPair('drafted_at', '2026-12-07'));
      expect(scanned.properties, containsPair('owner', 'agent-a'));
      expect(source, contains('First body'));
      final found = await call('get_note', {'id': 'n1'});
      expect(found['isError'], isNot(true));
      expect(found['content'][0]['text'], source);
      final entries = await decisions();
      expect(entries, hasLength(1));
      expect(entries.single, containsPair('source', 'mcp'));
      expect(entries.single, containsPair('item', 'n1'));
      expect(entries.single, containsPair('context', 'news-item, agent-a'));
      expect(entries.single, containsPair('action', 'created-record'));

      expect(source, startsWith('#import "/_system/tylog.typ" as tylog'));
      await Directory('${vault.path}/_system').create(recursive: true);
      await File(
        '../../typst/tylog/lib.typ',
      ).copy('${vault.path}/_system/tylog.typ');
      final compile = await Process.run('typst', [
        'compile',
        '--root',
        vault.path,
        '${vault.path}/notes/records/news-item/n1.typ',
        '${vault.path}/out.pdf',
      ]);
      expect(compile.exitCode, 0, reason: '${compile.stderr}');
    });

    test('an update keeps what the user added to the record', () async {
      expect((await call('upsert_record', record()))['isError'], isNot(true));
      final file = note('n1');
      final mine = (await file.readAsString())
          .replaceFirst('tags: ()', 'tags: ("mine",)')
          .replaceFirst('aliases: ()', 'aliases: ("Other name",)')
          .replaceFirst('project: none', 'project: "garden"')
          .replaceFirst('First body', 'First body\n\n== My own words\n\nKept.');
      await file.writeAsString(mine);
      final update = record()
        ..remove('body')
        ..['properties'] = {'status': 'published'};
      expect((await call('upsert_record', update))['isError'], isNot(true));
      expect(
        await file.readAsString(),
        mine.replaceFirst('"status": "draft"', '"status": "published"'),
      );
      // A body that is sent replaces the text, not the user's details.
      expect(
        (await call('upsert_record', record()..['body'] = 'New'))['isError'],
        isNot(true),
      );
      final source = await file.readAsString();
      expect(source, endsWith(')\n\nNew\n'));
      expect(source, contains('"Other name"'));
      expect(source, contains('project: "garden"'));
    });

    test(
      'updates the same owner, merging properties and replacing body',
      () async {
        expect((await call('upsert_record', record()))['isError'], isNot(true));
        final updated = record()
          ..['title'] = 'Updated title'
          ..['properties'] = {'status': 'published', 'reason': 'ready'}
          ..['body'] = 'Replacement body';
        expect((await call('upsert_record', updated))['isError'], isNot(true));
        final source = await note('n1').readAsString();
        final scanned = scanNote('notes/records/news-item/n1.typ', source);
        expect(scanned.title, 'Updated title');
        expect(scanned.properties, containsPair('status', 'published'));
        expect(scanned.properties, containsPair('reason', 'ready'));
        expect(scanned.properties, containsPair('drafted_at', '2026-12-07'));
        expect(scanned.properties, containsPair('source', 'Example'));
        expect(scanned.properties, containsPair('owner', 'agent-a'));
        expect(source, contains('Replacement body'));
        expect(source, isNot(contains('First body')));
        final entries = await decisions();
        expect(entries, hasLength(2));
        expect(entries.last, containsPair('item', 'n1'));
        expect(entries.last, containsPair('action', 'updated-record'));
      },
    );

    test('refuses another owner without changing the file or ledger', () async {
      expect((await call('upsert_record', record()))['isError'], isNot(true));
      final before = await note('n1').readAsBytes();
      final ledgerBefore = await ledger().readAsBytes();
      expect(
        (await call(
          'upsert_record',
          record()..['owner'] = 'agent-b',
        ))['isError'],
        true,
      );
      expect(await note('n1').readAsBytes(), before);
      expect(await ledger().readAsBytes(), ledgerBefore);
    });

    test('refuses an existing unowned note at another path', () async {
      final existing = File('${vault.path}/notes/n2.typ');
      await existing.writeAsString(
        '#show: tylog.note.with(id: "n2", title: "User note")\nUser body\n',
      );
      final before = await existing.readAsBytes();
      expect((await call('upsert_record', record(id: 'n2')))['isError'], true);
      expect(await existing.readAsBytes(), before);
      expect(await note('n2').exists(), false);
      expect(await ledger().exists(), false);
    });

    test('rejects invalid paths and property values without writing', () async {
      final invalid = [
        record()..['kind'] = 'a\nb',
        record()..['id'] = '../x',
        record()..['properties'] = {'status': 5},
        record()..['properties'] = {'status': 'bad\u0007value'},
      ];
      for (final args in invalid) {
        expect((await call('upsert_record', args))['isError'], true);
      }
      expect(
        await Directory('${vault.path}/notes').list(recursive: true).toList(),
        isEmpty,
      );
      expect(await ledger().exists(), false);
    });
  });

  test(
    'propose_mention queues a daily mention without changing the note',
    () async {
      final vault = await Directory.systemTemp.createTemp(
        'anthorum_mcp_mention_',
      );
      addTearDown(() => vault.delete(recursive: true));
      final settings = File('${vault.path}/.anthorum/settings.json');
      await settings.parent.create(recursive: true);
      await settings.writeAsString('{"version":5}');
      final note = File('${vault.path}/daily/2026/11/2026-11-05.typ');
      await note.parent.create(recursive: true);
      const source =
          '#let tylog = (note: (..args) => body => body)\n'
          '#show: tylog.note.with(id: "2026-11-05", title: "Day", kind: "daily", date: "2026-11-05")\n'
          'Met Alex today.\n';
      await note.writeAsString(source);
      final process = await Process.start(Platform.resolvedExecutable, [
        'run',
        'bin/anthorum.dart',
        'mcp',
        vault.path,
      ]);
      final responses = StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      );
      Future<Map> call(int id, String surface) async {
        process.stdin.writeln(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': id,
            'method': 'tools/call',
            'params': {
              'name': 'propose_mention',
              'arguments': {
                'id': '2026-11-05',
                'surface': surface,
                'type': 'person',
                'line': 3,
              },
            },
          }),
        );
        expect(await responses.moveNext(), true);
        return (jsonDecode(responses.current) as Map)['result'] as Map;
      }

      expect((await call(1, 'Alex'))['isError'], isNot(true));
      expect(await note.readAsString(), source);
      final sidecar = File(
        '${vault.path}/${enrichMentionsPath('daily/2026/11/2026-11-05.typ')}',
      );
      final proposal = EnrichMentions.tryParse(
        jsonDecode(await sidecar.readAsString()),
      )!;
      expect(proposal.contentSha, enrichContentSha(source));
      expect(proposal.mentions.single.surface, 'Alex');
      final ledger = File('${vault.path}/_system/decisions/mcp.jsonl');
      expect(
        const LineSplitter().convert(await ledger.readAsString()),
        hasLength(1),
      );
      expect((await call(2, 'Missing'))['isError'], true);
      await note.writeAsString('{"revision":{},"node":{}}');
      expect((await call(3, 'Alex'))['isError'], true);
      expect(
        const LineSplitter().convert(await ledger.readAsString()),
        hasLength(1),
      );
      expect(
        EnrichMentions.tryParse(
          jsonDecode(await sidecar.readAsString()),
        )!.mentions,
        hasLength(1),
      );
      await process.stdin.close();
      expect(await process.exitCode, 0);
      await responses.cancel();
    },
  );

  test('incoming_list returns new-attention notes without writing', () async {
    final vault = await Directory.systemTemp.createTemp(
      'anthorum_mcp_incoming_',
    );
    addTearDown(() => vault.delete(recursive: true));
    final settings = File('${vault.path}/.anthorum/settings.json');
    await settings.parent.create(recursive: true);
    await settings.writeAsString('{"version":5}');
    final notes = Directory('${vault.path}/notes');
    await notes.create();
    final fresh = File('${notes.path}/a.typ');
    const source =
        '#show: tylog.note.with(id: "a", title: "Idea", kind: "idea", date: "2026-11-05")\n';
    await fresh.writeAsString(source);
    await File('${notes.path}/b.typ').writeAsString(
      '#show: tylog.note.with(id: "b", title: "Kept", kind: "idea", properties: (attention: "kept"))\n',
    );
    await File(
      '${notes.path}/c.typ',
    ).writeAsString('#show: tylog.note.with(id: "c", title: "Ordinary")\n');
    final process = await Process.start(Platform.resolvedExecutable, [
      'run',
      'bin/anthorum.dart',
      'mcp',
      vault.path,
    ]);
    process.stdin.writeln(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'tools/call',
        'params': {'name': 'incoming_list', 'arguments': <String, Object>{}},
      }),
    );
    await process.stdin.close();
    final rows = await process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .toList();
    expect(await process.exitCode, 0);
    final result = (jsonDecode(rows.single) as Map)['result'];
    expect(result['isError'], isNot(true));
    expect(jsonDecode(result['content'][0]['text'] as String), [
      {
        'id': 'a',
        'title': 'Idea',
        'path': 'notes/a.typ',
        'kind': 'idea',
        'date': '2026-11-05',
      },
    ]);
    expect(await fresh.readAsString(), source);
    expect(await Directory('${vault.path}/_system').exists(), false);
  });
}
