import '../query_needles.dart' show queryNeedles;
import 'cell_codec.dart';
import 'column_types.dart';
import 'table_data.dart';

String _fold(String text) {
  const accented = 'áàâãäçéêèíóôõúüñ';
  const plain = 'aaaaaceeeiooouun';
  return text.toLowerCase().split('').map((character) {
    final index = accented.indexOf(character);
    return index < 0 ? character : plain[index];
  }).join();
}

List<int> visibleRows(
  TableData data, {
  String query = '',
  Map<String, List<String>> filters = const {},
  String? sortColumn,
  bool ascending = true,
}) {
  return queryRows(
    data,
    search: query,
    filter: FilterGroup([
      for (final entry in filters.entries)
        if (entry.value.isNotEmpty)
          FilterCondition(entry.key, FilterOp.anyOf, entry.value),
    ]),
    sort: [if (sortColumn != null) SortKey(sortColumn, ascending: ascending)],
  );
}

enum FilterOp {
  isEmpty,
  isNotEmpty,
  contains,
  equals,
  anyOf,
  gt,
  gte,
  lt,
  lte,
  before,
  after,
  on,
  withinDays,
  isTrue,
  isFalse,
  linksTo,
}

sealed class RowFilter {
  const RowFilter();
  Map<String, Object?> toJson() => switch (this) {
    FilterCondition(:final field, :final op, :final value) => {
      'field': field,
      'op': op.name,
      'value': ?value,
    },
    FilterGroup(:final any, :final items) => {
      'any': any,
      'items': items.map((item) => item.toJson()).toList(),
    },
  };

  static RowFilter? fromJson(Object? json) {
    if (json is! Map) return null;
    if (json.containsKey('items')) {
      final items = json['items'];
      final any = json['any'];
      if (items is! List || any is! bool) return null;
      return FilterGroup(
        items.map(fromJson).whereType<RowFilter>().toList(),
        any: any,
      );
    }
    final field = json['field'];
    final op = json['op'];
    if (field is! String || op is! String) return null;
    for (final candidate in FilterOp.values) {
      if (candidate.name == op) {
        return FilterCondition(field, candidate, json['value']);
      }
    }
    return null;
  }
}

class FilterCondition extends RowFilter {
  const FilterCondition(this.field, this.op, [this.value]);
  final String field;
  final FilterOp op;
  final Object? value;
}

class FilterGroup extends RowFilter {
  const FilterGroup(this.items, {this.any = false});
  final bool any;
  final List<RowFilter> items;
}

class SortKey {
  const SortKey(this.field, {this.ascending = true});
  final String field;
  final bool ascending;
  Map<String, Object?> toJson() => {'field': field, 'ascending': ascending};
  static SortKey? fromJson(Object? json) {
    if (json is! Map ||
        json['field'] is! String ||
        json['ascending'] is! bool) {
      return null;
    }
    return SortKey(
      json['field'] as String,
      ascending: json['ascending'] as bool,
    );
  }
}

class RowGroup {
  const RowGroup(this.name, this.rows, {String? key}) : key = key ?? name;

  /// What the group shows.
  final String name;

  /// What the group stands for: the link target for a link field, else [name].
  final String key;
  final List<int> rows;
}

/// A merged cell spans body rows, so the rows stay in file order: sort, filter
/// and search are off (a span inside a header or footer row is fine).
bool keepsFileOrder(TableData data) => data.merges.any((merge) {
  final row = merge.row;
  return merge.rowSpan > 1 &&
      row != data.namesRow &&
      !data.fixedRows.containsKey(row < data.namesRow ? row : row - 1);
});

