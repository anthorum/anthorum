import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum/table/sidecar_view.dart';

void main() {
  test('uses the default All view and mirrors v1 settings', () {
    expect(
      viewFromSettings(const TableSettings()).toJson(),
      const DatabaseView(id: 'all', name: 'All').toJson(),
    );
    const settings = TableSettings(
      listColumns: ['A'],
      sortColumn: 'B',
      filters: {
        'S': ['x'],
      },
    );
    expect(
      viewFromSettings(settings).toJson(),
      settings.viewsOrDefault.first.toJson(),
    );
  });

  test('writes v1 representable fields and preserves other settings', () {
    const settings = TableSettings(
      types: {'A': ColumnType.number},
      options: {
        'A': ['x'],
      },
    );
    const view = DatabaseView(
      id: 'v',
      name: 'View',
      fields: ['A', 'B'],
      sort: [SortKey('A', ascending: false)],
      filter: FilterGroup([
        FilterCondition('S', FilterOp.anyOf, ['x', 'y']),
      ]),
    );
    final result = settingsWithView(settings, view);
    expect(result.listColumns, ['A', 'B']);
    expect(result.sortColumn, 'A');
    expect(result.sortAscending, isFalse);
    expect(result.filters, {
      'S': ['x', 'y'],
    });
    expect(result.types, settings.types);
    expect(result.options, settings.options);
    expect(result.views, isEmpty);
    expect(result.toJson()['version'], 1);
    // A v1 sidecar holds no view identity, so the view comes back as the default `All`.
    expect(viewFromSettings(result).toJson(), {
      ...view.toJson(),
      'id': 'all',
      'name': 'All',
    });
  });

  test(
    'clears absent sort and filter, preserves unrepresentable filter, drops extra sorts',
    () {
      const previous = TableSettings(
        sortColumn: 'Old',
        filters: {
          'Keep': ['yes'],
        },
      );
      const noSort = DatabaseView(id: 'v', name: 'View');
      final cleared = settingsWithView(previous, noSort);
      expect(cleared.sortColumn, isNull);
      expect(cleared.filters, isEmpty);
      const multipleSort = DatabaseView(
        id: 'v',
        name: 'View',
        sort: [SortKey('A', ascending: false), SortKey('B')],
      );
      expect(
        viewFromSettings(
          settingsWithView(previous, multipleSort),
        ).sort.map((s) => s.toJson()),
        [SortKey('A', ascending: false).toJson()],
      );
      const unsupported = DatabaseView(
        id: 'v',
        name: 'View',
        filter: FilterCondition('Q', FilterOp.gt, '5'),
      );
      expect(settingsWithView(previous, unsupported).filters, previous.filters);
      const unsupportedGroup = DatabaseView(
        id: 'v',
        name: 'View',
        filter: FilterGroup([
          FilterCondition('Q', FilterOp.equals, '5'),
        ], any: true),
      );
      expect(
        settingsWithView(previous, unsupportedGroup).filters,
        previous.filters,
      );
    },
  );
}
