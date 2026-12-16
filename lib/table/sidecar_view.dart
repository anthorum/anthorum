import 'package:anthorum_core/table.dart';

/// The look of a file table as its version 1 sidecar stores it.
DatabaseView viewFromSettings(TableSettings settings) =>
    settings.viewsOrDefault.first;

/// [settings] with the parts of [view] a version 1 sidecar can hold.
TableSettings settingsWithView(TableSettings settings, DatabaseView view) {
  final filter = view.filter;
  final conditions = switch (filter) {
    null => <RowFilter>[],
    FilterCondition() => [filter],
    FilterGroup(any: false, :final items) => items,
    _ => null,
  };
  var filters = settings.filters;
  if (conditions != null &&
      conditions.every(
        (item) =>
            item is FilterCondition &&
            item.op == FilterOp.anyOf &&
            item.value is List &&
            (item.value as List).every((value) => value is String),
      )) {
    filters = {
      for (final item in conditions.cast<FilterCondition>())
        item.field: List<String>.from(item.value as List),
    };
  }
  final sort = view.sort.isEmpty ? null : view.sort.first;
  return TableSettings(
    types: settings.types,
    options: settings.options,
    listColumns: view.fields,
    sortColumn: sort?.field,
    sortAscending: sort?.ascending ?? true,
    filters: filters,
    views: const [],
  );
}
