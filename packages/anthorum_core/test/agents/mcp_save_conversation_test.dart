import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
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
}
