import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

void main() {
  test('reports suspicious notes and markers without changing notes', () async {
    final vault = await Directory.systemTemp.createTemp('anthorum_health_');
    addTearDown(() => vault.delete(recursive: true));
    final settings = File('${vault.path}/.anthorum/settings.json');
    await settings.parent.create(recursive: true);
    await settings.writeAsString('{"version":5}');
    final notes = Directory('${vault.path}/notes');
    await notes.create();
    const good =
        '#show: tylog.note.with(id: "a", title: "A")\n= A\n// tylog:auto-entities\n';
    await File('${notes.path}/a.typ').writeAsString(good);
    await File('${notes.path}/bad.typ').writeAsString('{"revision": 1}');
    await File('${notes.path}/empty.typ').writeAsString('');
    // W71.6: thesis chapters carry only an inline metadata header (no import).
    await File('${notes.path}/chapter.typ').writeAsString(
      '#metadata((id: "thesis-ch01-x", title: "X", kind: "chapter")) <tylog-note>\n= X\n',
    );
    final result = await Process.run(Platform.resolvedExecutable, [
      'run',
      'bin/anthorum.dart',
      'vault-health',
      vault.path,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final files = await Directory(
      '${vault.path}/_system/health',
    ).list().toList();
    final reports = files.where(
      (file) => RegExp(r'\d{4}-\d{2}-\d{2}\.json$').hasMatch(file.path),
    );
    expect(reports, hasLength(1));
    final report =
        jsonDecode(await File(reports.single.path).readAsString()) as Map;
    final issues = (report['issues'] as List).cast<Map>();
    expect(
      issues,
      containsAll([
        {'path': 'notes/a.typ', 'code': 'auto-entities'},
        {'path': 'notes/bad.typ', 'code': 'missing-note-header'},
        {'path': 'notes/empty.typ', 'code': 'missing-note-header'},
      ]),
    );
    expect(
      issues.where((issue) => issue['path'] == 'notes/chapter.typ'),
      isEmpty,
    );
    expect(await File('${notes.path}/a.typ').readAsString(), good);
    expect(
      await File('${notes.path}/bad.typ').readAsString(),
      '{"revision": 1}',
    );
  });

  test('flags plaintext credentials without including their text', () async {
    final vault = await Directory.systemTemp.createTemp(
      'anthorum_health_secret_',
    );
    addTearDown(() => vault.delete(recursive: true));
    File('${vault.path}/.anthorum/settings.json')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{"version":5}');
    final notes = Directory('${vault.path}/notes')..createSync();
    File('${notes.path}/secret.typ').writeAsStringSync(
      '#show: tylog.note.with(id: "secret", title: "Secret")\n'
      '\n'
      'pswrd:: abc123\n'
      'Remember to request a password reset.\n',
    );
    final result = await Process.run(Platform.resolvedExecutable, [
      'run',
      'bin/anthorum.dart',
      'vault-health',
      vault.path,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final report = await Directory('${vault.path}/_system/health')
        .listSync()
        .whereType<File>()
        .singleWhere(
          (file) => RegExp(r'\d{4}-\d{2}-\d{2}\.json$').hasMatch(file.path),
        )
        .readAsString();
    final issues = ((jsonDecode(report) as Map)['issues'] as List).cast<Map>();
    final secret = issues.singleWhere(
      (issue) => issue['code'] == 'plaintext-secret',
    );
    expect(secret, {
      'path': 'notes/secret.typ',
      'code': 'plaintext-secret',
      'line': 3,
      'message': 'Looks like a password is written in this page',
    });
    expect(report, isNot(contains('abc123')));
    expect(
      issues.where((issue) => issue['code'] == 'plaintext-secret'),
      hasLength(1),
    );
  });

  test('reports auto-entities only on standalone non-list lines', () async {
    final vault = await Directory.systemTemp.createTemp(
      'anthorum_health_marker_',
    );
    addTearDown(() => vault.delete(recursive: true));
    final settings = File('${vault.path}/.anthorum/settings.json');
    await settings.parent.create(recursive: true);
    await settings.writeAsString('{"version":5}');
    final notes = Directory('${vault.path}/screenshots');
    await notes.create();
    await File('${notes.path}/ocr.typ').writeAsString('''
#show: tylog.note.with(id: "ocr", title: "OCR")
= OCR
Screenshot text: // tylog:auto-entities
- // tylog:auto-entities
1. // tylog:auto-entities
''');
    await File('${notes.path}/marker.typ').writeAsString('''
#show: tylog.note.with(id: "marker", title: "Marker")
= Marker
  // tylog:auto-entities
''');

    final result = await Process.run(Platform.resolvedExecutable, [
      'run',
      'bin/anthorum.dart',
      'vault-health',
      vault.path,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final date = DateTime.now();
    final report = File(
      '${vault.path}/_system/health/${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}.json',
    );
    final data = jsonDecode(await report.readAsString()) as Map;
    final issues = (data['issues'] as List).cast<Map>();
    expect(
      issues.any(
        (issue) =>
            issue['path'] == 'screenshots/marker.typ' &&
            issue['code'] == 'auto-entities',
      ),
      isTrue,
    );

    final content = await File('${notes.path}/ocr.typ').readAsString();
    await File(
      '${notes.path}/ocr.typ',
    ).writeAsString('$content\n// tylog:auto-entities\n');
    final second = await Process.run(Platform.resolvedExecutable, [
      'run',
      'bin/anthorum.dart',
      'vault-health',
      vault.path,
    ]);
    expect(second.exitCode, 0, reason: '${second.stderr}');
    final updated = jsonDecode(await report.readAsString()) as Map;
    expect(
      (updated['issues'] as List)
          .where((issue) => issue['code'] == 'auto-entities')
          .length,
      2,
    );
  });

  test('compiles a bounded batch and resumes at the next note', () async {
    final vault = await Directory.systemTemp.createTemp(
      'anthorum_health_batch_',
    );
    addTearDown(() => vault.delete(recursive: true));
    final settings = File('${vault.path}/.anthorum/settings.json');
    await settings.parent.create(recursive: true);
    await settings.writeAsString('{"version":5}');
    final notes = Directory('${vault.path}/notes');
    await notes.create();
    for (var i = 0; i < 21; i++) {
      final name = 'note_${i.toString().padLeft(2, '0')}.typ';
      await File('${notes.path}/$name').writeAsString(
        '#show: tylog.note.with(id: "$i", title: "$name")\n= $name\n',
      );
    }
    final bin = Directory('${vault.path}/fake-bin');
    await bin.create();
    final typst = File('${bin.path}/typst');
    await typst.writeAsString(r'''#!/bin/sh
for arg in "$@"; do
  case "$arg" in
    */note_20.typ) exit 1 ;;
  esac
done
exit 0
''');
    await Process.run('chmod', ['+x', typst.path]);

    Future<Map> runReport() async {
      final result = await Process.run(
        Platform.resolvedExecutable,
        ['run', 'bin/anthorum.dart', 'vault-health', vault.path],
        environment: {
          ...Platform.environment,
          'PATH': '${bin.path}:${Platform.environment['PATH'] ?? ''}',
        },
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
      final report = File(
        '${vault.path}/_system/health/${DateTime.now().year.toString().padLeft(4, '0')}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}.json',
      );
      return jsonDecode(await report.readAsString()) as Map;
    }

    final first = await runReport();
    expect(first['typstCompile']['checked'], 20);
    expect(
      first['issues'],
      isNot(
        contains({'path': 'notes/note_20.typ', 'code': 'typst-compile-error'}),
      ),
    );
    final second = await runReport();
    expect(second['typstCompile']['checked'], 1);
    expect(second['typstCompile']['recent'], 0);
    expect(
      second['issues'],
      contains(
        predicate<Map>(
          (issue) =>
              issue['path'] == 'notes/note_20.typ' &&
              issue['code'] == 'typst-compile-error',
        ),
      ),
    );
    // A page changed after the last run is compiled on the next one, even
    // when the rotating batch is elsewhere.
    final changed = File('${vault.path}/notes/note_05.typ');
    await changed.setLastModified(
      DateTime.now().add(const Duration(minutes: 1)),
    );
    final third = await runReport();
    expect(third['typstCompile']['recent'], 1);
  });

  test('reports daily formatting mistakes with a fix', () async {
    final vault = await Directory.systemTemp.createTemp('anthorum_health_fmt_');
    addTearDown(() => vault.delete(recursive: true));
    File('${vault.path}/.anthorum/settings.json')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{"version":5}');
    final day = File('${vault.path}/daily/2026/11/2026-11-28.typ')
      ..createSync(recursive: true);
    const source =
        '#show: tylog.note.with(id: "2026-11-28", title: "2026-11-28")\n'
        '## Plan\n'
        '- DONE call\n';
    day.writeAsStringSync(source);
    // Notes outside daily/ are not format-checked.
    File('${vault.path}/notes/n.typ')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        '#show: tylog.note.with(id: "n", title: "N")\n## Heading\n',
      );
    final result = await Process.run(Platform.resolvedExecutable, [
      'run',
      'bin/anthorum.dart',
      'vault-health',
      vault.path,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final report =
        jsonDecode(
              await Directory('${vault.path}/_system/health')
                  .listSync()
                  .whereType<File>()
                  .singleWhere(
                    (f) =>
                        f.path.endsWith('.json') && !f.path.contains('cursor'),
                  )
                  .readAsString(),
            )
            as Map;
    final issues = (report['issues'] as List).cast<Map>();
    expect(
      issues.where(
        (i) => i['path'] == 'notes/n.typ' && i['code'] == 'markdown-heading',
      ),
      isEmpty,
    );
    final heading = issues.singleWhere((i) => i['code'] == 'markdown-heading');
    expect(heading, {
      'path': 'daily/2026/11/2026-11-28.typ',
      'code': 'markdown-heading',
      'line': 2,
      'original': '## Plan',
      'fix': '== Plan',
      'message': 'A Markdown heading; Typst headings start with =',
    });
    final task = issues.singleWhere((i) => i['code'] == 'markdown-task');
    expect(task['fix'], contains('id: "2026-11-28-l3"'));
    expect(day.readAsStringSync(), source, reason: 'health never edits notes');
  });

  test('lists notes that share an id (GF.3c)', () async {
    final vault = await Directory.systemTemp.createTemp('anthorum_health_');
    addTearDown(() => vault.delete(recursive: true));
    final settings = File('${vault.path}/.anthorum/settings.json');
    await settings.parent.create(recursive: true);
    await settings.writeAsString('{"version":5}');
    const note = '#show: tylog.note.with(id: "x", title: "X")\n= X\n';
    await Directory('${vault.path}/notes').create();
    await File('${vault.path}/notes/x.typ').writeAsString(note);
    await File('${vault.path}/notes/x copy.typ').writeAsString(note);
    // A group keep-both copy keeps its id, so the clash stays to report.
    final conflicts = File('${vault.path}/_system/group/conflicts.json');
    await conflicts.parent.create(recursive: true);
    await conflicts.writeAsString(
      jsonEncode({
        'notes/x copy.typ': {'of': 'notes/x.typ', 'from': 'ana'},
      }),
    );
    await VaultMaintenance(
      LocalVaultStorage(vault),
      publishDonor: false,
    ).buildIndex();
    final result = await Process.run(Platform.resolvedExecutable, [
      'run',
      'bin/anthorum.dart',
      'vault-health',
      vault.path,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final report = await Directory('${vault.path}/_system/health')
        .list()
        .firstWhere(
          // Not typst-cursor.json, which sits in the same folder when Typst runs.
          (f) => RegExp(r'\d{4}-\d{2}-\d{2}\.json$').hasMatch(f.path),
        );
    final issues =
        ((jsonDecode(await File(report.path).readAsString()) as Map)['issues']
                as List)
            .cast<Map>()
            .where((i) => i['code'] == 'duplicate-note-id');
    expect(issues.map((i) => i['path']), ['notes/x copy.typ', 'notes/x.typ']);
    expect(issues.first['message'], 'Shares the id x with notes/x.typ');
  });
}
