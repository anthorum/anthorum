import 'dart:convert';

import 'package:test/test.dart';
import 'package:anthorum_core/table.dart';

void main() {
  group('table model', () {
    test('column metadata defaults and title', () {
      const column = TableColumn('org', ColumnType.entity);
      expect(column.label, isNull);
      expect(column.multiple, isFalse);
      expect(column.range, isNull);
      expect(column.title, 'org');
    });

    test('column metadata can be set', () {
      const column = TableColumn(
        'org',
        ColumnType.entity,
        label: 'Organization',
        multiple: true,
        range: 'organization',
      );
      expect(column.title, 'Organization');
      expect(column.multiple, isTrue);
      expect(column.range, 'organization');
    });

    test('row metadata defaults and locks', () {
      const data = TableData(title: '', columns: [], rows: []);
      expect(data.rowPaths, isEmpty);
      expect(data.lockedRows, isEmpty);
      expect(data.isLocked(0), isFalse);
      const locked = TableData(
        title: '',
        columns: [],
        rows: [],
        lockedRows: {1: 'pack'},
      );
      expect(locked.isLocked(1), isTrue);
      expect(locked.isLocked(0), isFalse);
    });

    test('entity type survives settings JSON round trip', () {
      final settings = TableSettings(types: {'org': ColumnType.entity});
      final decoded = TableSettings.fromJson(
        jsonDecode(jsonEncode(settings.toJson())),
      );
      expect(decoded.types, settings.types);
    });
  });

  group('table structure fields', () {
    test('structure fields default to empty values', () {
      const data = TableData(title: '', columns: [], rows: []);
      expect(data.merges, isEmpty);
      expect(data.fixedRows, isEmpty);
      expect(data.namesRow, 0);
      expect(data.richSources, isEmpty);
    });

    test('returns supplied structure fields', () {
      const data = TableData(
        title: '',
        columns: [],
        rows: [],
        merges: [TableMerge(row: 1, column: 0, rowSpan: 2, colSpan: 1)],
        fixedRows: {3: 'Footer'},
        namesRow: 1,
        richSources: {
          0: {2: '#strong[x]'},
        },
      );
      final merge = data.merges.single;
      expect(merge.row, 1);
      expect(merge.column, 0);
      expect(merge.rowSpan, 2);
      expect(merge.colSpan, 1);
      expect(data.fixedRows[3], 'Footer');
      expect(data.namesRow, 1);
      expect(data.richSources[0]![2], '#strong[x]');
    });

    test('maps rows around the names row', () {
      const withNamesRow = TableData(
        title: '',
        columns: [],
        rows: [],
        namesRow: 1,
      );
      expect(withNamesRow.gridRow(0), 0);
      expect(withNamesRow.gridRow(1), 2);
      expect(withNamesRow.gridRow(2), 3);

      const defaults = TableData(title: '', columns: [], rows: []);
      expect(defaults.gridRow(0), 1);
      expect(defaults.gridRow(4), 5);
    });

    test('table changes can name an added or deleted column', () {
      const added = TableChanges(addedColumn: 2);
      expect(added.addedColumn, 2);
      expect(added.deletedColumn, isNull);

      const deleted = TableChanges(deletedColumn: 1);
      expect(deleted.deletedColumn, 1);

      const empty = TableChanges();
      expect(empty.addedColumn, isNull);
      expect(empty.deletedColumn, isNull);
      expect(empty.isEmpty, isTrue);
    });
  });

  group('TableSettings', () {
    test('uses the table settings sidecar path', () {
      expect(
        TableSettings.sidecarPath('assets/a.csv'),
        'assets/a.csv.table.json',
      );
    });

    test('serializes version 1 and round-trips every setting', () {
      final settings = TableSettings(
        types: const {'Name': ColumnType.text, 'Course': ColumnType.select},
        options: const {
          'Course': ['Math', 'History'],
        },
        listColumns: const ['Name', 'Course'],
        sortColumn: 'Name',
        sortAscending: false,
        filters: const {
          'Course': ['Math'],
        },
      );

      final json = settings.toJson();
      expect(json['version'], 1);
      final decoded = TableSettings.fromJson(jsonDecode(jsonEncode(json)));
      expect(decoded.types, settings.types);
      expect(decoded.options, settings.options);
      expect(decoded.listColumns, settings.listColumns);
      expect(decoded.sortColumn, settings.sortColumn);
      expect(decoded.sortAscending, settings.sortAscending);
      expect(decoded.filters, settings.filters);
    });

    test('invalid or unsupported JSON produces defaults', () {
      for (final value in [
        null,
        'x',
        {'version': 99},
      ]) {
        expect(() => TableSettings.fromJson(value), returnsNormally);
        expect(TableSettings.fromJson(value).types, isEmpty);
      }
    });

    test('skips unknown column type names', () {
      final settings = TableSettings.fromJson({
        'version': 1,
        'types': {'Known': 'text', 'Unknown': 'madeUp'},
      });
      expect(settings.types, {'Known': ColumnType.text});
    });
  });

  test('read-only paths are detected', () {
    for (final path in [
      'articles/x.typ',
      'projects/pt/a.csv',
      'screenshots/s.typ',
    ]) {
      expect(tableReadOnlyPath(path), isTrue, reason: path);
    }
    for (final path in [
      'assets/a.csv',
      'notes/n.typ',
      'projects/thesis/notes/q.typ',
    ]) {
      expect(tableReadOnlyPath(path), isFalse, reason: path);
    }
  });

  test(
    'default list columns include the first three text columns and first select',
    () {
      final columns = [
        const TableColumn('First name', ColumnType.text),
        const TableColumn('Last name', ColumnType.text),
        const TableColumn('Student number', ColumnType.text),
        const TableColumn('Notes', ColumnType.text),
        const TableColumn('Course', ColumnType.select),
        const TableColumn('Status', ColumnType.select),
      ];
      expect(defaultListColumns(columns), [
        'First name',
        'Last name',
        'Student number',
        'Course',
      ]);
    },
  );

  test('empty changes are empty', () {
    expect(const TableChanges().isEmpty, isTrue);
  });
}
