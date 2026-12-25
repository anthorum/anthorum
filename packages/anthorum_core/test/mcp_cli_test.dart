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
      expect(entries.single, containsPair('tool', 'upsert_record'));
      expect(entries.single, containsPair('id', 'n1'));
      expect(entries.single, containsPair('kind', 'news-item'));
      expect(entries.single, containsPair('owner', 'agent-a'));
      expect(entries.single, containsPair('action', 'create'));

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
        expect(entries.last, containsPair('tool', 'upsert_record'));
        expect(entries.last, containsPair('id', 'n1'));
        expect(entries.last, containsPair('kind', 'news-item'));
        expect(entries.last, containsPair('owner', 'agent-a'));
        expect(entries.last, containsPair('action', 'update'));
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
  test('add_task writes a compilable task and refuses non-notes', () async {
    final vault = await Directory.systemTemp.createTemp('anthorum_mcp_task_');
    addTearDown(() => vault.delete(recursive: true));
    final settings = File('${vault.path}/.anthorum/settings.json');
    await settings.parent.create(recursive: true);
    await settings.writeAsString('{"version":5}');
    final note = File('${vault.path}/notes/a.typ');
    await note.parent.create(recursive: true);
    await File('../../typst/tylog/lib.typ').copy('${vault.path}/tylog.typ');
    const source =
        '#import "/tylog.typ" as tylog\n'
        '#show: tylog.note.with(id: "a", title: "A")\nExisting\n// tylog:auto-entities\n';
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
    Future<Map> call(int id, String target, String text) async {
      process.stdin.writeln(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': id,
          'method': 'tools/call',
          'params': {
            'name': 'add_task',
            'arguments': {'id': target, 'text': text},
          },
        }),
      );
      expect(await responses.moveNext(), true);
      return (jsonDecode(responses.current) as Map)['result'] as Map;
    }

    expect(
      (await call(1, 'a', r'Literal # [ ] \ " $'))['isError'],
      isNot(true),
    );
    final written = await note.readAsString();
    expect(
      written.indexOf('#tylog.task('),
      lessThan(written.indexOf('// tylog:auto-entities')),
    );
    final compile = await Process.run('typst', [
      'compile',
      '--root',
      vault.path,
      note.path,
      '${vault.path}/out.pdf',
    ]);
    expect(compile.exitCode, 0, reason: '${compile.stderr}');
    final ledger = File('${vault.path}/_system/decisions/mcp.jsonl');
    expect(
      const LineSplitter().convert(await ledger.readAsString()),
      hasLength(1),
    );
    await note.writeAsString('{"revision":{},"node":{}}');
    expect((await call(2, 'a', 'no'))['isError'], true);
    expect(await note.readAsString(), '{"revision":{},"node":{}}');
    expect(
      const LineSplitter().convert(await ledger.readAsString()),
      hasLength(1),
    );
    await process.stdin.close();
    expect(await process.exitCode, 0);
    await responses.cancel();
  });

  test('daily_append writes literal text and rejects non-notes', () async {
    final vault = await Directory.systemTemp.createTemp('anthorum_mcp_daily_');
    addTearDown(() => vault.delete(recursive: true));
    final settings = File('${vault.path}/.anthorum/settings.json');
    await settings.parent.create(recursive: true);
    await settings.writeAsString('{"version":5}');
    final note = File('${vault.path}/daily/2026/11/2026-11-05.typ');
    await note.parent.create(recursive: true);
    const source =
        '#let tylog = (note: (..args) => body => body)\n'
        '#show: tylog.note.with(id: "2026-11-05", title: "Day", kind: "daily", date: "2026-11-05")\n'
        'Existing\n\n// tylog:auto-entities\n';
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
    Future<Map> call(int id, String text) async {
      process.stdin.writeln(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': id,
          'method': 'tools/call',
          'params': {
            'name': 'daily_append',
            'arguments': {'date': '2026-11-05', 'text': text},
          },
        }),
      );
      expect(await responses.moveNext(), true);
      return (jsonDecode(responses.current) as Map)['result'] as Map;
    }

    expect((await call(1, r'Literal # [ ] \ " $'))['isError'], isNot(true));
    final written = await note.readAsString();
    expect(written, contains('Existing\n#text('));
    expect(
      written.indexOf('#text('),
      lessThan(written.indexOf('// tylog:auto-entities')),
    );
    final compile = await Process.run('typst', [
      'compile',
      '--root',
      vault.path,
      note.path,
      '${vault.path}/out.pdf',
    ]);
    expect(compile.exitCode, 0, reason: '${compile.stderr}');
    final ledger = File('${vault.path}/_system/decisions/mcp.jsonl');
    final lines = const LineSplitter().convert(await ledger.readAsString());
    expect(lines, hasLength(1));
    expect(
      jsonDecode(lines.single),
      containsPair('target', 'daily/2026/11/2026-11-05.typ'),
    );
    const bad = '{"revision":{},"node":{}}';
    await note.writeAsString(bad);
    expect((await call(2, 'no'))['isError'], true);
    expect(await note.readAsString(), bad);
    expect(
      const LineSplitter().convert(await ledger.readAsString()),
      hasLength(1),
    );
    await process.stdin.close();
    expect(await process.exitCode, 0);
    await responses.cancel();
  });

  group('save_conversation', () {
    late Directory vault;
    late Process process;
    late StreamIterator<String> responses;
    late String today;
    late String dailyPath;

    Future<Map> request(int id, String method, [Map? params]) async {
      process.stdin.writeln(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': id,
          'method': method,
          'params': ?params,
        }),
      );
      expect(await responses.moveNext(), true);
      return (jsonDecode(responses.current) as Map)['result'] as Map;
    }

    Future<Map> call(int id, Map<String, Object> arguments) => request(
      id,
      'tools/call',
      {'name': 'save_conversation', 'arguments': arguments},
    );

    setUp(() async {
      vault = await Directory.systemTemp.createTemp(
        'anthorum_mcp_conversation_',
      );
      final init = await Process.run(Platform.resolvedExecutable, [
        'run',
        'bin/anthorum.dart',
        'init',
        vault.path,
      ]);
      expect(init.exitCode, 0, reason: '${init.stderr}');
      final now = DateTime.now();
      final year = now.year.toString().padLeft(4, '0');
      final month = now.month.toString().padLeft(2, '0');
      final day = now.day.toString().padLeft(2, '0');
      today = '$year-$month-$day';
      dailyPath = 'daily/$year/$month/$today.typ';
      final daily = File('${vault.path}/$dailyPath');
      await daily.parent.create(recursive: true);
      await daily.writeAsString(
        '#import "/_system/tylog.typ" as tylog\n'
        '#show: tylog.note.with(id: "$today", title: "Today", kind: "daily", date: "$today")\n'
        'Existing\n\n// tylog:auto-entities\n',
      );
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
      await process.exitCode;
      await responses.cancel();
      await vault.delete(recursive: true);
    });

    test('tells every client to log its work', () async {
      final result = await request(9, 'initialize', {
        'protocolVersion': '2025-03-26',
      });
      final instructions = result['instructions'] as String;
      expect(instructions, contains('save_conversation'));
      for (final part in [
        'why',
        'decision',
        'pull request',
        'date',
        'project',
      ]) {
        expect(instructions, contains(part));
      }
      expect(instructions, contains('Never write personal or family names'));
    });

    test('is discoverable', () async {
      final result = await request(1, 'tools/list');
      expect(
        (result['tools'] as List).map((tool) => tool['name']),
        contains('save_conversation'),
      );
    });

    test('short_commands lists the extension commands', () async {
      Future<List> commands(int id) async {
        final result = await request(id, 'tools/call', {
          'name': 'short_commands',
          'arguments': <String, Object>{},
        });
        return jsonDecode((result['content'] as List).single['text'] as String)
            as List;
      }

      // OpenLabTwin is optional and starts off (EXT.3): no /loan yet.
      expect(
        (await commands(2)).map((r) => r['name']),
        isNot(contains('loan')),
      );
      await writeExtensionChoice(LocalVaultStorage(vault), 'olt', true);
      await LocalVaultStorage(
        vault,
      ).writeText(moduleRecordPath('my-portuguese'), '{}');
      final rows = await commands(3);
      expect(rows.first, {
        'name': 'loan',
        'help': 'Lend equipment: who, then the items',
        'writes': '/loan ',
        'example':
            '- 17:38 student Petya 20262033 /loan esp32, ultrasonic sensor',
        'extension': 'olt',
      });
      expect(rows.map((r) => r['name']), contains('pt-audio'));
    });

    test('saves dialog, avoids collisions, and saves summaries', () async {
      const code = '```bash\nssh user@example.com\n```';
      final args = <String, Object>{
        'title': 'SSH basics',
        'agent': 'Hermes',
        'model': 'example-model',
        'mode': 'dialog',
        'messages': [
          {'role': 'user', 'text': 'How do I connect?'},
          {'role': 'assistant', 'text': 'Use SSH:\n$code'},
        ],
        'tags': ['ssh'],
      };
      final daily = File('${vault.path}/$dailyPath');
      final originalDaily = await daily.readAsBytes();
      final result = await call(1, args);
      expect(result['isError'], isNot(true));
      final saved = jsonDecode(result['content'][0]['text'] as String) as Map;
      expect(saved['path'], 'notes/SSH basics.typ');
      expect(saved['id'], isA<String>());
      expect(saved['daily'], dailyPath);
      final note = File('${vault.path}/${saved['path']}');
      final source = await note.readAsString();
      final scanned = scanNote(saved['path'] as String, source);
      expect(scanned.id, saved['id']);
      expect(scanned.title, 'SSH basics');
      expect(scanned.kind, 'note');
      expect(scanned.tags, containsAll(['chat', 'ssh']));
      expect(scanned.date, today);
      expect(scanned.properties, containsPair('agent', 'Hermes'));
      expect(scanned.properties, containsPair('model', 'example-model'));
      expect(scanned.properties, containsPair('saved_as', 'dialog'));
      expect(source, contains('== You'));
      expect(source, contains('== Hermes'));
      expect(source, contains(code));
      final dailySource = await daily.readAsString();
      final reference = RegExp(
        '- [0-2][0-9]:[0-5][0-9] #tylog\\.ref-note\\("${RegExp.escape(saved['id'] as String)}"\\)\\[SSH basics\\]',
      ).firstMatch(dailySource);
      expect(reference, isNotNull);
      expect(dailySource.substring(reference!.end, reference.end + 1), '\n');
      expect(
        utf8.encode(
          dailySource.replaceRange(reference.start, reference.end + 1, ''),
        ),
        originalDaily,
      );
      expect(
        reference.start,
        lessThan(dailySource.indexOf('// tylog:auto-entities')),
      );
      for (final input in [note, daily]) {
        final compile = await Process.run('typst', [
          'compile',
          '--root',
          vault.path,
          input.path,
          '${vault.path}/out.pdf',
        ]);
        expect(compile.exitCode, 0, reason: '${compile.stderr}');
      }
      final secondResult = await call(2, args);
      expect(secondResult['isError'], isNot(true));
      final second =
          jsonDecode(secondResult['content'][0]['text'] as String) as Map;
      expect(second['path'], 'notes/SSH basics 2.typ');
      expect(second['id'], isA<String>());
      expect(second['id'], isNot(saved['id']));
      expect(await File('${vault.path}/${second['path']}').exists(), true);

      final summaryResult = await call(3, {
        'title': 'SSH summary',
        'agent': 'Hermes',
        'mode': 'summary',
        'summary': '**Key**: use SSH.',
      });
      expect(summaryResult['isError'], isNot(true));
      final summary =
          jsonDecode(summaryResult['content'][0]['text'] as String) as Map;
      final summarySource = await File(
        '${vault.path}/${summary['path']}',
      ).readAsString();
      expect(summarySource, isNot(contains('== You')));
      expect(summarySource, contains('*Key*'));
      expect(summarySource, isNot(contains('**Key**')));
      expect(
        scanNote(summary['path'] as String, summarySource).properties,
        containsPair('saved_as', 'summary'),
      );
    });

    test('saves to a given day and project', () async {
      final pastPath = 'daily/2026/01/2026-01-05.typ';
      final past = File('${vault.path}/$pastPath');
      await past.parent.create(recursive: true);
      await past.writeAsString(
        '#import "/_system/tylog.typ" as tylog\n'
        '#show: tylog.note.with(id: "2026-01-05", title: "Day", kind: "daily", date: "2026-01-05")\n'
        'Existing\n',
      );
      final result = await call(1, {
        'title': 'Work log',
        'agent': 'Claude Code',
        'mode': 'summary',
        'summary': 'Did the work.',
        'date': '2026-01-05',
        'project': 'proj-1',
      });
      expect(result['isError'], isNot(true));
      final saved = jsonDecode(result['content'][0]['text'] as String) as Map;
      expect(saved['daily'], pastPath);
      final scanned = scanNote(
        saved['path'] as String,
        await File('${vault.path}/${saved['path']}').readAsString(),
      );
      expect(scanned.date, '2026-01-05');
      expect(scanned.project, 'proj-1');
      expect(
        await past.readAsString(),
        contains('- #tylog.ref-note("${saved['id']}")[Work log]'),
      );
      final bad = await call(2, {
        'title': 'Bad day',
        'agent': 'Claude Code',
        'mode': 'summary',
        'summary': 'x',
        'date': '2026-02-30',
      });
      expect(bad['isError'], true);
    });

    test('keeps PR links and the transcript path (AMS.4)', () async {
      final result = await call(1, {
        'title': 'Linked work',
        'agent': 'Claude Code',
        'mode': 'summary',
        'summary': 'Did the work.',
        'prs': [
          'https://github.com/o/r/pull/7',
          'https://github.com/o/r/pull/7',
        ],
        'transcript': '/home/a/.claude/projects/x/s.jsonl',
      });
      expect(result['isError'], isNot(true));
      final saved = jsonDecode(result['content'][0]['text'] as String) as Map;
      final scanned = scanNote(
        saved['path'] as String,
        await File('${vault.path}/${saved['path']}').readAsString(),
      );
      expect(scanned.properties['prs'], ['https://github.com/o/r/pull/7']);
      expect(
        scanned.properties['transcript'],
        '/home/a/.claude/projects/x/s.jsonl',
      );
      for (final (id, extra) in [
        (2, <String, Object>{'prs': 'https://github.com/o/r/pull/7'}),
        (
          3,
          <String, Object>{
            'prs': ['javascript:alert(1)'],
          },
        ),
        (4, <String, Object>{'transcript': 'a\nb'}),
      ]) {
        final bad = await call(id, {
          'title': 'Bad links',
          'agent': 'Claude Code',
          'mode': 'summary',
          'summary': 'x',
          ...extra,
        });
        expect(bad['isError'], true, reason: '$extra');
      }
    });

    test('creates the daily page when it does not exist yet', () async {
      await File('${vault.path}/$dailyPath').delete();
      await Directory('${vault.path}/daily').delete(recursive: true);
      final result = await call(1, {
        'title': 'No daily',
        'agent': 'Hermes',
        'mode': 'summary',
        'summary': 'A summary.',
      });
      expect(result['isError'], isNot(true));
      final saved = jsonDecode(result['content'][0]['text'] as String) as Map;
      expect(saved['daily'], dailyPath);
      expect(saved['daily_created'], true);
      expect(await File('${vault.path}/${saved['path']}').exists(), true);
      final daily = File('${vault.path}/$dailyPath');
      final source = await daily.readAsString();
      // The app's own starter page, then the linked line.
      // The server is another process: a new vault is written with the new name.
      expect(
        source,
        startsWith(
          renameHelperCalls(
            emptyDailyTemplate(dailyPath)!,
            to: newHelperName,
          ).text,
        ),
      );
      expect(
        source,
        matches(
          RegExp(
            '- [0-2][0-9]:[0-5][0-9] #anthorum\\.ref-note\\("${RegExp.escape(saved['id'] as String)}"\\)\\[No daily\\]\\n\$',
          ),
        ),
      );
      final scanned = scanNote(dailyPath, source);
      expect(scanned.kind, 'daily');
      expect(scanned.id, today);
      final compile = await Process.run('typst', [
        'compile',
        '--root',
        vault.path,
        daily.path,
        '${vault.path}/out.pdf',
      ]);
      expect(compile.exitCode, 0, reason: '${compile.stderr}');

      // A second entry the same day goes into the page just created.
      final again = await call(2, {
        'title': 'Second',
        'agent': 'Hermes',
        'mode': 'summary',
        'summary': 'More.',
        'date': '2025-03-04',
      });
      expect(again['isError'], isNot(true));
      final past = File('${vault.path}/daily/2025/03/2025-03-04.typ');
      expect(await past.readAsString(), contains('- #anthorum.ref-note('));
      expect(await past.readAsString(), startsWith('#import'));
    });

    test('refuses a daily path that is not a folder', () async {
      await Directory('${vault.path}/daily').delete(recursive: true);
      await File('${vault.path}/daily').writeAsString('x');
      final result = await call(1, {
        'title': 'Blocked',
        'agent': 'Hermes',
        'mode': 'summary',
        'summary': 'A summary.',
      });
      expect(result['isError'], true);
      expect(await File('${vault.path}/notes/Blocked.typ').exists(), false);
    });

    test('rejects invalid arguments without creating files', () async {
      Future<Set<String>> files() async => vault
          .list(recursive: true)
          .where((entity) => entity is File)
          .map((entity) => entity.path)
          .toSet();
      final before = await files();
      final invalid = <Map<String, Object>>[
        {'agent': 'Hermes', 'mode': 'summary', 'summary': 'Text'},
        {'title': 'Bad mode', 'agent': 'Hermes', 'mode': 'x'},
        {'title': 'No messages', 'agent': 'Hermes', 'mode': 'dialog'},
        {
          'title': 'Bad role',
          'agent': 'Hermes',
          'mode': 'dialog',
          'messages': [
            {'role': 'system', 'text': 'Text'},
          ],
        },
      ];
      for (var i = 0; i < invalid.length; i++) {
        expect((await call(i + 1, invalid[i]))['isError'], true);
        expect(await files(), before);
      }
    });
  });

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
  test(
    'health_report returns the latest saved report without writing',
    () async {
      final vault = await Directory.systemTemp.createTemp(
        'anthorum_mcp_health_',
      );
      addTearDown(() => vault.delete(recursive: true));
      final settings = File('${vault.path}/.anthorum/settings.json');
      await settings.parent.create(recursive: true);
      await settings.writeAsString('{"version":5}');
      final process = await Process.start(Platform.resolvedExecutable, [
        'run',
        'bin/anthorum.dart',
        'mcp',
        vault.path,
      ]);
      final responses = StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      );
      addTearDown(() async {
        await responses.cancel();
      });
      Future<Map> call(int id) async {
        process.stdin.writeln(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': id,
            'method': 'tools/call',
            'params': {
              'name': 'health_report',
              'arguments': <String, Object>{},
            },
          }),
        );
        expect(await responses.moveNext(), true);
        return jsonDecode(responses.current) as Map;
      }

      expect((await call(1))['result']['isError'], true);
      final health = Directory('${vault.path}/_system/health');
      await health.create(recursive: true);
      await File(
        '${health.path}/2026-11-01.json',
      ).writeAsString('{"scanned":1}');
      await File(
        '${health.path}/2026-11-05.json',
      ).writeAsString('{"scanned":2}');
      await File('${health.path}/typst-cursor.json').writeAsString('{}');
      final result = (await call(2))['result'];
      expect(jsonDecode(result['content'][0]['text'] as String), {
        'scanned': 2,
      });
      await process.stdin.close();
      expect(await process.exitCode, 0);
      expect(
        await File('${health.path}/2026-11-05.json').readAsString(),
        '{"scanned":2}',
      );
    },
  );

  test('health_report can generate a fresh report', () async {
    final vault = await Directory.systemTemp.createTemp(
      'anthorum_mcp_refresh_',
    );
    addTearDown(() => vault.delete(recursive: true));
    final settings = File('${vault.path}/.anthorum/settings.json');
    await settings.parent.create(recursive: true);
    await settings.writeAsString('{"version":5}');
    final note = File('${vault.path}/notes/broken.typ');
    await note.parent.create(recursive: true);
    await note.writeAsString('missing header');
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
        'params': {
          'name': 'health_report',
          'arguments': {'refresh': true},
        },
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
    final report = jsonDecode(result['content'][0]['text'] as String) as Map;
    expect(report['scanned'], 1);
    expect(
      report['issues'],
      contains(
        predicate(
          (issue) =>
              issue is Map &&
              issue['path'] == 'notes/broken.typ' &&
              issue['code'] == 'missing-note-header',
        ),
      ),
    );
    expect(
      await File(
        '${vault.path}/_system/health/${report['date']}.json',
      ).exists(),
      true,
    );
  });

  test('MCP clients discover, search, and retrieve notes over stdio', () async {
    final vault = await Directory.systemTemp.createTemp('anthorum_mcp_');
    addTearDown(() => vault.delete(recursive: true));
    final settings = File('${vault.path}/.anthorum/settings.json');
    await settings.parent.create(recursive: true);
    await settings.writeAsString('{"version":5}');
    final note = File('${vault.path}/notes/a.typ');
    await note.parent.create(recursive: true);
    const source =
        '#show: tylog.note.with(id: "a", title: "Apple")\n= Apple\nOrchard\n';
    await note.writeAsString(source);
    final linked = File('${vault.path}/notes/b.typ');
    await linked.writeAsString(
      '#show: tylog.note.with(id: "b", title: "Bee")\n#tylog.ref-note("a")[Apple]\n#tylog.task(id: "t1", text: "Call", status: "todo")\n',
    );
    final process = await Process.start(Platform.resolvedExecutable, [
      'run',
      'bin/anthorum.dart',
      'mcp',
      vault.path,
    ]);
    final rows = <Map>[];
    final done = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .forEach((line) => rows.add(jsonDecode(line) as Map));
    void send(Object data) => process.stdin.writeln(jsonEncode(data));
    send({
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'initialize',
      'params': {
        'protocolVersion': '2024-11-05',
        'capabilities': {},
        'clientInfo': {'name': 'test', 'version': '1'},
      },
    });
    send({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
    send({'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'});
    send({
      'jsonrpc': '2.0',
      'id': 3,
      'method': 'tools/call',
      'params': {
        'name': 'search',
        'arguments': {'query': 'orchard'},
      },
    });
    send({
      'jsonrpc': '2.0',
      'id': 4,
      'method': 'tools/call',
      'params': {
        'name': 'get_note',
        'arguments': {'id': 'a'},
      },
    });
    send({
      'jsonrpc': '2.0',
      'id': 5,
      'method': 'tools/call',
      'params': {
        'name': 'get_note',
        'arguments': {'id': '../.anthorum/settings.json'},
      },
    });
    for (final call in [
      {
        'id': 6,
        'name': 'backlinks',
        'arguments': {'id': 'a'},
      },
      {'id': 7, 'name': 'list_tasks', 'arguments': <String, Object>{}},
      {
        'id': 8,
        'name': 'backlinks',
        'arguments': {'id': 'missing'},
      },
    ]) {
      send({
        'jsonrpc': '2.0',
        'id': call['id'],
        'method': 'tools/call',
        'params': {'name': call['name'], 'arguments': call['arguments']},
      });
    }
    await process.stdin.close();
    expect(await process.exitCode, 0);
    await done;
    expect(rows.map((r) => r['id']), [1, 2, 3, 4, 5, 6, 7, 8]);
    expect(rows[0]['result']['protocolVersion'], '2024-11-05');
    expect(
      (rows[1]['result']['tools'] as List).map((t) => t['name']),
      containsAll([
        'search',
        'get_note',
        'backlinks',
        'list_tasks',
        'health_report',
        'incoming_list',
        'daily_append',
        'add_task',
        'propose_mention',
      ]),
    );
    expect(rows[2]['result']['content'][0]['text'], contains('Apple'));
    expect(rows[3]['result']['content'][0]['text'], source);
    expect(rows[4]['result']['isError'], true);
    final backlinks =
        jsonDecode(rows[5]['result']['content'][0]['text'] as String) as List;
    expect(backlinks.single['id'], 'b');
    expect(backlinks.single['path'], 'notes/b.typ');
    final tasks =
        jsonDecode(rows[6]['result']['content'][0]['text'] as String) as List;
    expect(tasks.single['id'], 't1');
    expect(tasks.single['text'], 'Call');
    expect(rows[7]['result']['isError'], true);
    expect(await note.readAsString(), source);
  });

  test('MCP 2026-07-28: discover, versions in _meta, pages', () async {
    final vault = await Directory.systemTemp.createTemp('anthorum_mcp_modern_');
    addTearDown(() => vault.delete(recursive: true));
    final settings = File('${vault.path}/.anthorum/settings.json');
    await settings.parent.create(recursive: true);
    await settings.writeAsString('{"version":5}');
    await Directory('${vault.path}/notes').create();
    await File(
      '${vault.path}/notes/a.typ',
    ).writeAsString('#show: tylog.note.with(id: "a", title: "Apple")\n');
    for (var i = 0; i < 30; i++) {
      await File('${vault.path}/notes/n$i.typ').writeAsString(
        '#show: tylog.note.with(id: "n$i", title: "N$i")\n'
        '#tylog.ref-note("a")[Apple] orchard\n'
        '#tylog.task(id: "t$i", text: "Task $i", status: "${i.isEven ? 'todo' : 'done'}")\n',
      );
    }
    final longLines = List.generate(2000, (i) => 'line $i of a long note');
    final longSource =
        '#show: tylog.note.with(id: "long", title: "Long")\n'
        '${longLines.join('\n')}\n';
    await File('${vault.path}/notes/long.typ').writeAsString(longSource);
    final process = await Process.start(Platform.resolvedExecutable, [
      'run',
      'bin/anthorum.dart',
      'mcp',
      vault.path,
    ]);
    final responses = StreamIterator(
      process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    var id = 0;
    const meta = {
      'io.modelcontextprotocol/protocolVersion': '2026-07-28',
      'io.modelcontextprotocol/clientCapabilities': <String, Object>{},
    };
    Future<Map> send(String method, Map<String, Object?> params) async {
      process.stdin.writeln(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': ++id,
          'method': method,
          'params': params,
        }),
      );
      expect(await responses.moveNext(), true);
      return jsonDecode(responses.current) as Map;
    }

    Future<List> texts(String name, Map<String, Object> arguments) async {
      final row = await send('tools/call', {
        '_meta': meta,
        'name': name,
        'arguments': arguments,
      });
      expect(row['result']['resultType'], 'complete');
      return [for (final block in row['result']['content']) block['text']];
    }

    String cursorOf(String text) =>
        RegExp(r'cursor "([^"]+)"').firstMatch(text)!.group(1)!;

    final discover = (await send('server/discover', {'_meta': meta}))['result'];
    expect(discover['supportedVersions'], [
      '2026-07-28',
      '2025-11-25',
      '2025-06-18',
      '2025-03-26',
      '2024-11-05',
    ]);
    expect(discover['capabilities'], {'tools': {}});
    expect(discover['instructions'], contains('save_conversation'));
    expect(discover['instructions'], contains('recall'));
    expect(discover['resultType'], 'complete');
    expect(
      discover['_meta']['io.modelcontextprotocol/serverInfo']['name'],
      'anthorum',
    );
    expect(discover['cacheScope'], 'private');

    final list = (await send('tools/list', {'_meta': meta}))['result'];
    expect((list['tools'] as List).length, greaterThan(10));
    expect(list['ttlMs'], isA<int>());
    expect(list['resultType'], 'complete');

    final old = await send('tools/list', {
      '_meta': {
        ...meta,
        'io.modelcontextprotocol/protocolVersion': '2099-01-01',
      },
    });
    expect(old['error']['code'], -32022);
    expect(old['error']['data']['requested'], '2099-01-01');
    expect(old['error']['data']['supported'], contains('2025-11-25'));
    final noCapabilities = await send('tools/list', {
      '_meta': {'io.modelcontextprotocol/protocolVersion': '2026-07-28'},
    });
    expect(noCapabilities['error']['code'], -32602);

    // Lists: 25 a page, then the rest with the cursor.
    final first = await texts('backlinks', {'id': 'a'});
    expect(first, hasLength(2));
    expect(jsonDecode(first[0] as String), hasLength(25));
    expect(first[1], startsWith('Showing 1-25 of 30.'));
    final second = await texts('backlinks', {
      'id': 'a',
      'cursor': cursorOf(first[1] as String),
    });
    expect(second, hasLength(1));
    expect(jsonDecode(second[0] as String), hasLength(5));
    final search = await texts('search', {'query': 'orchard', 'limit': 100});
    expect(search, hasLength(1));
    expect(jsonDecode(search[0] as String), hasLength(30));
    final todo = await texts('list_tasks', {'status': 'todo'});
    final tasks = jsonDecode(todo[0] as String) as List;
    expect(tasks, hasLength(15));
    expect(tasks.every((t) => t['status'] == 'todo'), true);
    expect((tasks.first as Map).values.any((v) => v == null), false);
    final bad = await send('tools/call', {
      '_meta': meta,
      'name': 'search',
      'arguments': {'query': 'orchard', 'cursor': 'not a cursor'},
    });
    expect(bad['result']['isError'], true);

    // Notes: 8000 characters a page, cut at a line end; pages join up.
    var page = await texts('get_note', {'id': 'long'});
    final pages = <String>[page[0] as String];
    while (page.length == 2) {
      expect(page[1], startsWith('Note continues: characters'));
      page = await texts('get_note', {
        'id': 'long',
        'cursor': cursorOf(page[1] as String),
      });
      pages.add(page[0] as String);
    }
    expect(pages.length, greaterThan(2));
    expect(pages.first.length, lessThanOrEqualTo(8000));
    expect(pages.first, endsWith('\n'));
    expect(pages.join(), longSource);

    // Older clients still get the handshake and the same instructions.
    final legacy = (await send('initialize', {
      'protocolVersion': '2025-11-25',
      'capabilities': {},
    }))['result'];
    expect(legacy['protocolVersion'], '2025-11-25');
    expect(legacy['instructions'], discover['instructions']);
    expect(legacy.containsKey('resultType'), false);
    await process.stdin.close();
    expect(await process.exitCode, 0);
    await responses.cancel();

    // The same tools without a server, for the tylog agent skill.
    final call = await Process.run(Platform.resolvedExecutable, [
      'run',
      'bin/anthorum.dart',
      'call',
      vault.path,
      'search',
      '{"query":"orchard","limit":2}',
    ]);
    expect(call.exitCode, 0, reason: '${call.stderr}');
    final lines = const LineSplitter().convert(call.stdout as String);
    expect(jsonDecode(lines.first), hasLength(2));
    expect(lines.last, startsWith('Showing 1-2 of 30.'));
    final listed = await Process.run(Platform.resolvedExecutable, [
      'run',
      'bin/anthorum.dart',
      'call',
      vault.path,
    ]);
    expect(listed.stdout, contains('save_conversation('));
    final missing = await Process.run(Platform.resolvedExecutable, [
      'run',
      'bin/anthorum.dart',
      'call',
      vault.path,
      'get_note',
      '{"id":"nope"}',
    ]);
    expect(missing.exitCode, 1);
    expect(missing.stderr, contains('Note not found'));
  });
}
