import 'package:test/test.dart';
import 'package:anthorum_core/table.dart';

void main() {
  final text = TableColumn('t', ColumnType.text);
  final num_ = TableColumn('n', ColumnType.number);
  final chk = TableColumn('c', ColumnType.checkbox);
  final multi = TableColumn('m', ColumnType.multiSelect, multiple: true);
  final ent = TableColumn('e', ColumnType.entity);
  final ents = TableColumn('es', ColumnType.entity, multiple: true);
  final textMulti = TableColumn('tm', ColumnType.text, multiple: true);

  test('cellText shows scalar values as text', () {
    expect(cellText(null, text), '');
    expect(cellText('hi', text), 'hi');
    expect(cellText(3, num_), '3');
    expect(cellText(2.5, num_), '2.5');
    expect(cellText(true, chk), 'true');
    expect(cellText('yes', chk), 'yes');
  });

  test('cellText joins lists', () {
    expect(cellText(['a', 'b'], multi), 'a, b');
    expect(cellText(['a', 'b'], text), 'a, b');
    expect(cellText([], multi), '');
  });

  test('cellText unwraps entity links', () {
    expect(cellText('[[Ana]]', ent), 'Ana');
    expect(cellText('[[Ana|nick]]', ent), 'Ana');
    expect(cellText(['[[Ana]]', '[[Bo]]'], ents), 'Ana, Bo');
    expect(cellText('Ana', ent), 'Ana');
  });

  test('empty text removes the property', () {
    expect(identical(storedValue('', text), removeProperty), isTrue);
    expect(identical(storedValue('   ', num_), removeProperty), isTrue);
    expect(
      identical(storedValue('', multi, previous: ['a']), removeProperty),
      isTrue,
    );
  });

  test('text values are preserved exactly', () {
    expect(storedValue('hi', text), 'hi');
    expect(storedValue('hi', text, previous: 'old'), 'hi');
    expect(storedValue(' hi ', text), ' hi ');
  });

  test('numbers parse only when their printed form is preserved', () {
    expect(storedValue('12', num_), isA<int>());
    expect(storedValue('12', num_), 12);
    expect(storedValue('12.5', num_), isA<double>());
    expect(storedValue('12.5', num_), 12.5);
    expect(storedValue('12', num_, previous: 7), 12);
    expect(storedValue('12', num_, previous: '7'), '12');
    expect(storedValue('03', num_), '03');
    expect(storedValue('1e3', num_), '1e3');
    expect(storedValue('abc', num_), 'abc');
  });

  test('checkbox parsing preserves strings and does not guess', () {
    expect(storedValue('true', chk), true);
    expect(storedValue('false', chk, previous: true), false);
    expect(storedValue('true', chk, previous: 'yes'), 'true');
    expect(storedValue('yes', chk), 'yes');
  });

  test('lists follow column multiplicity and previous shape', () {
    expect(storedValue('a, b', multi), ['a', 'b']);
    expect(storedValue('a', multi), ['a']);
    expect(storedValue('a, b', textMulti), ['a', 'b']);
    expect(storedValue('x, y', text, previous: ['p']), ['x', 'y']);
    expect(storedValue('x, y', text, previous: 'p'), 'x, y');
  });

  test('preserves previous item types when editing a list', () {
    expect(storedValue('1, 2, 4', text, previous: [1, 2, 3]), [1, 2, 4]);
    expect(storedValue('true, true', text, previous: [true, false]), [
      true,
      true,
    ]);
    expect(storedValue('a, b', text, previous: ['a', 'b']), ['a', 'b']);
    expect(storedValue('1, x', text, previous: [1, 2]), [1, 'x']);
  });

  test('entities are wrapped and preserve scalar or list shape', () {
    expect(storedValue('Ana', ent), '[[Ana]]');
    expect(storedValue('Ana', ent, previous: '[[Old]]'), '[[Ana]]');
    // Plain entity text containing a comma is one link.
    expect(storedValue('Ana, Bo', ents), ['[[Ana, Bo]]']);
    expect(storedValue('Ana', ent, previous: ['[[X]]']), ['[[Ana]]']);
    expect(storedValue('[[Ana]]', ent), '[[Ana]]');
  });

  test('stored values round trip to the exact cell text', () {
    for (final (value, column, previous) in <(String, TableColumn, Object?)>[
      ('hi', text, null),
      ('12', num_, null),
      ('12', num_, '7'),
      ('03', num_, null),
      ('true', chk, null),
      ('yes', chk, 'no'),
      ('a, b', multi, null),
      ('x, y', text, ['p']),
      ('Ana, Bo', ents, null),
      ('Ana', ent, '[[Old]]'),
    ]) {
      expect(
        cellText(storedValue(value, column, previous: previous), column),
        value,
      );
    }
  });

  group('entityLinks', () {
    test('empty text gives no links', () {
      expect(entityLinks(''), isEmpty);
      expect(entityLinks('   '), isEmpty);
    });

    test('parses an id and label', () {
      expect(
        entityLinks('[[f4a45b50b8cb4539|Northwind Labs]]'),
        equals([(target: 'f4a45b50b8cb4539', label: 'Northwind Labs')]),
      );
    });

    test('parses a target without a label', () {
      expect(entityLinks('[[Ana]]'), equals([(target: 'Ana', label: null)]));
    });

    test('only the first pipe separates target and label', () {
      expect(
        entityLinks('[[id1|News | Site]]'),
        equals([(target: 'id1', label: 'News | Site')]),
      );
    });

    test('parses several links regardless of separating text', () {
      expect(
        entityLinks('[[a|Smith, John]], [[b|Acme]]'),
        equals([
          (target: 'a', label: 'Smith, John'),
          (target: 'b', label: 'Acme'),
        ]),
      );
      expect(
        entityLinks('[[a]][[b]]'),
        equals([(target: 'a', label: null), (target: 'b', label: null)]),
      );
    });

    test('plain text is one trimmed target and is never split', () {
      expect(
        entityLinks('Smith, John'),
        equals([(target: 'Smith, John', label: null)]),
      );
      expect(
        entityLinks(' f4a45b50b8cb4539 '),
        equals([(target: 'f4a45b50b8cb4539', label: null)]),
      );
    });

    test('trims spaces around target and label', () {
      expect(
        entityLinks('[[ id1 | A B ]]'),
        equals([(target: 'id1', label: 'A B')]),
      );
    });

    test('empty label is null and empty target is skipped', () {
      expect(entityLinks('[[id1|]]'), equals([(target: 'id1', label: null)]));
      expect(entityLinks('[[|x]]'), isEmpty);
    });
  });

  group('entityLinkText', () {
    test('cleans titles and produces parseable note links', () {
      final results = [
        (title: 'Northwind Labs', expected: '[[id1|Northwind Labs]]'),
        (title: 'News | Site, daily', expected: '[[id1|News | Site, daily]]'),
        (title: 'A [x] B', expected: '[[id1|A (x) B]]'),
        (title: 'the `ls` tool', expected: "[[id1|the 'ls' tool]]"),
        (title: 'a // b', expected: '[[id1|a / b]]'),
        (title: 'https://x.y', expected: '[[id1|https:/x.y]]'),
        (title: ' A\n\tB ', expected: '[[id1|A B]]'),
        (title: ' \n\t ', expected: '[[id1]]'),
      ];

      for (final result in results) {
        final link = entityLinkText('id1', result.title);
        expect(link, result.expected);
        expect(entityLinks(link).single.target, 'id1');
      }
    });
  });

  group('entityDisplay', () {
    test('shows link labels and falls back to targets', () {
      expect(entityDisplay('[[id1|Northwind Labs]]'), 'Northwind Labs');
      expect(
        entityDisplay('[[a|Smith, John]], [[b|Acme]]'),
        'Smith, John, Acme',
      );
      expect(entityDisplay('[[Ana]]'), 'Ana');
    });

    test('shows trimmed plain text', () {
      expect(entityDisplay(' Ana '), 'Ana');
      expect(entityDisplay(''), '');
    });
  });

  group('entity cells with a resolver', () {
    ({String id, String title})? r(String target) => switch (target) {
      'id1' || 'Ana' || 'ana' => (id: 'id1', title: 'Ana Silva'),
      'id2' || 'Acme, Inc.' => (id: 'id2', title: 'Acme, Inc.'),
      _ => null,
    };

    test('resolves links and plain targets to live titles', () {
      expect(cellText('[[Ana]]', ent, resolve: r), '[[id1|Ana Silva]]');
      expect(
        cellText('[[id1|Old Name]]', ent, resolve: r),
        '[[id1|Ana Silva]]',
      );
      expect(cellText('ana', ent, resolve: r), '[[id1|Ana Silva]]');
      expect(cellText('id2', ent, resolve: r), '[[id2|Acme, Inc.]]');
      expect(
        cellText(['[[id1|x]]', 'Acme, Inc.'], ents, resolve: r),
        '[[id1|Ana Silva]], [[id2|Acme, Inc.]]',
      );
    });

    test('keeps unresolved values as written', () {
      expect(cellText('[[Nobody]]', ent, resolve: r), '[[Nobody]]');
      expect(cellText('[[zz|Label]]', ent, resolve: r), '[[zz|Label]]');
      expect(cellText('Nobody', ent, resolve: r), '[[Nobody]]');
    });

    test('handles empty values and ignores resolver on other columns', () {
      expect(cellText(null, ent, resolve: r), '');
      expect(cellText([], ents, resolve: r), '');
      expect(cellText('[[Ana]]', ent), 'Ana');
      expect(cellText('[[Ana]]', text, resolve: r), '[[Ana]]');
    });

    test('stores resolved link text without losing labels', () {
      expect(storedValue('[[id1|Ana Silva]]', ent), '[[id1|Ana Silva]]');
      expect(storedValue('[[id1|Ana Silva]], [[id2|Acme, Inc.]]', ents), [
        '[[id1|Ana Silva]]',
        '[[id2|Acme, Inc.]]',
      ]);
      expect(storedValue('[[id1|Ana Silva]]', ents), ['[[id1|Ana Silva]]']);
      expect(storedValue('[[id1|Ana Silva]]', ent, previous: ['[[x]]']), [
        '[[id1|Ana Silva]]',
      ]);
      expect(storedValue('Smith, John', ent), '[[Smith, John]]');
      expect(storedValue('Smith, John', ents), ['[[Smith, John]]']);
      expect(storedValue('[[id1|A]], [[id2|B]]', ent), '[[id1|A]]');
      expect(identical(storedValue('', ents), removeProperty), isTrue);
    });

    test('resolved display is a round trip after storage', () {
      final cases = <(String, TableColumn)>[
        ('[[Ana]]', ent),
        ('[[id1|Old Name]]', ent),
        ('ana', ent),
        ('id2', ent),
        (['[[id1|x]]', 'Acme, Inc.'].join(', '), ents),
      ];
      for (final (value, column) in cases) {
        final display = cellText(value, column, resolve: r);
        expect(
          cellText(storedValue(display, column), column, resolve: r),
          display,
        );
      }
    });
  });
  test('link text with no usable link removes the property', () {
    expect(storedValue('[[|x]]', ents), removeProperty);
    expect(storedValue('[[|x]]', ent), removeProperty);
  });

  group('linkAdded', () {
    test('adds a link to an empty cell', () {
      expect(linkAdded('', ents, 'id1', 'Acme'), '[[id1|Acme]]');
      expect(linkAdded('', ent, 'id1', 'Acme'), '[[id1|Acme]]');
    });

    test('appends to a multiple link cell', () {
      expect(
        linkAdded('[[id1|Acme]]', ents, 'id2', 'Beta, Inc.'),
        '[[id1|Acme]], [[id2|Beta, Inc.]]',
      );
    });

    test('refreshes an existing link label without adding a duplicate', () {
      expect(
        linkAdded('[[id1|Old]], [[id2|B]]', ents, 'id1', 'Acme'),
        '[[id1|Acme]], [[id2|B]]',
      );
    });

    test('replaces the link in a single link cell', () {
      expect(linkAdded('[[id1|Acme]]', ent, 'id2', 'Beta'), '[[id2|Beta]]');
    });

    test('cleans the title label', () {
      expect(linkAdded('', ent, 'id9', 'A [x]'), '[[id9|A (x)]]');
    });

    test('keeps unresolved links written as they were', () {
      expect(
        linkAdded('[[Nobody]]', ents, 'id1', 'Acme'),
        '[[Nobody]], [[id1|Acme]]',
      );
    });
  });

  group('changedLinks', () {
    Object? changed(
      Object? stored,
      String before,
      String after, [
      TableColumn? column,
    ]) => changedLinks(stored, column ?? ents, before: before, after: after);

    test('keeps a link the field did not show yet', () {
      const stored = ['[[a|A]]', '[[b|B]]'];
      expect(changed(stored, '[[a|A]]', ''), ['[[b|B]]']);
      expect(changed(stored, '[[a|A]]', '[[a|A]], [[c|C]]'), [
        '[[a|A]]',
        '[[b|B]]',
        '[[c|C]]',
      ]);
    });

    test('adds no link twice and brings back none that is gone', () {
      expect(changed(['[[a|A]]', '[[b|B]]'], '', '[[b|B]]'), [
        '[[a|A]]',
        '[[b|B]]',
      ]);
      expect(
        changed(['[[a|A]]'], '[[a|A]], [[b|B]]', '[[a|A]], [[b|B]], [[c|C]]'),
        ['[[a|A]]', '[[c|C]]'],
      );
    });

    test('keeps the words after a link and a name beside it', () {
      expect(
        changed(
          'Anna, [[a|A, Jr]] divorced 2015, [[b|B]]',
          '[[a|A, Jr]], [[b|B]]',
          '[[a|A, Jr]]',
        ),
        ['Anna', '[[a|A, Jr]] divorced 2015'],
      );
      const years = '[[a|A]] married 1998, divorced 2015';
      expect(changed('$years, Anna', '[[a|A]]', '[[a|A]], [[b|B]]'), [
        years,
        'Anna',
        '[[b|B]]',
      ]);
      const partner = {'person': '[[c|C]]', 'status': 'divorced'};
      expect(changed([years, partner], '[[a|A]], [[c|C]]', '[[c|C]]'), [
        partner,
      ]);
    });

    test('knows a link by its id when the note writes the title', () {
      expect(
        changedLinks(
          ['[[Acme]]', 'Beta'],
          ents,
          before: '[[id1|Acme]], [[id2|Beta]]',
          after: '[[id2|Beta]]',
          resolve: (target) => switch (target) {
            'Acme' || 'id1' => (id: 'id1', title: 'Acme'),
            'Beta' || 'id2' => (id: 'id2', title: 'Beta'),
            _ => null,
          },
        ),
        ['Beta'],
      );
    });

    test('a field for one link takes the new one, removes only its own', () {
      expect(changed('[[b|B]]', '[[a|A]]', '[[c|C]]', ent), '[[c|C]]');
      expect(changed('[[b|B]]', '[[a|A]]', '', ent), '[[b|B]]');
      expect(changed('[[a|A]]', '[[a|A]]', '', ent), removeProperty);
    });
  });

  group('linkRemoved', () {
    test('removes a matching link', () {
      expect(linkRemoved('[[id1|Acme]], [[id2|Beta]]', 'id1'), '[[id2|Beta]]');
    });

    test('removing the only link gives empty text', () {
      expect(linkRemoved('[[id1|Acme]]', 'id1'), '');
    });

    test('keeps links when target is absent', () {
      expect(linkRemoved('[[id1|Acme]]', 'id2'), '[[id1|Acme]]');
    });

    test('matches a title target', () {
      expect(linkRemoved('[[Nobody]], [[id1|Acme]]', 'Nobody'), '[[id1|Acme]]');
    });
  });

  test('values that hold a comma stay whole', () {
    const column = TableColumn(
      'address',
      ColumnType.multiSelect,
      multiple: true,
    );
    const held = ['Rua X, 12', 'Rua Y, 3'];
    final text = cellText(held, column);
    expect(splitMultiSelect(text), held);
    expect(storedValue(text, column, previous: held), held);
    expect(splitMultiSelect(cellText(['Rua X, 12'], column)), ['Rua X, 12']);
    expect(splitMultiSelect(cellText('Rua X, 12', column)), ['Rua X, 12']);
  });
}
