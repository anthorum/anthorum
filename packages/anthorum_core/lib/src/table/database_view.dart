import 'dart:convert';

import 'table_query.dart';

enum ViewLayout { cards, table, board }

class DatabaseView {
  const DatabaseView({
    required this.id,
    required this.name,
    this.layout = ViewLayout.cards,
    this.filter,
    this.sort = const [],
    this.group,
    this.fields = const [],
    this.widths = const {},
    this.extra = const {},
  });

  final String id;
  final String name;
  final ViewLayout layout;
  final RowFilter? filter;
  final List<SortKey> sort;
  final String? group;
  final List<String> fields;
  final Map<String, double> widths;
  final Map<String, Object?> extra;

  Map<String, Object?> toJson() => {
    ...extra,
    'id': id,
    'name': name,
    'layout': layout.name,
    if (filter != null) 'filter': filter!.toJson(),
    'sort': sort.map((key) => key.toJson()).toList(),
    if (group != null) 'group': group,
    'fields': fields,
    'widths': widths,
  };

  static DatabaseView? fromJson(Object? json, {int index = 0}) {
    if (json is! Map) return null;
    final extra = <String, Object?>{
      for (final entry in json.entries)
        if (entry.key is String &&
            !const {
              'id',
              'name',
              'layout',
              'filter',
              'sort',
              'group',
              'fields',
              'widths',
            }.contains(entry.key))
          entry.key as String: entry.value,
    };
    final layoutName = json['layout'];
    final layout = ViewLayout.values.where((value) => value.name == layoutName);
    final rawWidths = json['widths'];
    final widths = <String, double>{};
    if (rawWidths is Map) {
      for (final entry in rawWidths.entries) {
        final value = entry.value;
        if (entry.key is String && value is num) {
          widths[entry.key as String] = value.toDouble();
        }
      }
    }
    final rawSort = json['sort'];
    return DatabaseView(
      id: json['id'] is String ? json['id'] as String : 'view-${index + 1}',
      name: json['name'] is String
          ? json['name'] as String
          : 'View ${index + 1}',
      layout: layout.isEmpty ? ViewLayout.cards : layout.first,
      filter: RowFilter.fromJson(json['filter']),
      sort: rawSort is List
          ? rawSort.map(SortKey.fromJson).whereType<SortKey>().toList()
          : const [],
      group: json['group'] is String ? json['group'] as String : null,
      fields: json['fields'] is List
          ? (json['fields'] as List).whereType<String>().toList()
          : const [],
      widths: widths,
      extra: extra,
    );
  }
}

class DatabaseViews {
  const DatabaseViews(this.views, {this.extra = const {}});

  final List<DatabaseView> views;
  final Map<String, Object?> extra;

  static DatabaseViews defaults() =>
      const DatabaseViews([DatabaseView(id: 'all', name: 'All')]);

  static DatabaseViews parse(String? text) {
    if (text == null || text.isEmpty) return defaults();
    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      return defaults();
    }
    if (decoded is! Map ||
        decoded['schema'] != 1 ||
        decoded['views'] is! List) {
      return defaults();
    }
    final rawViews = decoded['views'] as List;
    final views = <DatabaseView>[];
    for (var i = 0; i < rawViews.length; i++) {
      final view = DatabaseView.fromJson(rawViews[i], index: i);
      if (view != null) views.add(view);
    }
    if (views.isEmpty) return defaults();
    return DatabaseViews(
      views,
      extra: {
        for (final entry in decoded.entries)
          if (entry.key is String &&
              entry.key != 'schema' &&
              entry.key != 'views')
            entry.key as String: entry.value,
      },
    );
  }

  Map<String, Object?> toJson() => {
    'schema': 1,
    ...extra,
    'views': views.map((view) => view.toJson()).toList(),
  };

  String get canonicalJson => jsonEncode(toJson());
}
