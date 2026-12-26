import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/table/quick_filters.dart';
import 'package:anthorum_core/table.dart';

void main() {
  final now = DateTime(2026, 12, 2, 12);
  final recentMillis = now
      .subtract(const Duration(days: 2))
      .millisecondsSinceEpoch;
  final oldMillis = now
      .subtract(const Duration(days: 8))
      .millisecondsSinceEpoch;
  final data = TableData(
    title: 'People',
    columns: [
      TableColumn('Name', ColumnType.text),
      TableColumn('Organization', ColumnType.entity, label: 'Organization'),
      TableColumn('Email', ColumnType.email),
      TableColumn('Phone', ColumnType.text),
      TableColumn('Created', ColumnType.date, readOnly: true),
      TableColumn('Done', ColumnType.checkbox),
      TableColumn('Role', ColumnType.select),
      TableColumn('Tags', ColumnType.multiSelect, readOnly: true),
    ],
    rows: [
      ['Ada', 'Acme', 'ada@example.com', '', '2026-01-01', 'yes', 'Admin', 'a'],
      ['Ben', '', 'ben@example.com', '', '2026-01-02', 'no', 'Editor', 'b'],
      [
        'Cam',
        'Acme',
        'cam@example.com',
        '',
        '2026-01-03',
        'yes',
        'Viewer',
        'c',
      ],
      ['Dee', '', 'dee@example.com', '', '2026-01-04', 'no', 'Admin', 'd'],
      ['Eli', '', 'eli@example.com', '', '2026-01-05', 'yes', 'Editor', 'e'],
      ['Fox', 'Acme', '', '', '2026-01-06', 'no', 'Viewer', 'f'],
    ],
    rowModified: [recentMillis, oldMillis, recentMillis, null, null, null],
    lockedRows: {0: 'locked'},
  );

  test('offers Recent then eligible empty fields in column order', () {
    final filters = quickFilters(data, now);
    expect(
      filters.map((filter) => (filter.field, filter.label, filter.count)),
      [
        (null, 'Recent', 2),
        ('Organization', 'No organization', 3),
        ('Email', 'No email', 1),
      ],
    );
  });

  test('limits empty-field chips to the first four eligible columns', () {
    const manyEmptyFields = TableData(
      title: 'Empty fields',
      columns: [
        TableColumn('First', ColumnType.text),
        TableColumn('One', ColumnType.text),
        TableColumn('Two', ColumnType.email),
        TableColumn('Three', ColumnType.url),
        TableColumn('Four', ColumnType.relation),
        TableColumn('Five', ColumnType.text),
        TableColumn('Six', ColumnType.text),
      ],
      rows: [
        ['', '', '', '', '', '', ''],
        ['', 'x', 'x', 'x', 'x', 'x', 'x'],
      ],
    );
    expect(quickFilters(manyEmptyFields, now).map((filter) => filter.field), [
      'One',
      'Two',
      'Three',
      'Four',
    ]);
  });

  test(
    'omits Recent when modification times are absent or all older than 7 days',
    () {
      const noTimes = TableData(
        title: 'No times',
        columns: [TableColumn('Name', ColumnType.text)],
        rows: [
          ['Ada'],
        ],
      );
      final oldOnly = TableData(
        title: 'Old',
        columns: const [TableColumn('Name', ColumnType.text)],
        rows: const [
          ['Ada'],
          ['Ben'],
        ],
        rowModified: [oldMillis, null],
      );
      expect(quickFilters(noTimes, now).map((filter) => filter.label), isEmpty);
      expect(quickFilters(oldOnly, now).map((filter) => filter.label), isEmpty);
    },
  );

  test('returns rows for Recent, including locked rows', () {
    expect(quickFilterRows(data, const QuickFilter.recent(2), now), [0, 2]);
  });

  test('returns rows for an empty field and treats whitespace as empty', () {
    final withWhitespace = TableData(
      title: 'Whitespace',
      columns: const [TableColumn('Organization', ColumnType.entity)],
      rows: const [
        ['Acme'],
        [''],
        ['  '],
        ['Other'],
      ],
    );
    expect(
      quickFilterRows(
        withWhitespace,
        const QuickFilter.noField('Organization', 'No organization', 2),
        now,
      ),
      [1, 2],
    );
  });

  test('each advertised count equals the number of matching rows', () {
    for (final filter in quickFilters(data, now)) {
      expect(quickFilterRows(data, filter, now), hasLength(filter.count));
    }
  });
}
