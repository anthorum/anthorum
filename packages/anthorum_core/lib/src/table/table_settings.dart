import 'dart:convert';

import 'column_types.dart';
import 'database_view.dart';
import 'table_query.dart';

class TableSettings {
  const TableSettings({
    this.types = const {},
    this.options = const {},
    this.listColumns = const [],
    this.sortColumn,
    this.sortAscending = true,
    this.filters = const {},
    this.views = const [],
  });

  final Map<String, ColumnType> types;
  final Map<String, List<String>> options;
  final List<String> listColumns;
  final String? sortColumn;
  final bool sortAscending;
  final Map<String, List<String>> filters;
  final List<DatabaseView> views;

  List<DatabaseView> get viewsOrDefault => views.isNotEmpty
      ? views
      : [
          DatabaseView(
            id: 'all',
            name: 'All',
            fields: listColumns,
            sort: [
              if (sortColumn != null)
                SortKey(sortColumn!, ascending: sortAscending),
            ],
            filter: filters.isEmpty
                ? null
                : FilterGroup(<RowFilter>[
                    for (final entry in filters.entries)
                      if (entry.value.isNotEmpty)
                        FilterCondition(entry.key, FilterOp.anyOf, entry.value),
                  ]),
          ),
        ];

  factory TableSettings.fromJson(Object? json) {
    if (json is! Map || (json['version'] != 1 && json['version'] != 2)) {
      return const TableSettings();
    }

    try {
      final typeNames = ColumnType.values.asNameMap();
      final rawTypes = json['types'];
      final types = <String, ColumnType>{};
      if (rawTypes is Map) {
        for (final entry in rawTypes.entries) {
          final type = typeNames[entry.value];
          if (entry.key is String && type != null) {
            types[entry.key as String] = type;
          }
        }
      }
      return TableSettings(
        types: types,
        options: _stringListMap(json['options']),
        listColumns: _stringList(json['listColumns']),
        sortColumn: json['sortColumn'] is String
            ? json['sortColumn'] as String
            : null,
        sortAscending: json['sortAscending'] is bool
            ? json['sortAscending'] as bool
            : true,
        filters: _stringListMap(json['filters']),
        views: json['version'] == 2
            ? DatabaseViews.parse(
                jsonEncode({'schema': 1, 'views': json['views']}),
              ).views
            : const [],
      );
    } catch (_) {
      return const TableSettings();
    }
  }

  Map<String, Object?> toJson() => {
    'version': views.isEmpty ? 1 : 2,
    if (types.isNotEmpty)
      'types': types.map((key, value) => MapEntry(key, value.name)),
    if (options.isNotEmpty) 'options': options,
    if (listColumns.isNotEmpty) 'listColumns': listColumns,
    if (sortColumn != null && sortColumn!.isNotEmpty) 'sortColumn': sortColumn,
    if (!sortAscending) 'sortAscending': sortAscending,
    if (filters.isNotEmpty) 'filters': filters,
    if (views.isNotEmpty) 'views': views.map((view) => view.toJson()).toList(),
  };

  TableSettings copyWith({
    Map<String, ColumnType>? types,
    Map<String, List<String>>? options,
    List<String>? listColumns,
    String? sortColumn,
    bool? sortAscending,
    Map<String, List<String>>? filters,
    List<DatabaseView>? views,
  }) => TableSettings(
    types: types ?? this.types,
    options: options ?? this.options,
    listColumns: listColumns ?? this.listColumns,
    sortColumn: sortColumn ?? this.sortColumn,
    sortAscending: sortAscending ?? this.sortAscending,
    filters: filters ?? this.filters,
    views: views ?? this.views,
  );

  static String sidecarPath(String csvPath) => '$csvPath.table.json';
}

List<String> _stringList(Object? value) =>
    value is List ? value.whereType<String>().toList() : const [];

Map<String, List<String>> _stringListMap(Object? value) {
  if (value is! Map) return const {};
  return {
    for (final entry in value.entries)
      if (entry.key is String && entry.value is List)
        entry.key as String: _stringList(entry.value),
  };
}
