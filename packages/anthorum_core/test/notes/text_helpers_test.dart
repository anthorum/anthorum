import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/src/values.dart';
import 'package:test/test.dart';

/// The rule every place that made an id had its own copy of. Ids it made are in
/// people's vaults, so [slugify] must go on giving the same ones.
String _before(String text) => text
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
    .replaceAll(RegExp(r'^-+|-+$'), '');

void main() {
  const names = [
    'Weekly plan',
    '  -X-  ',
    'Relatório: João & Zoë (2026)',
    'Мой отчёт 2',
    '?!',
    '',
    'a--b__c',
    'Q3/Q4 "final"',
  ];

  group('slugify', () {
    test('gives the ids that are on disk already', () {
      for (final name in names) {
        expect(slugify(name), _before(name), reason: name);
      }
      expect(slugify('Relatório: João'), 'relat-rio-jo-o');
    });

    test('folds accents only when asked', () {
      expect(slugify('João Çelik Ñandú', fold: true), 'joao-celik-nandu');
      expect(slugify('Søren Ålund', fold: true), 'soren-alund');
      expect(groupMemberId('Søren Ålund'), 'soren-alund');
      expect(scanCollectionSlug('Formulários 2025'), 'formularios-2025');
    });

    test('a cut leaves no dash at the end', () {
      expect(slugify('one two three', max: 8), 'one-two');
      expect(slugify('one two three', max: 7), 'one-two');
      expect(slugify('one two three', max: 200), 'one-two-three');
    });

    test('uses the fallback when nothing is left', () {
      expect(slugify('Андрей', fallback: 'member'), 'member');
      expect(slugify('Андрей', anyScript: true, fallback: 'x'), 'андрей');
      expect(groupMemberId('!!!'), 'member');
      // With its code no longer than an id may be.
      final long = groupMemberId('The Łódź reading circle of the old town');
      expect(long.length, lessThanOrEqualTo(41));
      expect(long, matches(RegExp(r'^the-.*[a-z0-9]-[0-9a-f]{6}$')));
      expect(reviewerIdFromName('!!!'), 'reviewer');
    });
  });

  group('Typst strings', () {
    const values = [
      r'C:\new\table "x"',
      r'\\"',
      r'ends with \',
      'two\nlines\tand\r a tab',
      r'\u{41}',
      'Ética, отчёт, 🗑',
      '',
    ];

    test('unescape is the inverse of both writers', () {
      for (final value in values) {
        for (final literal in [typstString(value), typstLineString(value)]) {
          expect(
            unescapeTypstString(literal.substring(1, literal.length - 1)),
            value,
            reason: literal,
          );
        }
        expect(typstLineString(value), isNot(contains('\n')));
      }
    });

    test('reads what other programs write', () {
      expect(unescapeTypstString(r'a\nb\u{41}\"\\'), 'a\nbA"\\');
      // An index id never kept the backslash of an escape Typst doesn't know.
      expect(unescapeTypstString(r'a\_b'), 'a_b');
      expect(unescapeTypstString(r'\u{FFFFFF}'), r'\u{FFFFFF}');
    });

    test('a task, a header and a link read an escaped name the same way', () {
      const name = r'Say "hi" \ bye';
      final literal = typstString(name);
      expect(taskField('#anthorum.task(id: $literal)', 'id'), name);
      expect(
        scanNote('a.typ', '#show: anthorum.note.with(\n  id: $literal,\n)').id,
        name,
      );
    });
  });

  test('scan notes escape a form\'s text as before', () {
    const text = r'2024--2025 // a=b ~x ->y [z] #1 *b* _i_ `c` $d$ <e> @f \g';
    final escaped = text.replaceAllMapped(
      RegExp(r'[\\#\[\]*_`$<>@=/~-]'),
      (m) => '\\${m[0]}',
    );
    final note = renderScanCollectionNote(
      ScanCollection(
        id: 'forms',
        name: text,
        type: 'loan-form',
        description: text,
      ),
    );
    expect(note, contains(escaped));
  });
}
