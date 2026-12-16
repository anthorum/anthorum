import 'package:anthorum_core/table.dart';

/// One automatic chip above the records.
class QuickFilter {
  const QuickFilter.recent(this.count) : field = null, label = 'Recent';
  const QuickFilter.noField(this.field, this.label, this.count);

  /// The column name of a `No <field>` chip; null for `Recent`.
  final String? field;

  String get id => field ?? 'recent';

  /// What the chip shows before its count: `Recent`, or `No organization`.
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
    if (!hidden.contains(filter.id)) filter,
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

/// The rows of [data] that [filter] keeps.
List<int> quickFilterRows(TableData data, QuickFilter filter, DateTime now) {
  final field = filter.field;
  final column = field == null
      ? -1
      : data.columns.indexWhere((column) => column.name == field);
  if (field != null && column == -1) return [];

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