List<int> queryRows(
  TableData data, {
  String search = '',
  RowFilter? filter,
  List<SortKey> sort = const [],
  DateTime? today,
}) {
  if (keepsFileOrder(data)) {
    return List.generate(data.rows.length, (index) => index);
  }
  // shortcut: parses cells per call, add a per-load cache if 5,000-row builds are slow
  // A word is also found as written in the other script.
  final words = [
    for (final word in search.split(RegExp(r'\s+')))
      if (word.isNotEmpty) [for (final v in queryNeedles(word)) _fold(v)],
  ];
  final day = today ?? DateTime.now();
  final todayDay = DateTime.utc(day.year, day.month, day.day);

  bool matches(RowFilter current, List<String> row) {
    if (current is FilterGroup) {
      if (current.items.isEmpty) return true;
      return current.any
          ? current.items.any((item) => matches(item, row))
          : current.items.every((item) => matches(item, row));
    }
    final condition = current as FilterCondition;
    final index = data.columns.indexWhere((c) => c.name == condition.field);
    if (index < 0) return true;
    final cell = row[index];
    final type = data.columns[index].type;
    final value = condition.value;
    switch (condition.op) {
      case FilterOp.isEmpty:
        return cell.trim().isEmpty;
      case FilterOp.isNotEmpty:
        return cell.trim().isNotEmpty;
      case FilterOp.contains:
        return value is String &&
            _fold(
              type == ColumnType.entity ? entityDisplay(cell) : cell,
            ).contains(_fold(value));
      case FilterOp.equals:
        if (type == ColumnType.entity) {
          return entityLinks(
            cell,
          ).any((link) => (link.label ?? link.target) == value);
        }
        if (type == ColumnType.multiSelect) {
          return splitMultiSelect(cell).contains(value);
        }
        if (type == ColumnType.number) {
          final left = num.tryParse(cell);
          final right = num.tryParse(value?.toString() ?? '');
          return left != null && right != null && left == right;
        }
        return cell == value;
      case FilterOp.anyOf:
        if (value is! List || value.isEmpty) return true;
        final values = switch (type) {
          ColumnType.multiSelect => splitMultiSelect(cell),
          ColumnType.entity => entityLinks(
            cell,
          ).map((link) => link.label ?? link.target),
          _ => [cell],
        };
        return values.any(value.contains);
      case FilterOp.gt:
      case FilterOp.gte:
      case FilterOp.lt:
      case FilterOp.lte:
        final right = num.tryParse(value?.toString() ?? '');
        if (right == null) return true;
        final left = num.tryParse(cell);
        if (left == null) return false;
        return switch (condition.op) {
          FilterOp.gt => left > right,
          FilterOp.gte => left >= right,
          FilterOp.lt => left < right,
          FilterOp.lte => left <= right,
          _ => false,
        };
      case FilterOp.before:
      case FilterOp.after:
      case FilterOp.on:
      case FilterOp.withinDays:
        final date = parseTableDate(cell);
        if (date == null) return false;
        final cellDay = DateTime.utc(date.year, date.month, date.day);
        if (condition.op == FilterOp.withinDays) {
          final days = value is int
              ? value
              : int.tryParse(value?.toString() ?? '');
          if (days == null) return true;
          final end = todayDay.add(Duration(days: days));
          return days >= 0
              ? !cellDay.isBefore(todayDay) && !cellDay.isAfter(end)
              : !cellDay.isBefore(end) && !cellDay.isAfter(todayDay);
        }
        final target = value is String ? parseTableDate(value) : null;
        if (target == null) return true;
        final targetDay = DateTime.utc(target.year, target.month, target.day);
        return switch (condition.op) {
          FilterOp.before => cellDay.isBefore(targetDay),
          FilterOp.after => cellDay.isAfter(targetDay),
          FilterOp.on => cellDay == targetDay,
          _ => false,
        };
      case FilterOp.isTrue:
        return cell.toLowerCase() == 'yes' || cell.toLowerCase() == 'true';
      case FilterOp.isFalse:
        return cell.toLowerCase() != 'yes' && cell.toLowerCase() != 'true';
      case FilterOp.linksTo:
        return value == null ||
            value == '' ||
            entityLinks(cell).any((link) => link.target == value);
    }
  }

  final result = <int>[];
  final leadingFixed = <int>[];
  final remainingFixed = <int>[];
  var seenBody = false;
  for (var i = 0; i < data.rows.length; i++) {
    if (data.fixedRows.containsKey(i)) {
      (seenBody ? remainingFixed : leadingFixed).add(i);
      continue;
    }
    seenBody = true;
    final row = data.rows[i];
    final shown = [
      for (var column = 0; column < row.length; column++)
        if (column < data.columns.length &&
            data.columns[column].type == ColumnType.entity)
          entityDisplay(row[column])
        else
          row[column],
    ];
    final text = words.isEmpty ? '' : _fold(shown.join(' '));
    if (words.every((variants) => variants.any(text.contains)) &&
        (filter == null || matches(filter, row))) {
      result.add(i);
    }
  }
  final keys = [
    for (final key in sort)
      (key, data.columns.indexWhere((column) => column.name == key.field)),
  ];
  if (keys.isNotEmpty) {
    // A link cell is parsed once per row, not once per comparison.
    final shownLinks = {
      for (final (_, index) in keys)
        if (index >= 0 && data.columns[index].type == ColumnType.entity)
          index: {
            for (final row in result) row: entityDisplay(data.rows[row][index]),
          },
    };
    final compare = [
      for (final (_, index) in keys)
        _cellComparer(index < 0 ? ColumnType.text : data.columns[index].type),
    ];
    result.sort((a, b) {
      for (final (i, (key, index)) in keys.indexed) {
        if (index < 0) continue;
        final shown = shownLinks[index];
        final left = shown?[a] ?? data.rows[a][index];
        final right = shown?[b] ?? data.rows[b][index];
        var comparison = compare[i](left, right);
        final column = data.columns[index];
        if (column.ordered && left.isNotEmpty && right.isNotEmpty) {
          final l = column.options.indexOf(left);
          final r = column.options.indexOf(right);
          if (l >= 0 && r >= 0) comparison = l.compareTo(r);
        }
        if (comparison != 0) {
          return left.isEmpty || right.isEmpty || key.ascending
              ? comparison
              : -comparison;
        }
      }
      return a.compareTo(b);
    });
  }
  return [...leadingFixed, ...result, ...remainingFixed];
}

