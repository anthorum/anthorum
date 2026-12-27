import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/expect_typst.dart';

String _headerWith(String properties) =>
    '#show: tylog.note.with(\n'
    '  id: "a",\n'
    '  title: "A",\n'
    '  kind: "person",\n'
    '  properties: $properties,\n'
    ')\n\nBody\n';

void main() {
  group('T91 separator before an appended property', () {
    final cases = <String, (String, String)>{
      'one property with a trailing comma': (
        '("status": "unread",)',
        '("status": "unread", "email": "x",)',
      ),
      'one property without a trailing comma': (
        '("status": "unread")',
        // T73: the new entry follows the dictionary's own style, so removing
        // it again gives the original text back.
        '("status": "unread", "email": "x")',
      ),
      'a list value before it': (
        '("part_of": ("Blue Kiln Works",),)',
        '("part_of": ("Blue Kiln Works",), "email": "x",)',
      ),
      'two properties, trailing comma': (
        '("a": "1", "b": "2",)',
        '("a": "1", "b": "2", "email": "x",)',
      ),
    };
    cases.forEach((name, pair) {
      test('$name: only the separator, then read back', () {
        final updated = replaceNoteProperty(_headerWith(pair.$1), 'email', 'x');
        // Everything outside the dictionary is byte for byte the same.
        expect(updated, _headerWith(pair.$2));
        final scanned = scanNote('notes/a.typ', updated).properties;
        final before = scanNote('notes/a.typ', _headerWith(pair.$1)).properties;
        expect(scanned['email'], 'x');
        before.forEach((key, value) => expect(scanned[key], value));
      });
    });

    test('a list value appended after a trailing comma reads back', () {
      final updated = replaceNoteProperty(
        _headerWith('("status": "unread",)'),
        'aliases2',
        ['a', 'b'],
      );
      expect(updated, contains('("status": "unread", "aliases2": ('));
      expect(scanNote('notes/a.typ', updated).properties['aliases2'], [
        'a',
        'b',
      ]);
      expect(scanNote('notes/a.typ', updated).properties['status'], 'unread');
    });

    test('an empty dictionary and replacing an existing key are unchanged', () {
      expect(
        replaceNoteProperty(_headerWith('(:)'), 'email', 'x'),
        _headerWith('("email": "x",)'),
      );
      expect(
        replaceNoteProperty(_headerWith('("a": "1", "b": "2",)'), 'a', 'z'),
        _headerWith('("a": "z", "b": "2",)'),
      );
    });
  });

  group('replaceNoteProperty', () {
    test('overwrites an existing key without touching other fields', () {
      const source = '''
#show: tylog.note.with(
  id: "smith-2026",
  title: "Smith 2026",
  kind: "article",
  date: none,
  tags: (),
  aliases: (),
  project: none,
  properties: ("status": "unread", "citation-key": "smith-2026",),
)
''';
      final updated = replaceNoteProperty(source, 'status', 'reading');

      expect(updated, contains('"status": "reading"'));
      expect(updated, contains('"citation-key": "smith-2026"'));
      expect(updated, isNot(contains('"status": "unread"')));
    });

    test(
      'overwrites a bare-identifier key instead of appending a duplicate',
      () {
        const source = '''
#show: tylog.note.with(
  id: "a",
  title: "A",
  kind: "article",
  properties: (status: "unread", "rating": "4",),
)
''';
        final updated = replaceNoteProperty(source, 'status', 'read');

        expect(updated, contains('"status": "read"'));
        expect(updated, contains('"rating": "4"'));
        expect(updated, isNot(contains('unread')));
      },
    );

    test('inserts a new key into an existing non-empty properties dict', () {
      const source = '''
#show: tylog.note.with(
  id: "a",
  title: "A",
  kind: "article",
  date: none,
  tags: (),
  aliases: (),
  project: none,
  properties: ("citation-key": "smith-2026",),
)
''';
      final updated = replaceNoteProperty(source, 'status', 'read');

      expect(updated, contains('"citation-key": "smith-2026"'));
      expect(updated, contains('"status": "read"'));
    });

    test('inserts a key into an empty properties dict', () {
      const source = '''
#show: tylog.note.with(
  id: "a",
  title: "A",
  kind: "article",
  date: none,
  tags: (),
  aliases: (),
  project: none,
  properties: (:),
)
''';
      final updated = replaceNoteProperty(source, 'status', 'unread');

      expect(updated, contains('"status": "unread"'));
    });

    test('appends a properties field when the header has none', () {
      const source = '''
#show: tylog.note.with(
  id: "a",
  title: "A",
  kind: "article",
  date: none,
  tags: (),
  aliases: (),
  project: none,
)
''';
      final updated = replaceNoteProperty(source, 'status', 'unread');

      expect(updated, contains('properties: ("status": "unread",)'));
    });

    test('does not corrupt a title containing a status:-shaped literal', () {
      const source = '''
#show: tylog.note.with(
  id: "a",
  title: "Article about status: \\"unread\\" tracking",
  kind: "article",
  date: none,
  tags: (),
  aliases: (),
  project: none,
  properties: ("status": "unread",),
)
''';
      final updated = replaceNoteProperty(source, 'status', 'read');

      expect(updated, contains('"status": "read"'));
      expect(
        updated,
        contains(r'title: "Article about status: \"unread\" tracking"'),
      );
    });

    test('leaves body content after the header untouched', () {
      const source = '''
#show: tylog.note.with(
  id: "a",
  title: "A",
  kind: "article",
  date: none,
  tags: (),
  aliases: (),
  project: none,
  properties: ("status": "unread",),
)

= A
Body text here.
''';
      final updated = replaceNoteProperty(source, 'status', 'read');

      expect(updated, contains('= A\nBody text here.'));
    });

    // The single-line-header case (no `properties:` field, no trailing comma)
    // is deliberately NOT tested here: scanNote reads the malformed
    // `kind: "note"  properties: (…)` back as a perfectly good note, so a
    // parse-based test passes on output Typst rejects. It lives in
    // writer_compiles_test.dart, which compiles the writer's output.
  });

  group('property arrays', () {
    test('decodes string arrays for every property key', () {
      const cases = <(String, Object)>[
        ('"keywords": ("a", "b",)', ['a', 'b']),
        ('"one": ("a",)', ['a']),
        ('"none": ()', <String>[]),
        ('"q": ("a, b", "c\\"d",)', ['a, b', 'c"d']),
        ('"d": ("k": "v",)', '("k": "v",)'),
        ('"m": ("a", 1,)', '("a", 1,)'),
        ('"e": (:)', '(:)'),
        ('"p": ("a")', '("a")'),
        ('"part_of": ("x",)', ['x']),
        ('"s": "plain"', 'plain'),
        ('"n": 3', 3),
      ];

      for (final (property, expected) in cases) {
        final source =
            '''
#show: tylog.note.with(id: "a", title: "A", kind: "article", properties: ($property,),)
''';

        expect(
          scanNote('notes/a.typ', source).properties.values.single,
          expected,
          reason: property,
        );
      }
    });

    test('migration preserves array properties as arrays', () {
      const source = '''
#show: tylog.note.with(
  id: "a",
  title: "A",
  kind: "note",
  properties: ("type": "person", "keywords": ("a", "b",), "role": "friend",),
)
''';

      final migrated = migrateEntityTypeToKind(source);

      expect(migrated, contains('kind: "person"'));
      expect(migrated, contains('"keywords": ("a", "b",)'));
      expect(migrated, isNot(contains(r'\"a\"')));
      expect(migrated, contains('"role": "friend"'));
      expect(migrated, isNot(contains('"type"')));
    });
  });

  test('a tag is added to a list without a last comma', () {
    String page(String tags) =>
        '#show: tylog.note.with(\n  id: "a",\n  tags: $tags,\n)\n';
    for (final tags in ['("a", "b")', '("a", "b",)', '( "a","b" )']) {
      expect(
        updateNoteTags(page(tags), add: ['c']),
        page('("a", "b", "c",)'),
        reason: tags,
      );
    }
    expect(updateNoteTags(page('("a")'), add: ['c']), page('("a", "c",)'));
    expect(updateNoteTags(page('()'), add: ['c']), page('("c",)'));
    for (final code in ['mine', '("a", b)', '("a", "b") + more']) {
      expect(updateNoteTags(page(code), add: ['c']), page(code));
    }
  });

  group('a property beside a comment is removed', () {
    for (final (dict, left) in [
      ('(\n    "a": 1, // one, two\n    "b": 2\n  )', {'a': 1}),
      ('(\n    "a": 1, // one, two\n    "b": 2,\n  )', {'a': 1}),
      ('(\n    "a": 1, // one, two\n    "b": 2,)', {'a': 1}),
      ('("a": 1, /* x, y */ "b": 2)', {'a': 1}),
      ('(\n    // only, one\n    "b": 2)', <String, Object?>{}),
      ('(\n    // first\n    "b": 2, "a": 1)', {'a': 1}),
      ('(\n    // first\n    "b": 2, // of b\n    "a": 1)', {'a': 1}),
    ]) {
      test(dict.replaceAll('\n', ' '), () async {
        final source =
            '#show: tylog.note.with(\n  id: "a",\n  title: "A",\n'
            '  properties: $dict,\n)\nText\n';
        final out = removeNoteProperty(source, 'b');
        expect(scanNote('notes/a.typ', out).properties, left);
        final value = RegExp(
          r'properties: (.*),\n\)\nText',
          dotAll: true,
        ).firstMatch(out)![1]!;
        await expectTypst('#let p = $value\n#assert.eq(type(p), dictionary)');
      });
    }
  });

  test('properties made by code are refused, not cut', () {
    String page(String value) =>
        '#show: tylog.note.with(\n  id: "a",\n  properties: $value,\n)\n';
    final sum = page('("a": 1) + shared()');
    expect(() => replaceNoteProperty(sum, 'a', 2), throwsStateError);
    expect(() => replaceNoteProperty(sum, 'b', 2), throwsStateError);
    expect(() => removeNoteProperty(sum, 'a'), throwsStateError);
    expect(removeNoteProperty(sum, 'zzz'), sum);
  });

  test('a property name in another alphabet is found, not written twice', () {
    const source =
        '#show: tylog.note.with(\n  id: "a",\n  properties: (статус: "x"),\n)\n';
    expect(scanNote('notes/a.typ', source).properties, {'статус': 'x'});
    expect(
      replaceNoteProperty(source, 'статус', 'y'),
      source.replaceFirst('статус: "x"', '"статус": "y"'),
    );
  });
}
