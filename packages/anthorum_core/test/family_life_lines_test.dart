import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

// A made-up family (no real people).
NoteRef _person(String id, String title, Map<String, Object?> properties) =>
    NoteRef(
      id: id,
      path: 'people/$id.typ',
      title: title,
      kind: 'person',
      outgoingLinks: const [],
      tags: const [],
      properties: properties,
    );

final _data = familyOf('gran', [
  _person('gran', 'Nora Reed', {
    'born': '1931',
    'died': '2009',
    'names': [
      'Nora Lind, born',
      'Nora Moss, married 1950',
      'Nora Reed, married 1962',
      'Nonna, also known as',
    ],
    'partners': [
      '[[first]] married 1950, divorced 1960',
      '[[second]] married 1962',
    ],
  }),
  _person('first', 'Otto Moss', {'born': '1928', 'died': '1990'}),
  _person('second', 'Paul Reed', {'born': '1930'}),
  _person('kid', 'Ada Moss', {
    'born': '1952',
    'parents': '[[gran]], [[first]]',
    'partners': '[[inlaw]]',
  }),
  _person('inlaw', 'Ivo Stern', {}),
  _person('grandkid', 'Lea Stern', {'parents': '[[kid]], [[inlaw]]'}),
  _person('adoptee', 'Tom Reed', {
    'born': '1965',
    'adoptive_parents': ['[[gran]] adopted 1968', '[[second]]'],
  }),
]);

void main() {
  final lines = familyLifeLines(_data, today: 2026);
  final rows = {for (final r in lines.rows) r.id: r};

  test('rows run in family order, each person once', () {
    final order = [for (final r in lines.rows) r.id];
    expect(order, [
      'first',
      'gran',
      'second',
      'kid',
      'inlaw',
      'grandkid',
      'adoptee',
    ]);
  });

  test('written years are not guesses', () {
    final gran = rows['gran']!;
    expect(
      (gran.start, gran.end, gran.startGuess, gran.endGuess),
      (1931, 2009, false, false),
    );
  });

  test('without a death year the bar ends today, or at 90', () {
    expect((rows['second']!.end, rows['second']!.endGuess), (2020, true));
    // Young enough to be alive: today is no guess.
    expect((rows['kid']!.end, rows['kid']!.endGuess), (2026, false));
  });

  test('without a birth year the estimate of Years is used', () {
    expect((rows['inlaw']!.start, rows['inlaw']!.startGuess), (1952, true));
    expect(
      (rows['grandkid']!.start, rows['grandkid']!.startGuess),
      (1977, true),
    );
  });

  test('a tree without any year ends near today', () {
    final data = familyOf('a', [
      _person('a', 'Ada Vale', {}),
      _person('b', 'Ben Vale', {'parents': '[[a]]'}),
    ]);
    expect(
      [for (final r in familyLifeLines(data, today: 2026).rows) r.start],
      [1976, 2001],
    );
  });

  test('a bar is split at each dated name', () {
    expect(
      [
        for (final s in rows['gran']!.segments)
          (s.name, s.surname, s.from, s.to),
      ],
      [
        ('Nora Lind', 'lind', 1931, 1950),
        ('Nora Moss', 'moss', 1950, 1962),
        ('Nora Reed', 'reed', 1962, 2009),
      ],
    );
    expect(rows['first']!.segments.single.name, 'Otto Moss');
  });

  test('links carry their year; undated ones are left out', () {
    List<(String, String, int)> of(FamilyLifeLinkKind kind) => [
      for (final l in lines.links)
        if (l.kind == kind) (l.from, l.to, l.year),
    ];
    expect(of(FamilyLifeLinkKind.marriage), [
      ('first', 'gran', 1950),
      ('gran', 'second', 1962),
    ]);
    expect(of(FamilyLifeLinkKind.divorce), [('first', 'gran', 1960)]);
    expect(
      of(FamilyLifeLinkKind.birth),
      unorderedEquals([('gran', 'kid', 1952), ('first', 'kid', 1952)]),
    );
    expect(
      of(FamilyLifeLinkKind.adoption),
      unorderedEquals([('gran', 'adoptee', 1968), ('second', 'adoptee', 1968)]),
    );
  });

  test('an empty tree has no rows', () {
    final empty = familyLifeLines(familySubset(_data, {}), today: 2026);
    expect(empty.rows, isEmpty);
    expect(empty.links, isEmpty);
  });
}
