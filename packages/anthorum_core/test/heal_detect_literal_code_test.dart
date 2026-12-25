import 'package:test/test.dart';
import 'package:anthorum_core/src/heal_detect.dart';
import 'package:anthorum_core/src/heal_record.dart';

import 'heal_test_support.dart';

void main() {
  group('plainNameKind', () {
    test('classifies names in Python rule order', () {
      for (final name in [
        'a\nb',
        'a[[b',
        'a]]b',
        List.filled(81, 'x').join(),
      ]) {
        expect(plainNameKind(name), 'damaged', reason: name);
      }
      for (final name in ['IADE/x.pdf', '_assets/a', 'scan.PNG', 'a.docx']) {
        expect(plainNameKind(name), 'iade_assets', reason: name);
      }
      expect(plainNameKind('2023-01-12'), 'journal_date');
      for (final name in [
        'a == b',
        r'"$STATUS"',
        'x<y',
        '{a}',
        '50%',
        'a;b',
        r'c\d',
        '`x`',
        'a != b',
        '*/',
      ]) {
        expect(plainNameKind(name), 'code', reason: name);
      }
      for (final name in ['---', '...', 'contains email protected']) {
        expect(plainNameKind(name), 'junk', reason: name);
      }
      for (final name in ['Maria Lopes', 'Project']) {
        expect(plainNameKind(name), 'other', reason: name);
      }
    });
  });

  group('detectLiteralCode', () {
    test('rewrites a code target to its escaped literal label', () async {
      final context = healCtx(
        notes: const [],
        files: {'notes/a.typ': 'x #tylog.ref-note("a == b")[a == b] y'},
        broken: const [('notes/a.typ', 'a == b')],
      );

      final List<HealRecord> records = await run(detectLiteralCode, context);

      expect(records, hasLength(1));
      final record = records.single;
      expect(record.detector, 'literal-code');
      expect(record.tier, detectorTier['literal-code']);
      expect(record.edits, hasLength(1));
      expect(record.edits.single.before, '#tylog.ref-note("a == b")[a == b]');
      expect(record.edits.single.after, r'\[\[a == b\]\]');
      expect(record.shaBefore, contains('notes/a.typ'));
      expect(record.evidence, {
        'problem': 'broken-link',
        'target': 'a == b',
        'by': 'heal/1',
      });
    });

    test(
      'rewrites junk and preserves the label instead of the target',
      () async {
        final junk = await run(
          detectLiteralCode,
          healCtx(
            notes: const [],
            files: {'notes/a.typ': '#tylog.ref-note("---")[---]'},
            broken: const [('notes/a.typ', '---')],
          ),
        );
        expect(junk.single.edits.single.after, r'\[\[---\]\]');

        final labeled = await run(
          detectLiteralCode,
          healCtx(
            notes: const [],
            files: {'notes/a.typ': '#tylog.ref-note("a == b")[shown]'},
            broken: const [('notes/a.typ', 'a == b')],
          ),
        );
        expect(labeled.single.edits.single.after, r'\[\[shown\]\]');
      },
    );

    test('matches escaped source targets after decoding', () async {
      final records = await run(
        detectLiteralCode,
        healCtx(
          notes: const [],
          files: {'notes/a.typ': r'#tylog.ref-note("\"$S\" == \"1\"")[x]'},
          broken: const [('notes/a.typ', r'"$S" == "1"')],
        ),
      );

      expect(records, hasLength(1));
      expect(records.single.edits.single.after, r'\[\[x\]\]');
    });

    test(
      'does not rewrite unrelated, damaged, protected, or case-only targets',
      () async {
        final context = healCtx(
          notes: [healNote('n1', 'notes/page.typ', 'a == b')],
          files: {
            'notes/a.typ': '#tylog.ref-note("Project Alpha")[x]',
            'notes/date.typ': '#tylog.ref-note("2023-01-12")[x]',
            'notes/asset.typ': '#tylog.ref-note("IADE/a.pdf")[x]',
            'notes/damaged.typ': '#tylog.ref-note("a[[b")[x]',
            'notes/case.typ': '#tylog.ref-note("A == B")[x]',
            'projects/thesis/t.typ': '#tylog.ref-note("a == b")[x]',
          },
          broken: const [
            ('notes/a.typ', 'Project Alpha'),
            ('notes/date.typ', '2023-01-12'),
            ('notes/asset.typ', 'IADE/a.pdf'),
            ('notes/damaged.typ', 'a[[b'),
            ('notes/case.typ', 'A == B'),
            ('projects/thesis/t.typ', 'a == b'),
          ],
        );

        expect(await run(detectLiteralCode, context), isEmpty);
      },
    );

    test('rewrites code targets in the namespace group', () async {
      final records = await run(
        detectLiteralCode,
        healCtx(
          notes: const [],
          files: {'notes/a.typ': '#tylog.ref-note("a/b == c")[shown]'},
          broken: const [('notes/a.typ', 'a/b == c')],
        ),
      );

      expect(records, hasLength(1));
      expect(records.single.edits.single.after, r'\[\[shown\]\]');
    });

    test(
      'groups repeated identical calls into one record with every edit',
      () async {
        const call = '#tylog.ref-note("a == b")[shown]';
        final records = await run(
          detectLiteralCode,
          healCtx(
            notes: const [],
            files: {'notes/a.typ': '$call + $call'},
            broken: const [('notes/a.typ', 'a == b')],
          ),
        );

        expect(records, hasLength(1));
        expect(records.single.edits, hasLength(2));
        expect(
          records.single.edits.every((edit) => edit.after == r'\[\[shown\]\]'),
          isTrue,
        );
      },
    );
  });
}
