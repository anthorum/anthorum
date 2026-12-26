// Several writers of one decision in the same second all keep their record.
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/src/fact_write.dart';
import 'package:test/test.dart';

import 'cli_runner.dart';

void main() {
  late CliRunner cli;
  late Directory root;

  setUpAll(() async => cli = await CliRunner.build());
  tearDownAll(() => cli.dispose());

  setUp(() async {
    root = await Directory.systemTemp.createTemp('anthorum_facts_');
    addTearDown(() => root.delete(recursive: true));
    await Directory('${root.path}/.anthorum').create();
    await Directory('${root.path}/notes').create();
    await File(
      '${root.path}/.anthorum/settings.json',
    ).writeAsString('{"version":5}');
  });

  Future<List<AgentFact>> facts() => readFactRecords(LocalVaultStorage(root));

  test('parallel processes each keep their record and its state', () async {
    final runs = await Future.wait([
      for (var i = 0; i < 40; i++)
        cli(['facts', root.path, 'add', 'Same statement', '--reason', 'R$i']),
    ]);
    for (final run in runs) {
      expect(run.exitCode, 0, reason: '${run.stderr}');
    }
    final written = await facts();
    expect(
      {for (final f in written) f.reason},
      {for (var i = 0; i < 40; i++) 'R$i'},
    );
    final decisions = await readFactDecisions(LocalVaultStorage(root));
    expect({for (final f in written) factStatus(f, decisions)}, {'accepted'});
  });

  test('parallel work logs each keep their line on the day page', () async {
    final day = File('${root.path}/daily/2026/12/2026-12-20.typ');
    await day.create(recursive: true);
    await day.writeAsString(
      '#show: tylog.note.with(id: "2026-12-20", title: "2026-12-20", '
      'kind: "daily")\nMorning.\n',
    );
    final runs = await Future.wait([
      for (var i = 0; i < 8; i++)
        cli([
          'call',
          root.path,
          'save_conversation',
          '{"title":"Run $i","agent":"made","mode":"summary",'
              '"summary":"Text $i","date":"2026-12-20"}',
        ]),
    ]);
    for (final run in runs) {
      expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
    }
    final text = await day.readAsString();
    for (var i = 0; i < 8; i++) {
      expect('[Run $i]'.allMatches(text), hasLength(1), reason: text);
    }
  });

  // `facts propose` is the shell door of the MCP server's `remember`.
  test('parallel proposals each keep their record and log row', () async {
    await File('${root.path}/notes/plan.typ').writeAsString(
      '#show: tylog.note.with(id: "plan", title: "Plan", kind: "note")\n'
      'One paragraph.\n',
    );
    final runs = await Future.wait([
      for (var i = 0; i < 12; i++)
        cli([
          'facts',
          root.path,
          'propose',
          // Longer than a file name takes: all ask for the same one.
          'The garden plan of the school stays as it is until the spring, case $i',
          '--reason',
          'R$i',
          '--cite',
          'note:plan',
          '--source',
          'test',
        ]),
    ]);
    for (final run in runs) {
      expect(run.exitCode, 0, reason: '${run.stderr}');
    }
    expect(
      {for (final f in await facts()) f.reason},
      {for (var i = 0; i < 12; i++) 'R$i'},
    );
  });

  test('parallel calls in one process each keep their record', () async {
    final ids = await Future.wait([
      for (var i = 0; i < 40; i++)
        writeFactRecord(
          root,
          statement: 'Same statement',
          reason: 'R$i',
          agent: 'helper',
        ),
    ]);
    expect(ids.toSet(), hasLength(40));
    expect(
      {for (final f in await facts()) f.reason},
      {for (var i = 0; i < 40; i++) 'R$i'},
    );
  });
}
