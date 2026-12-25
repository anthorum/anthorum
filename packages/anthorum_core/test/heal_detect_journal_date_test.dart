import 'package:test/test.dart';
import 'package:anthorum_core/src/heal_detect.dart';
import 'package:anthorum_core/src/heal_record.dart';

import 'heal_test_support.dart';

void main() {
  test('journalDate parses valid dates and rejects invalid names', () {
    final valid = {
      '2023-01-12 Thursday': '2023-01-12',
      '2023-01-12': '2023-01-12',
      '2023_08_24': '2023-08-24',
      '2023-1-2': '2023-01-02',
      '20220812': '2022-08-12',
      '2023-01-12 Tuesday': '2023-01-12',
      '2023-01-12 Wednesday': '2023-01-12',
      '2023-01-12 Saturday': '2023-01-12',
    };
    for (final entry in valid.entries) {
      expect(journalDate(entry.key), entry.value, reason: entry.key);
    }
    for (final name in [
      '2023-02-30',
      '20231301',
      '2023-01-12 Thurs',
      '12345678',
      '2023-01-12 thursday',
      'hello',
    ]) {
      expect(journalDate(name), isNull, reason: name);
    }
  });

  test('proposes date references with record metadata', () async {
    const path = 'notes/a.typ';
    const first = '#tylog.ref-note("2023-01-12 Thursday")[Thursday]';
    const second = '#tylog.ref-note("20220812")[Aug 12]';
    const text = '$first and $second';
    final context = healCtx(
      notes: [],
      files: {path: text},
      broken: [(path, '2023-01-12 Thursday'), (path, '20220812')],
    );
    final records = await detectJournalDate(context);
    expect(records, hasLength(2));
    final byBefore = <String, HealRecord>{
      for (final r in records) r.edits.single.before: r,
    };
    for (final (before, after, target) in [
      (first, '#tylog.date-ref("2023-01-12")[Thursday]', '2023-01-12 Thursday'),
      (second, '#tylog.date-ref("2022-08-12")[Aug 12]', '20220812'),
    ]) {
      final record = byBefore[before]!;
      expect(record.detector, 'journal-date');
      expect(record.tier, 1);
      expect(record.status, 'proposed');
      expect(record.at, context.now.toIso8601String());
      expect(record.device, 'devA');
      expect(record.subject, path);
      expect(record.evidence, {
        'problem': 'broken-link',
        'target': target,
        'by': 'heal/1',
      });
      expect(record.shaBefore, {
        path: 'eeb355df88d4ab956e4e8030bc4536fa3a6bac50',
      });
      expect(record.edits.single.toJson(), {
        'path': path,
        'start': text.indexOf(before),
        'before': before,
        'after': after,
      });
    }
  });

  test('groups identical calls into one record with both offsets', () async {
    const path = 'notes/a.typ';
    const call = '#tylog.ref-note("20220812")[Aug 12]';
    const text = '$call and $call';
    final records = await detectJournalDate(
      healCtx(notes: [], files: {path: text}, broken: [(path, '20220812')]),
    );
    expect(records, hasLength(1));
    expect(records.single.edits.map((e) => e.toJson()).toList(), [
      {
        'path': path,
        'start': 0,
        'before': call,
        'after': '#tylog.date-ref("2022-08-12")[Aug 12]',
      },
      {
        'path': path,
        'start': text.lastIndexOf(call),
        'before': call,
        'after': '#tylog.date-ref("2022-08-12")[Aug 12]',
      },
    ]);
  });

  test(
    'ignores non-dates, invalid dates, protected paths and arguments',
    () async {
      const path = 'notes/a.typ';
      const protected = 'projects/thesis/t.typ';
      final records = await detectJournalDate(
        healCtx(
          notes: [healNote('other', 'notes/other.typ', 'Other')],
          files: {
            path:
                '#tylog.ref-note("Project")[Project] #tylog.ref-note("2023-02-30")[Bad] #tylog.ref-note("20220812", heading: "H")[Date]',
            protected: '#tylog.ref-note("20220812")[Date]',
          },
          broken: [
            (path, 'Project'),
            (path, '2023-02-30'),
            (path, '20220812'),
            (protected, '20220812'),
          ],
        ),
      );
      expect(records, isEmpty);
    },
  );

  test('rewrites a broken ISO target without a matching note', () async {
    const path = 'notes/a.typ';
    final records = await detectJournalDate(
      healCtx(
        notes: [],
        files: {path: '#tylog.ref-note("2024-05-01")[May]'},
        broken: [(path, '2024-05-01')],
      ),
    );
    expect(
      records.single.edits.single.after,
      '#tylog.date-ref("2024-05-01")[May]',
    );
  });

  test(
    'preserves the label bytes including nested brackets and spaces',
    () async {
      const path = 'notes/a.typ';
      final records = await detectJournalDate(
        healCtx(
          notes: [],
          files: {path: '#tylog.ref-note("20220812")[ a [b] ]'},
          broken: [(path, '20220812')],
        ),
      );
      expect(
        records.single.edits.single.after,
        '#tylog.date-ref("2022-08-12")[ a [b] ]',
      );
    },
  );
}
