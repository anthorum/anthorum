import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/src/heal_report.dart';
import 'package:test/test.dart';

import '../support/cli.dart';

/// `anthorum vault-health` is one look of the repair engine (SIM.2): what it
/// finds are repairs and cards, and no page changes.
void main() {
  late Directory vault;
  late LocalVaultStorage storage;
  Future<void> write(String path, String text) async {
    final file = File('${vault.path}/$path');
    await file.parent.create(recursive: true);
    await file.writeAsString(text);
  }

  setUp(() async {
    vault = await Directory.systemTemp.createTemp('anthorum_health_');
    storage = LocalVaultStorage(vault);
    await write('.anthorum/settings.json', '{"version":5}');
  });
  tearDown(() => vault.delete(recursive: true));

  Future<void> buildIndex() =>
      VaultMaintenance(storage, publishDonor: false).buildIndex();

  String header(String id) =>
      '#metadata((id: "$id", title: "$id")) <tylog-note>\n';

  Future<List<Map>> look() async =>
      ((await healReport(vault))['issues'] as List).cast<Map>();

  Future<List<HealRecord>> cards() async => openPageCards(
    storage,
    await loadHealLedger(storage),
    now: DateTime.now(),
    device: 'phone',
  );

  test('the command makes cards, changes no page and writes no report', () async {
    final good = '${header('a')}= A\n// tylog:auto-entities\n';
    await write('notes/a.typ', good);
    await write('notes/bad.typ', '{"revision": 1}');
    await write('notes/empty.typ', '');
    // W71.6: thesis chapters carry only an inline metadata header (no import).
    await write(
      'notes/chapter.typ',
      '#metadata((id: "thesis-ch01-x", title: "X", kind: "chapter")) <tylog-note>\n= X\n',
    );
    // A report that 0.51.0 left behind stays as it is.
    await write('_system/health/2026-12-20.json', '{"issues":[]}');
    final result = await Process.run(Platform.resolvedExecutable, [
      cliFile,
      'vault-health',
      vault.path,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final lines = '${result.stdout}'.trim().split('\n');
    expect(
      lines.first,
      'Scanned 4 notes; 0 automatic repairs wait for `heal --apply`, 3 cards',
    );
    expect(lines, contains(startsWith('links and formatting not checked: ')));
    expect(
      lines,
      containsAll([
        'auto-entities: notes/a.typ',
        'missing-note-header: notes/bad.typ',
        'missing-note-header: notes/empty.typ',
      ]),
    );
    expect(await cards(), hasLength(3));
    expect(await storage.readText('notes/a.typ'), good);
    expect(await storage.readText('notes/bad.typ'), '{"revision": 1}');
    expect(
      [for (final f in await storage.list(path: '_system/health')) f.path],
      ['_system/health/2026-12-20.json'],
    );
    expect(
      await storage.readText('_system/health/2026-12-20.json'),
      '{"issues":[]}',
    );
  });

  test('a written password is one card that never holds its text', () async {
    await write(
      'notes/secret.typ',
      '${header('secret')}\n'
          'pswrd:: abc123\n'
          'Remember to request a password reset.\n'
          'Пароль: abc123\n'
          'Попросить новый пароль завтра.\n',
    );
    // Nothing repairs this folder, but a password in it is still said.
    await write('projects/thesis/t.typ', '${header('t')}password: abc123\n');
    final issues = [
      for (final issue in await look())
        if (issue['code'] == 'plaintext-secret') issue,
    ];
    expect(issues, [
      {
        'path': 'notes/secret.typ',
        'code': 'plaintext-secret',
        'automatic': false,
        'line': 3,
        'message': 'Lines 3, 5',
      },
      {
        'path': 'projects/thesis/t.typ',
        'code': 'plaintext-secret',
        'automatic': false,
        'line': 2,
      },
    ]);
    expect(
      await storage.readText('$healDir/${healHost()}.jsonl'),
      isNot(contains('abc123')),
    );
  });

  test('reports auto-entities only on standalone non-list lines', () async {
    const ocr =
        'Screenshot text: // tylog:auto-entities\n'
        '- // tylog:auto-entities\n'
        '1. // tylog:auto-entities\n';
    await write('screenshots/ocr.typ', '${header('ocr')}$ocr');
    await write(
      'screenshots/marker.typ',
      '${header('marker')}  // tylog:auto-entities\n',
    );
    Future<List<Object?>> found() async => [
      for (final issue in await look())
        if (issue['code'] == 'auto-entities') issue['path'],
    ];
    expect(await found(), ['screenshots/marker.typ']);
    await write(
      'screenshots/ocr.typ',
      '${header('ocr')}$ocr\n// tylog:auto-entities\n',
    );
    expect(await found(), ['screenshots/marker.typ', 'screenshots/ocr.typ']);
  });

  test('compiles a bounded batch and resumes at the next note', () async {
    String name(int i) => 'notes/note_${i.toString().padLeft(2, '0')}.typ';
    for (var i = 0; i < 21; i++) {
      await write(name(i), header('$i'));
    }
    final typst = File('${vault.path}/fake-bin/typst');
    await write('fake-bin/typst', r'''#!/bin/sh
for arg in "$@"; do
  case "$arg" in
    */note_20.typ) [ -e "$(dirname "$arg")/fixed" ] || exit 1 ;;
    */note_05.typ) grep -q broken "$arg" && exit 1 ;;
  esac
done
exit 0
''');
    await Process.run('chmod', ['+x', typst.path]);
    Future<List<String>> failing() async {
      final result = await Process.run(
        Platform.resolvedExecutable,
        [cliFile, 'vault-health', vault.path],
        environment: {
          ...Platform.environment,
          'PATH': '${typst.parent.path}:${Platform.environment['PATH'] ?? ''}',
        },
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
      return [
        for (final card in await cards())
          if (card.detector == 'typst-compile-error') card.subject,
      ];
    }

    expect(await failing(), isEmpty, reason: 'the 21st page waits');
    expect(await failing(), [name(20)]);
    // A page changed after the last run is compiled on the next one, even
    // when the rotating batch is elsewhere; a card outside it stays.
    await write(name(5), '${header('5')}broken\n');
    await File(
      '${vault.path}/${name(5)}',
    ).setLastModified(DateTime.now().add(const Duration(minutes: 1)));
    expect(await failing(), [name(5), name(20)]);
    // Mended somewhere else: the card ends when the page compiles again.
    await write('notes/fixed', '');
    expect(await failing(), [name(5)]);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('formatting is a repair or a card, never a second list', () async {
    const path = 'daily/2026/11/2026-11-28.typ';
    final source = '${header('2026-11-28')}## Plan\n- DONE call\n';
    await write(path, source);
    // Notes outside daily/ are not format-checked.
    await write('notes/n.typ', '${header('n')}## Heading\n');
    await buildIndex();
    final issues = [
      for (final issue in await look())
        if (issue['code'] != 'typst-compile-error') issue,
    ];
    expect(issues.where((i) => i['path'] == 'notes/n.typ'), isEmpty);
    expect(issues.singleWhere((i) => i['code'] == 'markdown-heading'), {
      'path': path,
      'code': 'markdown-heading',
      'automatic': true,
      'line': 2,
      'original': '## Plan',
      'fix': '== Plan',
      'places': 1,
    });
    final task = issues.singleWhere((i) => i['code'] == 'markdown-task');
    expect(task['automatic'], isFalse);
    expect(task['fix'], contains('id: "2026-11-28-l3"'));
    expect(await storage.readText(path), source);
    expect(
      (await cards()).map((card) => card.detector),
      everyElement('typst-compile-error'),
      reason: 'the engine makes the formatting cards',
    );
  });

  test('lists notes that share an id (GF.3c)', () async {
    await write('notes/x.typ', '${header('x')}= X\n');
    await write('notes/x copy.typ', '${header('x')}= X\n');
    // A group keep-both copy keeps its id, so the clash stays to report.
    await write(
      '_system/group/conflicts.json',
      jsonEncode({
        'notes/x copy.typ': {'of': 'notes/x.typ', 'from': 'ana'},
      }),
    );
    await buildIndex();
    final issues = [
      for (final issue in await look())
        if (issue['code'] == 'duplicate-note-id') issue,
    ];
    expect(issues.map((i) => i['path']), ['notes/x copy.typ', 'notes/x.typ']);
    expect(issues.first['message'], 'Shares the id x with notes/x.typ');
  });
}