/// [compareCells] for a whole sort: a date is read once, not once per
/// comparison (26,000 dates took seconds).
int Function(String a, String b) _cellComparer(ColumnType type) {
  if (type != ColumnType.date) return (a, b) => compareCells(a, b, type);
  final read = <String, DateTime?>{};
  DateTime? date(String text) =>
      read.putIfAbsent(text, () => parseTableDate(text));
  return (a, b) {
    if (a.isNotEmpty && b.isNotEmpty) {
      final left = date(a);
      final right = date(b);
      if (left != null && right != null) return left.compareTo(right);
    }
    return compareCells(a, b, ColumnType.text);
  };
}

/// The text of a cell of [column] after its row moved from the group with
/// key [fromKey] to the group with key [toKey] ('' is the "No value" group).
/// [toName] is the target group's shown name, used as the label of a link.
String movedCell(
  String text,
  TableColumn column, {
  required String fromKey,
  required String toKey,
  String toName = '',
}) {
  if (fromKey == toKey) return text;
  if (column.type == ColumnType.entity) {
    final remaining = linkRemoved(text, fromKey);
    return toKey.isEmpty
        ? remaining
        : linkAdded(remaining, column, toKey, toName);
  }
  if (column.type == ColumnType.multiSelect) {
    final values = splitMultiSelect(text);
    final index = values.indexOf(fromKey);
    if (index >= 0) values.removeAt(index);
    if (toKey.isNotEmpty && !values.contains(toKey)) {
      values.insert(index < 0 ? values.length : index, toKey);
    }
    return joinMultiSelect(values);
  }
  return toKey;
}

List<RowGroup> groupRows(
  TableData data,
  List<int> rows,
  String field, {
  bool allOptions = false,
}) {
  final index = data.columns.indexWhere((column) => column.name == field);
  if (index < 0) return [RowGroup('', List.of(rows))];
  final column = data.columns[index];
  final groups = <String, List<int>>{};
  final labels = <String, String>{};
  if (allOptions) {
    for (final option in column.options) {
      groups[option] = [];
    }
    groups.putIfAbsent('', () => []);
  }
  for (final row in rows) {
    final cell = data.rows[row][index];
    final links = column.type == ColumnType.entity ? entityLinks(cell) : null;
    final values = links != null
        ? links.map((link) {
            labels.putIfAbsent(link.target, () => link.label ?? link.target);
            return link.target;
          }).toSet()
        : column.type == ColumnType.multiSelect
        ? splitMultiSelect(cell).toSet()
        : {cell};
    if (values.isEmpty) values.add('');
    for (final value in values) {
      (groups[value] ??= []).add(row);
    }
  }
  // A look-up, not a search per comparison: a field can have thousands.
  final order = <String, int>{};
  for (final option in column.options) {
    order.putIfAbsent(option, () => order.length);
  }
  final compare = _cellComparer(column.type);
  final keys = groups.keys.toList()
    ..sort((a, b) {
      if (allOptions) {
        if (a.isEmpty || b.isEmpty) return a.isEmpty ? (b.isEmpty ? 0 : 1) : -1;
        final left = order[a] ?? -1;
        final right = order[b] ?? -1;
        if (left >= 0 && right >= 0) return left.compareTo(right);
        if (left >= 0) return -1;
        if (right >= 0) return 1;
      }
      if (column.type == ColumnType.entity) {
        a = labels[a] ?? a;
        b = labels[b] ?? b;
      }
      if (a.isEmpty || b.isEmpty) return a.isEmpty ? (b.isEmpty ? 0 : 1) : -1;
      if (column.type != ColumnType.entity && column.options.isNotEmpty) {
        final left = order[a] ?? -1;
        final right = order[b] ?? -1;
        if (left >= 0 && right >= 0) return left.compareTo(right);
        if (left >= 0) return -1;
        if (right >= 0) return 1;
      }
      return compare(a, b);
    });
  return [
    for (final key in keys)
      RowGroup(labels[key] ?? key, groups[key]!, key: key),
  ];
}

String rowsToTsv(List<String> header, List<List<String>> rows) {
  String cell(String value) => value.contains(RegExp(r'[\t\r\n"]'))
      ? '"${value.replaceAll('"', '""')}"'
      : value;
  return [header, ...rows].map((row) => row.map(cell).join('\t')).join('\n');
}
