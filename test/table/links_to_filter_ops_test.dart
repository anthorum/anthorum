import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/table/filter_ops.dart';
import 'package:anthorum_core/table.dart';

const _data = TableData(
  title: 'People',
  columns: [
    TableColumn('Name', ColumnType.text),
    TableColumn(
      'organization',
      ColumnType.entity,
      label: 'Organization',
      multiple: true,
    ),
    TableColumn('Age', ColumnType.number),
  ],
  rows: [
    ['Ana', '[[o1|Northwind Labs]]', '30'],
    ['Bo', '[[o2|Quill Guild]], [[o3|Harbor Press]]', '41'],
    ['Cal', '', '25'],
  ],
);

void main() {
  test('entity filter operators include linksTo and preserve other types', () {
    expect(filterOpsFor(ColumnType.entity), [
      FilterOp.linksTo,
      FilterOp.contains,
      FilterOp.equals,
      FilterOp.isEmpty,
      FilterOp.isNotEmpty,
    ]);
    expect(filterOpsFor(ColumnType.text), [
      FilterOp.contains,
      FilterOp.equals,
      FilterOp.isEmpty,
      FilterOp.isNotEmpty,
    ]);
    for (final type in [ColumnType.select, ColumnType.multiSelect]) {
      expect(filterOpsFor(type), [
        FilterOp.anyOf,
        FilterOp.isEmpty,
        FilterOp.isNotEmpty,
      ]);
    }
    for (final type in [
      ColumnType.relation,
      ColumnType.url,
      ColumnType.email,
    ]) {
      expect(filterOpsFor(type), filterOpsFor(ColumnType.text));
    }
  });

  test('linksTo descriptions resolve link labels and fall back to ids', () {
    expect(
      describeCondition(
        const FilterCondition('organization', FilterOp.linksTo, 'o1'),
        _data,
      ),
      'Organization links to Northwind Labs',
    );
    expect(
      describeCondition(
        const FilterCondition('organization', FilterOp.linksTo, 'o3'),
        _data,
      ),
      'Organization links to Harbor Press',
    );
    expect(
      describeCondition(
        const FilterCondition('organization', FilterOp.linksTo, 'zz'),
        _data,
      ),
      'Organization links to zz',
    );
    expect(
      describeCondition(const FilterCondition('Age', FilterOp.gt, 28), _data),
      'Age > 28',
    );
  });
}
