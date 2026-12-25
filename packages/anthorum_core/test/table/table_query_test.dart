import 'dart:io';
import 'dart:convert';

import 'package:test/test.dart';
import 'package:anthorum_core/table.dart';

void main() {
  final queryData = TableData(
    title: 'Query cases',
    columns: const [
      TableColumn('Name', ColumnType.text),
      TableColumn('Qty', ColumnType.number),
      TableColumn('Due', ColumnType.date),
      TableColumn('Done', ColumnType.checkbox),
      TableColumn('Tags', ColumnType.multiSelect, options: ['a', 'b', 'c']),
      TableColumn('Status', ColumnType.select),
    ],
    rows: const [
      ['Ann', '10', '2026-12-01', 'yes', 'a, b', 'open'],
      ['Bob', '2', '2026-12-05', 'no', 'b', 'done'],
      ['Cy', '', '2026-11-20', '', '', ''],
      ['Dee', '30', '2026-12-01', 'yes', 'c', 'open'],
    ],
  );
  final today = DateTime(2026, 12, 1);

  final document = CsvDocument.parse(
    File('../../test/fixtures/students_fake.csv').readAsStringSync(),
  );
  final data = TableData(
    title: 'Students',
    columns: [
      for (var i = 0; i < document.header.length; i++)
        TableColumn(
          document.header[i],
          detectColumnType(document.rows.map((row) => row[i]).toList()),
        ),
    ],
    rows: document.rows,
  );

  group('visibleRows', () {
    test('returns all rows in file order for an empty query', () {
      expect(visibleRows(data), List<int>.generate(300, (i) => i));
    });

    test('matches all query words across a row, case-insensitively', () {
      // Row 262 is 'Ana Lopes Fernandes': both words appear in its cells too.
      expect(visibleRows(data, query: 'lopes fernandes'), [3, 12, 262]);
    });

    test('matches accents insensitively', () {
      expect(visibleRows(data, query: 'conceicao'), contains(0));
    });

    test('filters values and combines different columns with AND', () {
      expect(
        visibleRows(
          data,
          filters: {
            'Status': ['Active'],
          },
        ),
        hasLength(126),
      );
      expect(
        visibleRows(
          data,
          filters: {
            'Tags': ['erasmus'],
          },
        ),
        hasLength(65),
      );
      expect(
        visibleRows(
          data,
          filters: {
            'Scholarship holder': ['Yes'],
          },
        ),
        hasLength(37),
      );
      expect(
        visibleRows(
          data,
          filters: {
            'Status': ['Active'],
            'Scholarship holder': ['Yes'],
          },
        ),
        hasLength(15),
      );
      expect(
        visibleRows(
          data,
          filters: {
            'Status': ['Active', 'Graduated', 'Suspended'],
          },
        ),
        hasLength(300),
      );
    });

    test('sorts by typed values and keeps empty values last', () {
      final sorted = visibleRows(
        data,
        sortColumn: 'Average grade',
        ascending: false,
      );
      final grade = data.columns.indexWhere((c) => c.name == 'Average grade');
      // Rows 80, 134 and 136 share the top grade, so check the value, not the index.
      expect(data.rows[sorted.first][grade], '19.5');
      final empties = data.rows.where((row) => row[grade].isEmpty).length;
      expect(empties, greaterThan(0));
      final tail = sorted.sublist(sorted.length - empties);
      expect(tail.every((i) => data.rows[i][grade].isEmpty), isTrue);
      expect(data.rows[sorted[sorted.length - empties - 1]][grade], isNotEmpty);
    });

    test('sorts dates ascending', () {
      final sorted = visibleRows(data, sortColumn: 'Birth date');
      expect(
        data.rows[sorted.first][data.columns.indexWhere(
          (c) => c.name == 'Student number',
        )],
        '20214655',
      );
    });
  });

  group('queryRows', () {
    test('supports empty, text, exact, and multi-select filters', () {
      expect(
        queryRows(
          queryData,
          filter: const FilterCondition('Qty', FilterOp.isEmpty),
        ),
        [2],
      );
      expect(
        queryRows(
          queryData,
          filter: const FilterCondition('Tags', FilterOp.isNotEmpty),
        ),
        [0, 1, 3],
      );
      expect(
        queryRows(
          queryData,
          filter: const FilterCondition('Name', FilterOp.contains, 'an'),
        ),
        [0],
      );
      expect(
        queryRows(
          queryData,
          filter: const FilterCondition('Name', FilterOp.contains, 'AN'),
        ),
        [0],
      );
      expect(
        queryRows(
          queryData,
          filter: const FilterCondition('Status', FilterOp.equals, 'open'),
        ),
        [0, 3],
      );
      expect(
        queryRows(
          queryData,
          filter: const FilterCondition('Tags', FilterOp.equals, 'b'),
        ),
        [0, 1],
      );
    });

    test('supports anyOf, including empty anyOf', () {
      expect(
        queryRows(
          queryData,
          filter: const FilterCondition('Status', FilterOp.anyOf, [
            'done',
            'open',
          ]),
        ),
        [0, 1, 3],
      );
      expect(
        queryRows(
          queryData,
          filter: const FilterCondition('Tags', FilterOp.anyOf, ['a', 'c']),
        ),
        [0, 3],
      );
      expect(
        queryRows(
          queryData,
          filter: const FilterCondition('Status', FilterOp.anyOf, []),
        ),
        [0, 1, 2, 3],
      );
    });

    test('compares numbers', () {
      expect(
        queryRows(
          queryData,
          filter: const FilterCondition('Qty', FilterOp.gt, '5'),
        ),
        [0, 3],
      );
      expect(
        queryRows(
          queryData,
          filter: const FilterCondition('Qty', FilterOp.gte, '10'),
        ),
        [0, 3],
      );
      expect(
        queryRows(
          queryData,
          filter: const FilterCondition('Qty', FilterOp.lt, '10'),
        ),
        [1],
      );
      expect(
        queryRows(
          queryData,
          filter: const FilterCondition('Qty', FilterOp.lte, '10'),
        ),
        [0, 1],
      );
    });

    test('compares dates and uses today for withinDays', () {
      expect(
        queryRows(
          queryData,
          filter: const FilterCondition('Due', FilterOp.before, '2026-12-02'),
        ),
        [0, 2, 3],
      );
      expect(
        queryRows(
          queryData,
          filter: const FilterCondition('Due', FilterOp.after, '2026-12-01'),
        ),
        [1],
      );
      expect(
        queryRows(
          queryData,
          filter: const FilterCondition('Due', FilterOp.on, '2026-12-01'),
        ),
        [0, 3],
      );
      expect(
        queryRows(
          queryData,
          filter: const FilterCondition('Due', FilterOp.withinDays, 7),
          today: today,
        ),
        [0, 1, 3],
      );
      expect(
        queryRows(
          queryData,
          filter: const FilterCondition('Due', FilterOp.withinDays, -30),
          today: today,
        ),
        [0, 2, 3],
      );
    });

    test('matches checkbox truth values', () {
      expect(
        queryRows(
          queryData,
          filter: const FilterCondition('Done', FilterOp.isTrue),
        ),
        [0, 3],
      );
      expect(
        queryRows(
          queryData,
          filter: const FilterCondition('Done', FilterOp.isFalse),
        ),
        [1, 2],
      );
    });

    test(
      'combines groups, nested groups, empty groups, and unknown fields',
      () {
        const a = FilterCondition('Status', FilterOp.equals, 'open');
        const b = FilterCondition('Qty', FilterOp.gt, '20');
        expect(queryRows(queryData, filter: const FilterGroup([a, b])), [3]);
        expect(
          queryRows(queryData, filter: const FilterGroup([a, b], any: true)),
          [0, 3],
        );
        expect(
          queryRows(
            queryData,
            filter: const FilterGroup([
              a,
              FilterGroup([b], any: true),
            ]),
          ),
          [3],
        );
        expect(queryRows(queryData, filter: const FilterGroup([])), [
          0,
          1,
          2,
          3,
        ]);
        expect(
          queryRows(
            queryData,
            filter: const FilterCondition('Missing', FilterOp.equals, 'x'),
          ),
          [0, 1, 2, 3],
        );
      },
    );

    test(
      'sorts by multiple typed keys, leaves empty values last, and is stable',
      () {
        expect(
          queryRows(
            queryData,
            sort: const [SortKey('Status'), SortKey('Qty', ascending: false)],
          ),
          [1, 3, 0, 2],
        );
        expect(
          queryRows(queryData, sort: const [SortKey('Qty', ascending: false)]),
          [3, 0, 1, 2],
        );
        expect(queryRows(queryData, sort: const [SortKey('Due')]), [
          2,
          0,
          3,
          1,
        ]);
      },
    );

    test('combines search and filter before sorting', () {
      expect(
        queryRows(
          queryData,
          search: 'bob',
          filter: const FilterCondition('Qty', FilterOp.gt, '1'),
          sort: const [SortKey('Qty', ascending: false)],
        ),
        [1],
      );
    });
  });

  group('fixed rows and merged rows', () {
    final dataA = TableData(
      title: 'Fixed footer',
      columns: const [
        TableColumn('Name', ColumnType.text),
        TableColumn('Qty', ColumnType.text),
      ],
      rows: const [
        ['a', '3'],
        ['b', '1'],
        ['c', '2'],
        ['Total', '6'],
      ],
      fixedRows: const {3: 'Footer'},
    );

    test(
      'keeps fixed rows visible and in position during sort and filtering',
      () {
        expect(queryRows(dataA, sort: const [SortKey('Qty')]), [1, 2, 0, 3]);
        expect(
          queryRows(dataA, sort: const [SortKey('Qty', ascending: false)]),
          [0, 2, 1, 3],
        );
        expect(
          queryRows(
            dataA,
            filter: const FilterGroup([
              FilterCondition('Name', FilterOp.anyOf, ['a']),
            ]),
          ),
          [0, 3],
        );
        expect(queryRows(dataA, search: 'zzz'), [3]);
      },
    );

    test('keeps fixed header rows before movable rows', () {
      final dataB = TableData(
        title: 'Fixed header and footer',
        columns: dataA.columns,
        rows: const [
          ['x', 'y'],
          ['a', '3'],
          ['b', '1'],
          ['Total', '6'],
        ],
        fixedRows: const {0: 'Header', 3: 'Footer'},
        namesRow: 1,
      );
      expect(queryRows(dataB, sort: const [SortKey('Qty')]), [0, 2, 1, 3]);
    });

    test('disables querying for body rowspans but not other merges', () {
      final bodyRowspan = TableData(
        title: 'Body rowspan',
        columns: dataA.columns,
        rows: dataA.rows,
        merges: const [TableMerge(row: 2, column: 0, rowSpan: 2, colSpan: 1)],
        namesRow: 0,
      );
      expect(
        queryRows(bodyRowspan, sort: const [SortKey('Qty')], search: 'zzz'),
        [0, 1, 2, 3],
      );

      final fixedRowspan = TableData(
        title: 'Fixed footer rowspan',
        columns: dataA.columns,
        rows: dataA.rows,
        fixedRows: const {3: 'Footer'},
        merges: const [TableMerge(row: 4, column: 0, rowSpan: 2, colSpan: 1)],
      );
      expect(queryRows(fixedRowspan, sort: const [SortKey('Qty')]), [
        1,
        2,
        0,
        3,
      ]);

      final colspan = TableData(
        title: 'Body colspan',
        columns: dataA.columns,
        rows: dataA.rows,
        merges: const [TableMerge(row: 1, column: 0, rowSpan: 1, colSpan: 2)],
      );
      expect(queryRows(colspan, sort: const [SortKey('Qty')]), [1, 2, 0, 3]);

      final namesRowMerge = TableData(
        title: 'Names row merge',
        columns: dataA.columns,
        rows: dataA.rows,
        merges: const [TableMerge(row: 0, column: 0, rowSpan: 2, colSpan: 1)],
        namesRow: 0,
      );
      expect(queryRows(namesRowMerge, sort: const [SortKey('Qty')]), [
        1,
        2,
        0,
        3,
      ]);
    });

    test('keeps ordinary unmerged tables unchanged', () {
      final ordinary = TableData(
        title: 'Ordinary rows',
        columns: dataA.columns,
        rows: dataA.rows.sublist(0, 3),
      );
      expect(queryRows(ordinary, sort: const [SortKey('Qty')]), [1, 2, 0]);
    });
  });

  group('links to', () {
    final linkData = TableData(
      title: 'Link targets',
      columns: const [
        TableColumn('Name', ColumnType.text),
        TableColumn('Org', ColumnType.entity, multiple: true),
      ],
      rows: const [
        ['Mara', '[[id-b|Northwind Labs]]'],
        ['Jun', '[[id-a|Harbor Press]], [[id-b|Old label]]'],
        ['Teo', ''],
        ['Ines', '[[Northwind Labs]]'],
      ],
    );

    test('matches by target id rather than display label', () {
      expect(
        queryRows(
          linkData,
          filter: const FilterCondition('Org', FilterOp.linksTo, 'id-b'),
        ),
        [0, 1],
      );
    });

    test('matches a bare title target exactly', () {
      expect(
        queryRows(
          linkData,
          filter: const FilterCondition(
            'Org',
            FilterOp.linksTo,
            'Northwind Labs',
          ),
        ),
        [3],
      );
    });

    test('null and empty values match every row', () {
      expect(
        queryRows(
          linkData,
          filter: const FilterCondition('Org', FilterOp.linksTo),
        ),
        [0, 1, 2, 3],
      );
      expect(
        queryRows(
          linkData,
          filter: const FilterCondition('Org', FilterOp.linksTo, ''),
        ),
        [0, 1, 2, 3],
      );
    });

    test('matches every row when the field does not exist', () {
      expect(
        queryRows(
          linkData,
          filter: const FilterCondition('Missing', FilterOp.linksTo, 'id-b'),
        ),
        [0, 1, 2, 3],
      );
    });

    test('round trips JSON and rejects unknown operator names', () {
      const condition = FilterCondition('Org', FilterOp.linksTo, 'id-b');
      final json = {'field': 'Org', 'op': 'linksTo', 'value': 'id-b'};
      expect(condition.toJson(), json);
      expect(RowFilter.fromJson(json)!.toJson(), condition.toJson());
      expect(RowFilter.fromJson({'field': 'Org', 'op': 'zz'}), isNull);
    });
  });

  group('groupRows', () {
    test('splits multiple entity values into separate groups', () {
      final entityData = TableData(
        title: 'Entity grouping',
        columns: const [TableColumn('Part', ColumnType.entity, multiple: true)],
        // A link cell holds link text; plain text is one link and is never
        // split on a comma (W56.T3).
        rows: const [
          ['[[lab|Lab]], [[uni|Uni]]'],
          ['[[lab|Lab]]'],
          [''],
        ],
      );

      final groups = groupRows(entityData, [0, 1, 2], 'Part');
      expect(groups.map((group) => group.name), ['Lab', 'Uni', '']);
      expect(groups.map((group) => group.rows), [
        [0, 1],
        [0],
        [2],
      ]);

      final singleEntityData = TableData(
        title: 'Single entity grouping',
        columns: const [TableColumn('Part', ColumnType.entity)],
        rows: const [
          ['Lab, Uni'],
        ],
      );
      final singleGroup = groupRows(singleEntityData, [0], 'Part');
      expect(singleGroup.map((group) => group.name), ['Lab, Uni']);
      expect(singleGroup.single.rows, [0]);
    });

    test('groups multi-select and select values in sorted order', () {
      final tags = groupRows(queryData, [0, 1, 2, 3], 'Tags');
      expect(tags.map((g) => g.name), ['a', 'b', 'c', '']);
      expect(tags.map((g) => g.rows), [
        [0],
        [0, 1],
        [3],
        [2],
      ]);
      final statuses = groupRows(queryData, [0, 1, 2, 3], 'Status');
      expect(statuses.map((g) => g.name), ['done', 'open', '']);
      expect(statuses.map((g) => g.rows), [
        [1],
        [0, 3],
        [2],
      ]);
    });

    test('respects row subsets and puts unknown fields in one empty group', () {
      expect(groupRows(queryData, [3, 2], 'Status').map((g) => g.rows), [
        [3],
        [2],
      ]);
      final unknown = groupRows(queryData, [3, 1], 'Missing');
      expect(unknown.map((g) => g.name), ['']);
      expect(unknown.single.rows, [3, 1]);
    });
  });

  group('groupRows with all options', () {
    final data = TableData(
      title: 'All option grouping',
      columns: const [
        TableColumn('Name', ColumnType.text),
        TableColumn(
          'Role',
          ColumnType.select,
          options: ['Engineer', 'Designer', 'Advisor'],
        ),
        TableColumn('Tags', ColumnType.multiSelect, options: ['a', 'b']),
        TableColumn('Org', ColumnType.entity),
      ],
      rows: const [
        ['Mara', 'Engineer', 'a', '[[o1|Acme]]'],
        ['Teo', '', '', ''],
        ['Ines', 'Other', 'a, c', '[[o1|Acme]]'],
      ],
    );

    test('includes unused select options and puts empty last', () {
      final groups = groupRows(data, [0, 1, 2], 'Role', allOptions: true);
      expect(groups.map((group) => group.name), [
        'Engineer',
        'Designer',
        'Advisor',
        'Other',
        '',
      ]);
      expect(groups.map((group) => group.rows), [
        [0],
        [],
        [],
        [2],
        [1],
      ]);

      final noEmptyRows = groupRows(data, [0, 2], 'Role', allOptions: true);
      expect(noEmptyRows.last.name, '');
      expect(noEmptyRows.last.rows, isEmpty);
    });

    test('includes unused multi-select options and observed extra values', () {
      final groups = groupRows(data, [0, 1, 2], 'Tags', allOptions: true);
      expect(groups.map((group) => group.name), ['a', 'b', 'c', '']);
      expect(groups.map((group) => group.rows), [
        [0, 2],
        [],
        [2],
        [1],
      ]);
    });

    test('groups entity links by target and includes empty', () {
      final groups = groupRows(data, [0, 1, 2], 'Org', allOptions: true);
      expect(groups.map((group) => group.name), ['Acme', '']);
      expect(groups.map((group) => group.key), ['o1', '']);
      expect(groups.map((group) => group.rows), [
        [0, 2],
        [1],
      ]);
    });

    test('keeps observed groups only when allOptions is false', () {
      final groups = groupRows(data, [0, 2], 'Role');
      expect(groups.map((group) => group.name), ['Engineer', 'Other']);
    });
  });

  group('grouping by a link field', () {
    final linkData = TableData(
      title: 'Link grouping',
      columns: const [
        TableColumn('Name', ColumnType.text),
        TableColumn('Org', ColumnType.entity, multiple: true),
        TableColumn('Boss', ColumnType.entity),
      ],
      rows: const [
        ['Mara', '[[id-b|Northwind Labs]]', '[[p1|Ana]]'],
        ['Jun', '[[id-a|Harbor Press]], [[id-c|Quill, Guild]]', ''],
        ['Teo', '', '[[p1|Ana]]'],
        ['Ines', '[[id-b|Northwind Labs]]', '[[Nobody]]'],
      ],
    );

    test('groups multiple links by target and displays their labels', () {
      final groups = groupRows(linkData, [0, 1, 2, 3], 'Org');
      expect(groups.map((group) => group.name), [
        'Harbor Press',
        'Northwind Labs',
        'Quill, Guild',
        '',
      ]);
      expect(groups.map((group) => group.key), ['id-a', 'id-b', 'id-c', '']);
      expect(groups.map((group) => group.rows), [
        [1],
        [0, 3],
        [1],
        [2],
      ]);
    });

    test('groups single links by target and displays their labels', () {
      final groups = groupRows(linkData, [0, 1, 2, 3], 'Boss');
      expect(groups.map((group) => group.name), ['Ana', 'Nobody', '']);
      expect(groups.map((group) => group.key), ['p1', 'Nobody', '']);
      expect(groups.map((group) => group.rows), [
        [0, 2],
        [3],
        [1],
      ]);
    });

    test('uses the first label for repeated targets', () {
      final data = TableData(
        title: 'Repeated link target',
        columns: const [TableColumn('Boss', ColumnType.entity)],
        rows: const [
          ['[[p1|Ana]]'],
          ['[[p1|Anastasia]]'],
        ],
      );
      final groups = groupRows(data, [0, 1], 'Boss');
      expect(groups.map((group) => group.name), ['Ana']);
      expect(groups.map((group) => group.key), ['p1']);
      expect(groups.single.rows, [0, 1]);
    });

    test('keeps name as the key for non-entity columns', () {
      final groups = groupRows(linkData, [0, 1, 2, 3], 'Name');
      expect(
        groups.map((group) => group.key),
        groups.map((group) => group.name),
      );
    });
  });

  group('link cells', () {
    final linkData = TableData(
      title: 'Link cells',
      columns: const [
        TableColumn('Name', ColumnType.text),
        TableColumn('Org', ColumnType.entity, multiple: true),
      ],
      rows: const [
        ['Mara', '[[id-b|Northwind Labs]]'],
        ['Jun', '[[id-a|Harbor Press]], [[id-c|Quill, Guild]]'],
        ['Teo', ''],
        ['Ines', '[[id-z|acme]]'],
      ],
    );

    test('searches titles and never link ids', () {
      expect(queryRows(linkData, search: 'northwind'), [0]);
      expect(queryRows(linkData, search: 'id-b'), isEmpty);
    });

    test('contains and equals use link titles', () {
      expect(
        queryRows(
          linkData,
          filter: const FilterCondition('Org', FilterOp.contains, 'press'),
        ),
        [1],
      );
      expect(
        queryRows(
          linkData,
          filter: const FilterCondition('Org', FilterOp.contains, 'id-a'),
        ),
        isEmpty,
      );
      expect(
        queryRows(
          linkData,
          filter: const FilterCondition(
            'Org',
            FilterOp.equals,
            'Northwind Labs',
          ),
        ),
        [0],
      );
      expect(
        queryRows(
          linkData,
          filter: const FilterCondition('Org', FilterOp.equals, 'Quill, Guild'),
        ),
        [1],
      );
    });

    test('anyOf and emptiness use link presence and titles', () {
      expect(
        queryRows(
          linkData,
          filter: const FilterCondition('Org', FilterOp.anyOf, [
            'Harbor Press',
            'acme',
          ]),
        ),
        [1, 3],
      );
      expect(
        queryRows(
          linkData,
          filter: const FilterCondition('Org', FilterOp.isEmpty),
        ),
        [2],
      );
      expect(
        queryRows(
          linkData,
          filter: const FilterCondition('Org', FilterOp.isNotEmpty),
        ),
        [0, 1, 3],
      );
    });

    test('sorts by shown titles case-insensitively with empty last', () {
      expect(queryRows(linkData, sort: [const SortKey('Org')]), [3, 1, 0, 2]);
    });

    test('treats link-like text in a non-entity column as plain text', () {
      final plainTextData = TableData(
        title: 'Plain text',
        columns: const [TableColumn('Text', ColumnType.text)],
        rows: const [
          ['[[x|y]]'],
          ['ordinary'],
        ],
      );
      expect(queryRows(plainTextData, search: 'x'), [0]);
    });
  });

  group('movedCell', () {
    const text = TableColumn('Text', ColumnType.text);
    const select = TableColumn('Role', ColumnType.select);
    const checkbox = TableColumn('Done', ColumnType.checkbox);
    const multiSelect = TableColumn('Tags', ColumnType.multiSelect);
    const entity = TableColumn('Org', ColumnType.entity);
    const multipleEntity = TableColumn(
      'Orgs',
      ColumnType.entity,
      multiple: true,
    );

    test('replaces select and text values with the target key', () {
      expect(
        movedCell('Engineer', select, fromKey: 'Engineer', toKey: 'Designer'),
        'Designer',
      );
      expect(movedCell('Engineer', text, fromKey: 'Engineer', toKey: ''), '');
    });

    test('replaces checkbox value with the target key', () {
      expect(
        movedCell('true', checkbox, fromKey: 'true', toKey: 'false'),
        'false',
      );
    });

    test(
      'replaces multi-select values and handles empty or existing targets',
      () {
        expect(
          movedCell('a, b', multiSelect, fromKey: 'a', toKey: 'c'),
          'c, b',
        );
        expect(movedCell('a, b', multiSelect, fromKey: 'a', toKey: 'b'), 'b');
        expect(movedCell('a, b', multiSelect, fromKey: 'a', toKey: ''), 'b');
        expect(movedCell('', multiSelect, fromKey: '', toKey: 'a'), 'a');
        expect(movedCell('b', multiSelect, fromKey: '', toKey: 'a'), 'b, a');
      },
    );

    test('updates a single entity link and its shown label', () {
      expect(
        movedCell(
          '[[o1|Acme]]',
          entity,
          fromKey: 'o1',
          toKey: 'o2',
          toName: 'Beta, Inc.',
        ),
        '[[o2|Beta, Inc.]]',
      );
      expect(movedCell('[[o1|Acme]]', entity, fromKey: 'o1', toKey: ''), '');
    });

    test('updates multiple entity links without duplicates', () {
      final moved = movedCell(
        '[[o1|Acme]], [[o3|Core]]',
        multipleEntity,
        fromKey: 'o1',
        toKey: 'o2',
        toName: 'Beta',
      );
      expect(entityLinks(moved).map((link) => link.target).toSet(), {
        'o2',
        'o3',
      });
      expect(entityLinks(moved), hasLength(2));
      expect(
        entityLinks(
          movedCell(
            '[[o1|Acme]], [[o3|Core]]',
            multipleEntity,
            fromKey: 'o1',
            toKey: 'o3',
          ),
        ).map((link) => link.target),
        ['o3'],
      );
      expect(
        entityLinks(
          movedCell(
            '[[o1|Acme]], [[o3|Core]]',
            multipleEntity,
            fromKey: 'o1',
            toKey: '',
          ),
        ).map((link) => link.target),
        ['o3'],
      );
    });

    test('keeps text unchanged when the group key does not change', () {
      for (final column in [
        text,
        select,
        checkbox,
        multiSelect,
        entity,
        multipleEntity,
      ]) {
        const value = 'unchanged';
        expect(
          movedCell(value, column, fromKey: 'same', toKey: 'same'),
          value,
          reason: column.type.name,
        );
      }
    });
  });

  group('filter and sort JSON', () {
    test('round trips supported shapes and rejects unknown data', () {
      const condition = FilterCondition('Qty', FilterOp.gt, '5');
      const group = FilterGroup([
        condition,
        FilterGroup([FilterCondition('Status', FilterOp.equals, 'open')]),
      ], any: true);
      const sort = SortKey('Qty', ascending: false);

      expect(
        RowFilter.fromJson(condition.toJson())!.toJson(),
        condition.toJson(),
      );
      expect(RowFilter.fromJson(group.toJson())!.toJson(), group.toJson());
      expect(SortKey.fromJson(sort.toJson())!.toJson(), sort.toJson());
      expect(
        jsonEncode(condition.toJson()),
        '{"field":"Qty","op":"gt","value":"5"}',
      );
      expect(
        jsonEncode(group.toJson()),
        '{"any":true,"items":[{"field":"Qty","op":"gt","value":"5"},{"any":false,"items":[{"field":"Status","op":"equals","value":"open"}]}]}',
      );
      expect(RowFilter.fromJson({'op': 'nope', 'field': 'x'}), isNull);
      expect(RowFilter.fromJson('junk'), isNull);
    });
  });

  group('rowsToTsv', () {
    test('writes header and rows separated by tabs and newlines', () {
      expect(
        rowsToTsv(
          ['Name', 'Age'],
          [
            ['Ada', '36'],
            ['Lin', '24'],
          ],
        ),
        'Name\tAge\nAda\t36\nLin\t24',
      );
    });

    test('quotes cells with tabs, newlines, or quotes and doubles quotes', () {
      expect(
        rowsToTsv(
          ['A', 'B', 'C'],
          [
            ['has\ttab', 'has\nline', 'say "hi"'],
          ],
        ),
        'A\tB\tC\n"has\ttab"\t"has\nline"\t"say ""hi"""',
      );
    });
  });
}
