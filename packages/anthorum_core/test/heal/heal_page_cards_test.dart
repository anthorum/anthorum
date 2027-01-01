import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/src/heal_report.dart';
import 'package:test/test.dart';

/// Cards for what only a person can mend follow the rules of every repair
/// card (SIM.2).
void main() {
  const path = 'notes/a.typ';
  const header = '#metadata((id: "a")) <tylog-note>\n';
  late Directory root;
  late LocalVaultStorage storage;
  var now = DateTime(2026, 12, 28, 3);
  setUp(() async {
    now = DateTime(2026, 12, 28, 3);
    root = await Directory.systemTemp.createTemp('page-cards-');
    storage = LocalVaultStorage(root);
    await storage.createDirectory('.anthorum');
    await storage.writeText('.anthorum/settings.json', '{"version":5}');
    await storage.createDirectory('notes');
    await storage.writeText(path, 'No header');
  });
  tearDown(() => root.delete(recursive: true));

  Future<void> look() async {
    now = now.add(const Duration(days: 1));
    await checkVaultPages(root, index: null, now: now);
  }

  Future<List<HealRecord>> open() async => openPageCards(
    storage,
    await loadHealLedger(storage, now: now),
    now: now,
    device: 'phone',
  );
  Future<void> answer(HealRecord card, String status) {
    now = now.add(const Duration(minutes: 1));
    return declineHealRecord(
      card,
      (rows) => appendHealRecords(storage, 'phone', rows),
      status: status,
      device: 'phone',
      now: now,
    );
  }

  Future<int> rows() async => (await storage.readText(
    '$healDir/${healHost()}.jsonl',
  )).trim().split('\n').length;

  test('a finding is written down once and ends when it is mended', () async {
    await look();
    await look();
    expect(await rows(), 1);
    final card = (await open()).single;
    expect((card.detector, card.tier), ('missing-note-header', 2));
    expect(card.edits, isEmpty);
    // Edited since: it waits for the next look instead of being wrong.
    await storage.writeText(path, 'Still no header');
    expect(await open(), isEmpty);
    await look();
    expect(await open(), hasLength(1));
    await storage.writeText(path, '${header}Hi');
    await look();
    expect(await open(), isEmpty);
    expect(
      (await loadHealLedger(storage, now: now)).latest.values.single.status,
      'outdated',
    );
  });

  test('a rejected card is never asked again, one put off returns', () async {
    await look();
    await answer((await open()).single, 'ignored');
    expect(await open(), isEmpty);
    await look();
    expect(await open(), isEmpty, reason: 'a week has not passed');
    now = now.add(const Duration(days: 8));
    await look();
    await answer((await open()).single, 'rejected');
    await storage.writeText(path, 'Another text without a header');
    await look();
    expect(await open(), isEmpty);
  });

  test(
    'a new password is asked about after the old one was rejected',
    () async {
      await storage.writeText(path, '${header}password: made-up\n');
      await look();
      await answer((await open()).single, 'rejected');
      await storage.writeText(
        path,
        '${header}password: made-up\npassword: other\n',
      );
      await look();
      expect((await open()).single.evidence['message'], 'Lines 2, 3');
    },
  );

  test('three rejects stop the check in the report too', () async {
    for (final name in ['b', 'c', 'd']) {
      await storage.writeText('notes/$name.typ', 'No header');
    }
    await look();
    for (final card in (await open()).take(3)) {
      await answer(card, 'rejected');
    }
    final checks = await loadHealChecks(storage);
    expect(checks['missing-note-header']!.stopped, isTrue);
    final report = await healReport(root, checkPages: false);
    expect(report['cards'], 0);
  });

  test('pages are due once a day', () async {
    expect(await pageChecksDue(root, now: now), isTrue);
    await look();
    expect(
      await pageChecksDue(root, now: now.add(const Duration(minutes: 15))),
      isFalse,
    );
    expect(
      await pageChecksDue(root, now: now.add(const Duration(days: 1))),
      isTrue,
    );
  });

  test('a look that ran out of time goes on and leaves the day due', () async {
    for (final name in ['b', 'c']) {
      await storage.writeText('notes/$name.typ', '${header}Hi');
    }
    // Without Typst no page is compiled, and there is nothing to go on from.
    if (!await _typstRuns()) return markTestSkipped('no typst here');
    Future<Object?> last() async =>
        (jsonDecode(await storage.readText('$healDir/typst-cursor.json'))
            as Map)['lastPath'];
    Future<void> short() =>
        checkVaultPages(root, index: null, now: now, budget: Duration.zero);
    await short();
    expect(await last(), 'notes/a.typ');
    expect(await pageChecksDue(root, now: now), isTrue);
    await short();
    expect(await last(), 'notes/b.typ');
    await short();
    expect(await last(), 'notes/c.typ');
    expect(await pageChecksDue(root, now: now), isFalse);
  });

  test('missing Typst leaves the previous run time due', () async {
    if (await _typstRuns()) return markTestSkipped('typst is installed');
    final earlier = now.subtract(const Duration(days: 2));
    await storage.writeText(
      '$healDir/typst-cursor.json',
      jsonEncode({'ranAt': earlier.toIso8601String()}),
    );
    await checkVaultPages(root, index: null, now: now);
    expect(await pageChecksDue(root, now: now), isTrue);
  });

  test('short runs progress through recently changed pages', () async {
    if (!await _typstRuns()) return markTestSkipped('no typst here');
    for (final name in ['b', 'c']) {
      await storage.writeText('notes/$name.typ', '${header}Hi');
    }
    await storage.writeText(
      '$healDir/typst-cursor.json',
      jsonEncode({'checkedAt': DateTime(2020).toIso8601String()}),
    );
    for (var i = 0; i < 6; i++) {
      await checkVaultPages(root, index: null, now: now, budget: Duration.zero);
      if (!await pageChecksDue(root, now: now)) break;
    }
    expect(await pageChecksDue(root, now: now), isFalse);
  });

  test(
    'a page changed after its check in a part of the round is checked again',
    () async {
      if (!await _typstRuns()) return markTestSkipped('no typst here');
      for (final name in ['b', 'c']) {
        await storage.writeText('notes/$name.typ', '${header}Hi');
      }
      await storage.writeText(path, '${header}Hi');
      for (final (i, name) in ['a', 'b', 'c'].indexed) {
        await File(
          '${root.path}/notes/$name.typ',
        ).setLastModified(DateTime(2026, 12, 20 - i));
      }
      // The batch of this run has none of them.
      await storage.writeText(
        '$healDir/typst-cursor.json',
        jsonEncode({'checkedAt': DateTime(2020).toIso8601String()}),
      );
      Future<void> short() =>
          checkVaultPages(root, index: null, now: now, budget: Duration.zero);
      Future<Object?> done() async =>
          (jsonDecode(await storage.readText('$healDir/typst-cursor.json'))
              as Map)['recentDone'];
      await short();
      expect((await done())! as Map, contains(path));
      await storage.writeText(path, '$header#no-such-function()');
      await short();
      expect(
        (await open()).map((card) => (card.subject, card.detector)),
        contains((path, 'typst-compile-error')),
      );
    },
  );

  test('a compile error takes the fix a worker proposed', () async {
    const source = 'first\nsecond\n- broken\n';
    await storage.writeText(path, source);
    await appendHealRecords(storage, 'mac', [
      pageCard(
        check: 'typst-compile-error',
        path: path,
        source: source,
        now: now,
        device: 'mac',
        line: 3,
        message: 'unclosed delimiter',
      ),
    ]);
    expect((await open()).single.edits, isEmpty);
    await storage.createDirectory('_system/format/proposals');
    await storage.writeText(
      modelFixProposalPath(path),
      jsonEncode({
        'path': path,
        'line': 3,
        'original': '- broken',
        'fix': '- fixed',
        'error': 'unclosed delimiter',
      }),
    );
    final card = (await open()).single;
    expect((card.detector, card.tier), ('model-fix', 2));
    expect(applyEdits(source, card), 'first\nsecond\n- fixed\n');
    // Rejected, the error itself is still said.
    await answer(card, 'rejected');
    expect((await open()).single.detector, 'typst-compile-error');
  });
}

Future<bool> _typstRuns() async {
  try {
    return (await Process.run('typst', ['--version'])).exitCode == 0;
  } on ProcessException {
    return false;
  }
}
