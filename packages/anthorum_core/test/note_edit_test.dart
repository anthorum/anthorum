import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  group('replaceNoteSection', () {
    const source =
        '#show: tylog.note.with(id: "a", title: "A")\n'
        '= A\n\nIntro\n\n'
        '== Plan\n\nOld plan\n\n=== Detail\n\nOld detail\n\n'
        '== Notes\n\nKeep me\n\n'
        '// tylog:auto-entities\n== Plan\n';

    test('replaces a section and its subsections only', () {
      final updated = replaceNoteSection(source, 'plan', 'New plan');
      expect(
        updated,
        '#show: tylog.note.with(id: "a", title: "A")\n'
        '= A\n\nIntro\n\n'
        '== Plan\n\nNew plan\n\n'
        '== Notes\n\nKeep me\n\n'
        '// tylog:auto-entities\n== Plan\n',
      );
    });

    test('replaces the last section up to the generated block', () {
      final updated = replaceNoteSection(source, 'Notes', 'Fresh');
      expect(updated, contains('== Notes\n\nFresh\n\n// tylog:auto-entities'));
      expect(updated, contains('Old plan'));
    });

    test('adds a missing section above the generated block', () {
      final updated = replaceNoteSection(source, 'Log', 'First');
      expect(
        updated,
        contains('Keep me\n\n== Log\n\nFirst\n\n// tylog:auto-entities'),
      );
    });

    test('ignores headings in raw blocks', () {
      const raw = '= A\n```\n== Plan\n```\n== Plan\nx\n';
      expect(
        replaceNoteSection(raw, 'Plan', 'y'),
        '= A\n```\n== Plan\n```\n== Plan\n\ny\n',
      );
      expect(noteSectionLevel(raw, 'plan'), 2);
      expect(noteSectionLevel(raw, 'nope'), isNull);
    });
  });

  group('edit_note over MCP', () {
    late Directory vault;
    late Process process;
    late StreamIterator<String> responses;
    late File note;
    var requestId = 0;

    Future<Map> call(Map<String, Object> arguments) async {
      process.stdin.writeln(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': ++requestId,
          'method': 'tools/call',
          'params': {'name': 'edit_note', 'arguments': arguments},
        }),
      );
      expect(await responses.moveNext(), true);
      return (jsonDecode(responses.current) as Map)['result'] as Map;
    }

    setUp(() async {
      vault = await Directory.systemTemp.createTemp('anthorum_mcp_edit_');
      final init = await Process.run(Platform.resolvedExecutable, [
        'run',
        'bin/anthorum.dart',
        'init',
        vault.path,
      ]);
      expect(init.exitCode, 0, reason: '${init.stderr}');
      note = File('${vault.path}/notes/Plan.typ');
      await note.parent.create(recursive: true);
      await note.writeAsString(
        '${starterNoteSource(id: 'plan-1', title: 'Plan')}'
        '== Status\n\nOld status\n\n// tylog:auto-entities\n',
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

    test('replaces a section, appends, compiles and logs decisions', () async {
      final replaced = await call({
        'id': 'plan-1',
        'mode': 'replace_section',
        'heading': 'Status',
        'text': '**Done**: shipped\n\n# Next\n\nTests',
      });
      expect(replaced['isError'], isNot(true));
      final appended = await call({
        'id': 'plan-1',
        'mode': 'append',
        'text': 'A closing line',
      });
      expect(appended['isError'], isNot(true));
      final source = await note.readAsString();
      expect(source, isNot(contains('Old status')));
      expect(source, contains('== Status\n\n*Done*: shipped\n\n=== Next'));
      expect(source, contains('A closing line\n\n// tylog:auto-entities'));
      final scanned = scanNote('notes/Plan.typ', source);
      expect(scanned.id, 'plan-1');
      expect(scanned.title, 'Plan');
      final compile = await Process.run('typst', [
        'compile',
        '--root',
        vault.path,
        note.path,
        '${vault.path}/out.pdf',
      ]);
      expect(compile.exitCode, 0, reason: '${compile.stderr}');
      final ledger = await File(
        '${vault.path}/_system/decisions/mcp.jsonl',
      ).readAsString();
      expect(ledger, contains('replaced-section'));
      expect(ledger, contains('appended-to-note'));
    });

    test('refuses bad arguments and unknown notes without writing', () async {
      final before = await note.readAsString();
      for (final args in <Map<String, Object>>[
        {'id': 'plan-1', 'mode': 'replace_section', 'text': 'x'},
        {'id': 'plan-1', 'mode': 'append', 'text': '  '},
        {'id': 'plan-1', 'mode': 'rewrite', 'text': 'x'},
        {'id': 'missing', 'mode': 'append', 'text': 'x'},
      ]) {
        expect((await call(args))['isError'], true, reason: '$args');
      }
      expect(await note.readAsString(), before);
    });
  });
}
