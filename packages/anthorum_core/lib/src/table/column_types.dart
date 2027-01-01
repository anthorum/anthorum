import '../values.dart' show monthNames;

enum ColumnType {
  text,
  number,
  date,
  checkbox,
  select,
  multiSelect,
  email,
  url,
  relation,
  entity,
}

final _url = RegExp(r'^https?://[^\s]+$', caseSensitive: false);
final _email = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
final _relation = RegExp(
  r'^(.+?) \((https?://[^\s]+)\)$',
  caseSensitive: false,
);
final _number = RegExp(r'^[+-]?(?:\d+(?:\.\d*)?|\.\d+)$');

ColumnType detectColumnType(List<String> values) {
  final nonEmpty = values
      .where((v) => v.trim().isNotEmpty)
      .map((v) => v.trim())
      .toList();
  if (nonEmpty.isEmpty) return ColumnType.text;
  if (nonEmpty.every(
    (v) => {'yes', 'no', 'true', 'false'}.contains(v.toLowerCase()),
  )) {
    return ColumnType.checkbox;
  }
  if (nonEmpty.every(_url.hasMatch)) return ColumnType.url;
  if (nonEmpty.every(_email.hasMatch)) return ColumnType.email;
  if (nonEmpty.every(_relation.hasMatch)) return ColumnType.relation;
  if (nonEmpty.every((v) => parseTableDate(v) != null)) return ColumnType.date;
  if (nonEmpty.every(_number.hasMatch)) {
    if (nonEmpty.any((v) => v.contains('.'))) return ColumnType.number;
    // Compare as text: IDs can exceed 64-bit ints.
    final unique = nonEmpty.toSet().length;
    if (unique == nonEmpty.length) return ColumnType.text;
    return unique <= 12 ? ColumnType.select : ColumnType.number;
  }
  if (nonEmpty.any((v) => v.contains('\n'))) return ColumnType.text;
  final tokens = nonEmpty.expand(splitMultiSelect).toList();
  if (nonEmpty.any((v) => v.contains(', ')) &&
      tokens.toSet().length <= 20 &&
      tokens.toSet().length < tokens.length) {
    return ColumnType.multiSelect;
  }
  final unique = nonEmpty.toSet().length;
  if (unique <= 12 && unique < nonEmpty.length) return ColumnType.select;
  return ColumnType.text;
}

DateTime? parseTableDate(String value) {
  final text = value.trim();
  var match = RegExp(r'^(\d{1,2}) ([A-Za-z]+) (\d{4})$').firstMatch(text);
  int year, month, day;
  if (match != null) {
    day = int.parse(match[1]!);
    month =
        monthNames.indexWhere(
          (m) => m.toLowerCase() == match![2]!.toLowerCase(),
        ) +
        1;
    year = int.parse(match[3]!);
  } else if ((match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(text)) !=
      null) {
    year = int.parse(match![1]!);
    month = int.parse(match[2]!);
    day = int.parse(match[3]!);
  } else if ((match = RegExp(r'^(\d{2})/(\d{2})/(\d{4})$').firstMatch(text)) !=
      null) {
    day = int.parse(match![1]!);
    month = int.parse(match[2]!);
    year = int.parse(match[3]!);
  } else {
    return null;
  }
  if (year < 1 || month < 1 || month > 12 || day < 1 || day > 31) return null;
  final date = DateTime(year, month, day);
  return date.year == year && date.month == month && date.day == day
      ? date
      : null;
}

String formatTableDate(DateTime date, List<String> columnValues) {
  final counts = [0, 0, 0];
  for (final value in columnValues) {
    if (parseTableDate(value) == null) continue;
    if (value.contains('-')) {
      counts[1]++;
    } else if (value.contains('/')) {
      counts[2]++;
    } else {
      counts[0]++;
    }
  }
  final format = counts.indexOf(counts.reduce((a, b) => a > b ? a : b));
  final year = date.year.toString().padLeft(4, '0');
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  if (format == 1) return '$year-$month-$day';
  if (format == 2) return '$day/$month/$year';
  return '${date.day} ${monthNames[date.month - 1]} $year';
}

/// Stands for a line break inside one value in the text of several.
const _lineBreakInValue = '\u2028';

/// The values of a text from [joinMultiSelect].
List<String> splitMultiSelect(String value) => [
  if (value.isNotEmpty)
    for (final v
        in value.contains('\n')
            ? value.split('\n').where((v) => v.trim().isNotEmpty)
            : value.split(', '))
      v.trim().replaceAll(_lineBreakInValue, '\n'),
];

/// [values] as one text: with commas between them, or one a line when a value
/// holds a comma itself (a line break also after a single such value). A line
/// break inside a value does not part it.
String joinMultiSelect(List<String> values) {
  final items = [for (final v in values) v.replaceAll('\n', _lineBreakInValue)];
  return items.any((v) => v.contains(', '))
      ? '${items.join('\n')}${items.length == 1 ? '\n' : ''}'
      : items.join(', ');
}

({String name, String? link}) parseRelation(String value) {
  final match = _relation.firstMatch(value);
  return match == null
      ? (name: value, link: null)
      : (name: match[1]!, link: match[2]);
}

int compareCells(String a, String b, ColumnType type) {
  if (a.isEmpty || b.isEmpty) return a.isEmpty ? (b.isEmpty ? 0 : 1) : -1;
  if (type == ColumnType.number) {
    final left = num.tryParse(a);
    final right = num.tryParse(b);
    if (left != null && right != null) return left.compareTo(right);
  }
  if (type == ColumnType.date) {
    final left = parseTableDate(a);
    final right = parseTableDate(b);
    if (left != null && right != null) return left.compareTo(right);
  }
  return a.toLowerCase().compareTo(b.toLowerCase());
}
