import 'package:anthorum_core/table.dart';

List<FilterOp> filterOpsFor(ColumnType type) => switch (type) {
  ColumnType.number => [
    FilterOp.equals,
    FilterOp.gt,
    FilterOp.gte,
    FilterOp.lt,
    FilterOp.lte,
    FilterOp.isEmpty,
    FilterOp.isNotEmpty,
  ],
  ColumnType.date => [
    FilterOp.on,
    FilterOp.before,
    FilterOp.after,
    FilterOp.withinDays,
    FilterOp.isEmpty,
    FilterOp.isNotEmpty,
  ],
  ColumnType.checkbox => [FilterOp.isTrue, FilterOp.isFalse],
  ColumnType.select || ColumnType.multiSelect => [
    FilterOp.anyOf,
    FilterOp.isEmpty,
    FilterOp.isNotEmpty,
  ],
  ColumnType.entity => [FilterOp.linksTo, ...filterOpsFor(ColumnType.text)],
  _ => [
    FilterOp.contains,
    FilterOp.equals,
    FilterOp.isEmpty,
    FilterOp.isNotEmpty,
  ],
};

String filterOpLabel(FilterOp op) => switch (op) {
  FilterOp.isEmpty => 'is empty',
  FilterOp.isNotEmpty => 'is not empty',
  FilterOp.contains => 'contains',
  FilterOp.equals || FilterOp.on => 'is',
  FilterOp.anyOf => 'is any of',
  FilterOp.gt => '>',
  FilterOp.gte => '≥',
  FilterOp.lt => '<',
  FilterOp.lte => '≤',
  FilterOp.before => 'is before',
  FilterOp.after => 'is after',
  FilterOp.withinDays => 'is within days',
  FilterOp.isTrue => 'is checked',
  FilterOp.isFalse => 'is unchecked',
  FilterOp.linksTo => 'links to',
};

bool filterOpNeedsValue(FilterOp op) => switch (op) {
  FilterOp.isEmpty ||
  FilterOp.isNotEmpty ||
  FilterOp.isTrue ||
  FilterOp.isFalse => false,
  _ => true,
};

TableColumn? _column(String field, TableData data) {
  for (final column in data.columns) {
    if (column.name == field) return column;
  }
  return null;
}

String describeCondition(FilterCondition condition, TableData data) {
  final title = _column(condition.field, data)?.title ?? condition.field;
  final description = '$title ${filterOpLabel(condition.op)}';
  if (!filterOpNeedsValue(condition.op)) return description;
  final value = condition.value;
  if (condition.op == FilterOp.anyOf && value is List && value.length == 1) {
    return '$title is ${value.first}';
  }
  return '$description ${conditionValue(condition, data)}';
}

/// The value of [condition] in words; a link shows the name a row gives it.
String conditionValue(FilterCondition condition, TableData data) {
  final value = condition.value;
  if (condition.op == FilterOp.linksTo) {
    final index = data.columns.indexWhere((c) => c.name == condition.field);
    for (final row in data.rows) {
      if (index < 0 || index >= row.length) continue;
      for (final link in entityLinks(row[index])) {
        if (link.target == value && link.label != null) return link.label!;
      }
    }
  }
  return value is List ? value.join(', ') : value.toString();
}

List<FilterCondition> conditionsOf(RowFilter? filter) {
  if (filter is FilterCondition) return [filter];
  if (filter is FilterGroup &&
      !filter.any &&
      filter.items.every((item) => item is FilterCondition)) {
    return filter.items.cast<FilterCondition>();
  }
  return [];
}

bool isEditableFilter(RowFilter? filter) =>
    filter == null ||
    filter is FilterCondition ||
    (filter is FilterGroup &&
        !filter.any &&
        filter.items.every((item) => item is FilterCondition));

RowFilter? filterFrom(List<FilterCondition> conditions) =>
    switch (conditions.length) {
      0 => null,
      1 => conditions.first,
      _ => FilterGroup(conditions),
    };

String describeSort(List<SortKey> sort, TableData data) {
  if (sort.isEmpty) return 'Sort: none';
  return 'Sort: ${sort.map((key) {
    final column = _column(key.field, data);
    if (column != null && column.ordered && column.options.isNotEmpty) {
      final first = key.ascending ? column.options.first : column.options.last;
      return '${column.title}, $first first';
    }
    final direction = column?.type == ColumnType.number ? (key.ascending ? '1 to 9' : '9 to 1') : (key.ascending ? 'A to Z' : 'Z to A');
    return '${column?.title ?? key.field}, $direction';
  }).join(', then ')}';
}
