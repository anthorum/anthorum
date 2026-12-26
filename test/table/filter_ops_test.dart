import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/table/filter_ops.dart';
import 'package:anthorum_core/table.dart';

void main() {
  const data = TableData(
    title: 'People',
    columns: [
      TableColumn('Role', ColumnType.text),
      TableColumn('Job', ColumnType.text, label: 'Job'),
      TableColumn('Qty', ColumnType.number),
      TableColumn('Name', ColumnType.text),
      TableColumn('Count', ColumnType.number),
    ],
    rows: [],
  );
  const labeledData = TableData(
    title: 'People',
    columns: [TableColumn('Role', ColumnType.text, label: 'Job')],
    rows: [],
  );

  test('filterOpsFor returns operations supported by each column type', () {
    expect(filterOpsFor(ColumnType.text), [
      FilterOp.contains,
      FilterOp.equals,
      FilterOp.isEmpty,
      FilterOp.isNotEmpty,
    ]);
    expect(filterOpsFor(ColumnType.number), [
      FilterOp.equals,
      FilterOp.gt,
      FilterOp.gte,
      FilterOp.lt,
      FilterOp.lte,
      FilterOp.isEmpty,
      FilterOp.isNotEmpty,
    ]);
    expect(filterOpsFor(ColumnType.date), [
      FilterOp.on,
      FilterOp.before,
      FilterOp.after,
      FilterOp.withinDays,
      FilterOp.isEmpty,
      FilterOp.isNotEmpty,
    ]);
    expect(filterOpsFor(ColumnType.checkbox), [
      FilterOp.isTrue,
      FilterOp.isFalse,
    ]);
    for (final type in [ColumnType.select, ColumnType.multiSelect]) {
      expect(filterOpsFor(type), [
        FilterOp.anyOf,
        FilterOp.isEmpty,
        FilterOp.isNotEmpty,
      ]);
    }
    expect(filterOpsFor(ColumnType.entity), [
      FilterOp.linksTo,
      ...filterOpsFor(ColumnType.text),
    ]);
    for (final type in [
      ColumnType.relation,
      ColumnType.url,
      ColumnType.email,
    ]) {
      expect(filterOpsFor(type), filterOpsFor(ColumnType.text));
    }
  });

  test('filter operation labels and value requirements', () {
    const labels = {
      FilterOp.isEmpty: 'is empty',
      FilterOp.isNotEmpty: 'is not empty',
      FilterOp.contains: 'contains',
      FilterOp.equals: 'is',
      FilterOp.anyOf: 'is any of',
      FilterOp.gt: '>',
      FilterOp.gte: '≥',
      FilterOp.lt: '<',
      FilterOp.lte: '≤',
      FilterOp.before: 'is before',
      FilterOp.after: 'is after',
      FilterOp.on: 'is',
      FilterOp.withinDays: 'is within days',
      FilterOp.isTrue: 'is checked',
      FilterOp.isFalse: 'is unchecked',
    };
    for (final entry in labels.entries) {
      expect(filterOpLabel(entry.key), entry.value);
      expect(
        filterOpNeedsValue(entry.key),
        ![
          FilterOp.isEmpty,
          FilterOp.isNotEmpty,
          FilterOp.isTrue,
          FilterOp.isFalse,
        ].contains(entry.key),
      );
    }
  });

  test(
    'describeCondition uses column titles and falls back to field names',
    () {
      expect(
        describeCondition(
          const FilterCondition('Role', FilterOp.equals, 'Engineer'),
          data,
        ),
        'Role is Engineer',
      );
      expect(
        describeCondition(
          const FilterCondition('Role', FilterOp.equals, 'Engineer'),
          labeledData,
        ),
        'Job is Engineer',
      );
      expect(
        describeCondition(
          const FilterCondition('Role', FilterOp.anyOf, ['Engineer']),
          data,
        ),
        'Role is Engineer',
      );
      expect(
        describeCondition(
          const FilterCondition('Role', FilterOp.anyOf, ['Engineer', 'Editor']),
          data,
        ),
        'Role is any of Engineer, Editor',
      );
      expect(
        describeCondition(
          const FilterCondition('Role', FilterOp.anyOf, ['Engineer']),
          labeledData,
        ),
        'Job is Engineer',
      );
      expect(
        () => describeCondition(
          const FilterCondition('Role', FilterOp.anyOf, []),
          data,
        ),
        returnsNormally,
      );
      expect(filterOpLabel(FilterOp.anyOf), 'is any of');
      expect(
        describeCondition(
          const FilterCondition('Role', FilterOp.anyOf, ['a', 'b']),
          data,
        ),
        'Role is any of a, b',
      );
      expect(
        describeCondition(
          const FilterCondition('Role', FilterOp.isEmpty),
          data,
        ),
        'Role is empty',
      );
      expect(
        describeCondition(const FilterCondition('Qty', FilterOp.gt, 5), data),
        'Qty > 5',
      );
      expect(
        describeCondition(
          const FilterCondition('Gone', FilterOp.equals, 'x'),
          data,
        ),
        'Gone is x',
      );
    },
  );

  test('a linksTo condition is listed with its remove button', () {
    const links = FilterCondition('Role', FilterOp.linksTo, 'o1');
    expect(isEditableFilter(links), isTrue);
    expect(conditionsOf(links), [same(links)]);
    expect(describeCondition(links, data), 'Role links to o1');
  });

  test('conditionsOf and filterFrom handle editable flat AND filters', () {
    const a = FilterCondition('Role', FilterOp.equals, 'Engineer');
    const b = FilterCondition('Qty', FilterOp.gt, 5);
    expect(conditionsOf(null), isEmpty);
    expect(isEditableFilter(null), isTrue);
    expect(conditionsOf(a), [same(a)]);
    expect(isEditableFilter(a), isTrue);
    expect(conditionsOf(const FilterGroup([a, b])), [same(a), same(b)]);
    expect(isEditableFilter(const FilterGroup([a, b])), isTrue);
    expect(conditionsOf(const FilterGroup([a, b], any: true)), isEmpty);
    expect(isEditableFilter(const FilterGroup([a, b], any: true)), isFalse);
    expect(
      conditionsOf(
        const FilterGroup([
          a,
          FilterGroup([b]),
        ]),
      ),
      isEmpty,
    );
    expect(
      isEditableFilter(
        const FilterGroup([
          a,
          FilterGroup([b]),
        ]),
      ),
      isFalse,
    );

    expect(filterFrom([]), isNull);
    expect(identical(filterFrom([a]), a), isTrue);
    final combined = filterFrom([a, b])! as FilterGroup;
    expect(combined.any, isFalse);
    expect(combined.toJson(), const FilterGroup([a, b]).toJson());
  });

  test('describeSort names fields and direction using column types', () {
    expect(describeSort([], data), 'Sort: none');
    expect(describeSort(const [SortKey('Name')], data), 'Sort: Name, A to Z');
    expect(
      describeSort(const [SortKey('Name', ascending: false)], data),
      'Sort: Name, Z to A',
    );
    expect(describeSort(const [SortKey('Count')], data), 'Sort: Count, 1 to 9');
    expect(
      describeSort(const [SortKey('Count', ascending: false)], data),
      'Sort: Count, 9 to 1',
    );
    expect(
      describeSort(const [SortKey('Name'), SortKey('Count')], data),
      'Sort: Name, A to Z, then Count, 1 to 9',
    );
  });
}
