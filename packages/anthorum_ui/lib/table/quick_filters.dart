import 'package:anthorum_core/table.dart';

/// One automatic chip above the records.
class QuickFilter {
  const QuickFilter.recent(this.count)
    : field = null,
      value = null,
      label = 'Recent';
  const QuickFilter.noField(this.field, this.label, this.count) : value = null;
  const QuickFilter.value(this.field, String this.value, this.count)
    : label = value;

  /// The column name of a `No <field>` or a value chip; null for `Recent`.
  final String? field;

  /// The value of [field] the chip keeps; null for the other chips.
  final String? value;

  String get id => value == null ? field ?? 'recent' : '$field=$value';

  /// What the chip shows before its count: `Recent`, `No organization`, or
  /// the value.
  final String label;
  final int count;
}

/// Ids of the chips the user switched off (`hiddenQuickFilters` in the views
/// file); an older app keeps the key as an unknown top-level key.
Set<String> hiddenQuickFilters(DatabaseViews views) {
  final raw = views.extra['hiddenQuickFilters'];
  return raw is List ? {...raw.whereType<String>()} : {};
}

DatabaseViews withHiddenQuickFilters(DatabaseViews views, Set<String> hidden) =>
    DatabaseViews(
      views.views,
      extra: {
        for (final entry in views.extra.entries)
          if (entry.key != 'hiddenQuickFilters') entry.key: entry.value,
        if (hidden.isNotEmpty) 'hiddenQuickFilters': hidden.toList()..sort(),
      },
    );

List<QuickFilter> visibleQuickFilters(
  List<QuickFilter> all,
  Set<String> hidden,
) => [
  for (final filter in all)
    // A chip that would show nothing is not offered.
    if (filter.count > 0 && !hidden.contains(filter.id)) filter,
];

/// The chips for [data]: "Recent" first when at least one row changed in the
/// last 7 days before [now], then `No <field>` chips in column order.
List<QuickFilter> quickFilters(TableData data, DateTime now) {
  final filters = <QuickFilter>[];
  if (keepsFileOrder(data)) return filters; // filters are off for this table
  final records = data.rows.length - data.fixedRows.length;
  final recentCount = quickFilterRows(
    data,
    const QuickFilter.recent(0),
    now,
  ).length;
  if (recentCount > 0) filters.add(QuickFilter.recent(recentCount));

  // Nobody can fill a missing field of records someone else keeps.
  if (records > 0 &&
      [
        for (var i = 0; i < data.rows.length; i++)
          if (!data.fixedRows.containsKey(i)) i,
      ].every(data.isLocked)) {
    return filters;
  }

  var fieldCount = 0;
  for (final column in data.columns.skip(1)) {
    if (column.readOnly || column.type == ColumnType.checkbox) continue;
    final label = 'No ${column.title.toLowerCase()}';
    final filter = QuickFilter.noField(column.name, label, 0);
    final count = quickFilterRows(data, filter, now).length;
    if (count == 0 || count == records) continue;
    filters.add(QuickFilter.noField(column.name, label, count));
    if (++fieldCount == 4) break;
  }
  return filters;
}

/// A chip per value in use of each of [fields]: in the order of the column's
/// options, or the [most] commonest first when the order means nothing; there
/// a chosen value of [keep] stays also when it is not among them.
List<QuickFilter> valueFilters(
  TableData data,
  List<String> fields, {
  int most = 6,
  Map<String, Set<String>> keep = const {},
}) {
  final filters = <QuickFilter>[];
  for (final field in fields) {
    final index = data.columns.indexWhere((c) => c.name == field);
    if (index < 0) continue;
    final column = data.columns[index];
    final counts = <String, int>{};
    for (final row in data.rows) {
      for (final value in _values(row[index], column.type)) {
        counts[value] = (counts[value] ?? 0) + 1;
      }
    }
    final Iterable<String> values;
    if (column.ordered) {
      values = column.options.where(counts.containsKey);
    } else {
      final common = counts.keys.toList()
        ..sort((a, b) {
          final byCount = counts[b]!.compareTo(counts[a]!);
          return byCount == 0 ? a.compareTo(b) : byCount;
        });
      values = [
        ...common.take(most),
        ...common.skip(most).where((v) => keep[field]?.contains(v) ?? false),
      ];
    }
    filters.addAll([
      for (final value in values)
        QuickFilter.value(field, value, counts[value]!),
    ]);
  }
  return filters;
}

Iterable<String> _values(String cell, ColumnType type) =>
    type == ColumnType.multiSelect
    ? splitMultiSelect(cell).toSet()
    : [if (cell.trim().isNotEmpty) cell];

/// The rows of [data] that [filter] keeps.
List<int> quickFilterRows(TableData data, QuickFilter filter, DateTime now) {
  final field = filter.field;
  final column = field == null
      ? -1
      : data.columns.indexWhere((column) => column.name == field);
  if (field != null && column == -1) return [];

  final value = filter.value;
  if (value != null) {
    final type = data.columns[column].type;
    return [
      for (var i = 0; i < data.rows.length; i++)
        if (!data.fixedRows.containsKey(i) &&
            _values(data.rows[i][column], type).contains(value))
          i,
    ];
  }

  final cutoff = now.subtract(const Duration(days: 7)).millisecondsSinceEpoch;
  final latest = now.millisecondsSinceEpoch;
  return [
    for (var i = 0; i < data.rows.length; i++)
      // Header and footer rows of a note table are not records.
      if (!data.fixedRows.containsKey(i) &&
          (field == null
              ? i < data.rowModified.length &&
                    data.rowModified[i] != null &&
                    data.rowModified[i]! >= cutoff &&
                    data.rowModified[i]! <= latest
              : column >= data.rows[i].length ||
                    data.rows[i][column].trim().isEmpty))
        i,
  ];
}
