import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/src/attention.dart';
import 'package:anthorum_core/src/heal_checks.dart';
import 'package:anthorum_core/src/heal_page_cards.dart';
import 'package:anthorum_core/src/heal_record.dart';
import 'package:anthorum_core/src/storage.dart';

final _start = DateTime.utc(2026, 12, 21, 12); // Monday, 2026-W52

HealRecord _row(int n, String status, {String detector = 'markdown-table'}) =>
    HealRecord.proposed(
      detector: detector,
      tier: 2,
      at: _start.add(Duration(minutes: n)).toIso8601String(),
      device: 'd',
      subject: 'daily/$n.typ',
      edits: [
        HealEdit(path: 'daily/$n.typ', start: 1, before: 'a', after: 'b'),
      ],
    ).copyWith(status: status);

HealCheck _check(List<HealRecord> rows, [List<Decision> on = const []]) =>
    healChecks(HealLedger(rows, now: _start), on)['markdown-table']!;

void main() {
  test('three declines in a row stop a check, an accept starts over', () {
    expect(_check([_row(1, 'rejected'), _row(2, 'rejected')]).stopped, isFalse);
    expect(
      _check([for (var i = 1; i <= 3; i++) _row(i, 'rejected')]).stopped,
      isTrue,
    );
    final mixed = _check([
      _row(1, 'rejected'),
      _row(2, 'rejected'),
      _row(3, 'accepted'),
      _row(4, 'rejected'),
      _row(5, 'ignored'),
      _row(6, 'rejected'),
    ]);
    expect(mixed.stopped, isFalse);
    expect((mixed.accepted, mixed.declined), (1, 4));
  });

  test('another check\'s declines do not count', () {
    final checks = healChecks(
      HealLedger([
        _row(1, 'rejected'),
        _row(2, 'rejected'),
        _row(3, 'rejected', detector: 'same-name'),
      ], now: _start),
      const [],
    );
    expect(checks.values.any((c) => c.stopped), isFalse);
  });

  test('turned on again it runs until three new declines', () async {
    final dir = await Directory.systemTemp.createTemp('heal-checks');
    addTearDown(() => dir.delete(recursive: true));
    final storage = LocalVaultStorage(dir);
    await appendHealRecords(storage, 'd', [
      for (var i = 1; i <= 3; i++) _row(i, 'rejected'),
    ]);
    expect((await loadHealChecks(storage))['markdown-table']!.stopped, isTrue);
    await resumeHealCheck(
      storage,
      'markdown-table',
      device: 'phone',
      now: _start.add(const Duration(minutes: 10)),
    );
    expect((await loadHealChecks(storage))['markdown-table']!.stopped, isFalse);
    await appendHealRecords(storage, 'd', [
      for (var i = 11; i <= 13; i++) _row(i, 'rejected'),
    ]);
    expect((await loadHealChecks(storage))['markdown-table']!.stopped, isTrue);
  });

  test('"never" stops a kind and its new page cards until turned on', () async {
    final dir = await Directory.systemTemp.createTemp('heal-never');
    addTearDown(() => dir.delete(recursive: true));
    final storage = LocalVaultStorage(dir);
    await silenceHealCheck(
      storage,
      'missing-note-header',
      device: 'phone',
      now: _start,
    );
    final never = (await loadHealChecks(storage))['missing-note-header']!;
    expect((never.never, never.stopped), (true, true));
    await recordPageCards(
      storage,
      'd',
      [
        for (var i = 0; i < 52; i++)
          pageCard(
            check: 'missing-note-header',
            path: 'notes/n$i.typ',
            source: 'No header',
            now: _start,
            device: 'd',
          ),
      ],
      now: _start,
      lookedAt: (_) => true,
    );
    expect((await loadHealLedger(storage)).latest, isEmpty);
    await resumeHealCheck(
      storage,
      'missing-note-header',
      device: 'd',
      now: _start.add(const Duration(minutes: 1)),
    );
    expect(
      (await loadHealChecks(storage))['missing-note-header']?.stopped,
      isNot(true),
    );
  });

  test(
    'weekly numbers count answers per check and dismissals per source',
    () async {
      final dir = await Directory.systemTemp.createTemp('heal-weeks');
      addTearDown(() => dir.delete(recursive: true));
      final storage = LocalVaultStorage(dir);
      await appendHealRecords(storage, 'd', [
        _row(1, 'rejected'),
        _row(2, 'accepted'),
        _row(3, 'applied', detector: 'star-bullet'),
      ]);
      Decision decision(String item, String source, String action) => Decision(
        at: _start.toIso8601String(),
        device: 'd',
        item: item,
        source: source,
        action: action,
      );
      await appendDecisions(storage, 'd', [
        decision('1', 'ocr', 'rejected'),
        decision('2', 'ocr', 'rejected'),
        decision('3', 'ocr', 'accepted'),
        decision('4', 'fill', 'rejected'),
      ]);
      // The same answer synced from another device counts once.
      await appendDecisions(storage, 'e', [decision('4', 'fill', 'rejected')]);
      final weeks = await learnCheckWeeks(storage);
      expect(weeks, [
        {
          'week': '2026-W52',
          'repair_checks': {
            'markdown-table': {'accepted': 1, 'declined': 1},
          },
          'dismissed': {'ocr': 2, 'fill': 1},
        },
      ]);
      expect(learnCheckText(weeks), contains('dismissed ocr: 2'));
      expect(
        await learnCheckWeeks(storage, weeks: 1, now: DateTime.utc(2027, 2)),
        isEmpty,
      );
    },
  );
}
