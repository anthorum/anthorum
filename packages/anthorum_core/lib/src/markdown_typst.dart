import 'values.dart';

final _inline = RegExp(
  r'`+[^`\n]+`+|\[([^\]\n]+)\]\(([^)\n]+)\)|https?://[^\s<>]+|\*\*([^*\n]+)\*\*|\*(?!\s)([^*\n]*?\S)\*|(?<![\p{L}\p{N}])_([^_\n]+)_(?![\p{L}\p{N}])',
  unicode: true,
);

String _escapeText(String text) =>
    escapeMarkup(text).replaceAll('>', r'\>').replaceAll('~', r'\~');

String _convertInline(String text) {
  final result = StringBuffer();
  var end = 0;
  for (final match in _inline.allMatches(text)) {
    result.write(_escapeText(text.substring(end, match.start)));
    final token = match[0]!;
    if (token.startsWith('`')) {
      result.write(token);
    } else if (match[1] != null) {
      result.write(
        '#link(${typstString(match[2]!)})[${_convertInline(match[1]!)}]',
      );
    } else if (token.startsWith('http')) {
      final url = token.replaceFirst(RegExp(r'[.,;:!?)]+$'), '');
      result.write('#link(${typstString(url)})');
      result.write(_escapeText(token.substring(url.length)));
    } else if (match[3] != null) {
      result.write('*${_convertInline(match[3]!)}*');
    } else {
      result.write('_${_convertInline(match[4] ?? match[5]!)}_');
    }
    end = match.end;
  }
  result.write(_escapeText(text.substring(end)));
  return result.toString();
}

final _fence = RegExp(r'^(\s*)(`{3,}|~{3,})\s*([\w+-]*)');

/// A cell of the row under a table's names: `---`, `:--:`.
final _tableRule = RegExp(r'^:?-+:?$');

/// The cells of a Markdown table row, or null for a line that is none. `\|`
/// is a `|` in a cell.
List<String>? _cells(String line) {
  final parts = line.trim().split(RegExp(r'(?<!\\)\|'));
  if (parts.length < 2) return null;
  if (parts.first.isEmpty) parts.removeAt(0);
  if (parts.isNotEmpty && parts.last.isEmpty) parts.removeLast();
  return [for (final part in parts) part.trim().replaceAll(r'\|', '|')];
}

String _table(List<List<String>> rows) {
  final columns = rows.fold(0, (n, row) => row.length > n ? row.length : n);
  String cells(List<String> row) => [
    for (var c = 0; c < columns; c++)
      '[${c < row.length ? _convertCell(row[c]) : ''}]',
  ].join(', ');
  return [
    '#table(',
    '  columns: $columns,',
    '  table.header(${cells(rows.first)}),',
    for (final row in rows.skip(1)) '  ${cells(row)},',
    ')',
  ].join('\n');
}

/// A cell's text must not start a heading or a list inside its brackets.
String _convertCell(String text) {
  final converted = _convertInline(text);
  return RegExp(r'^(=|[-+/]\s)').hasMatch(converted)
      ? '\\$converted'
      : converted;
}

String markdownToTypst(String markdown, {int headingOffset = 0}) {
  final lines = markdown.split('\n');
  final out = <String>[];
  for (var i = 0; i < lines.length; i++) {
    final open = _fence.firstMatch(lines[i]);
    if (open == null) {
      final names = _cells(lines[i]);
      final rule = names != null && i + 1 < lines.length
          ? _cells(lines[i + 1])
          : null;
      if (rule != null &&
          rule.isNotEmpty &&
          rule.length == names!.length &&
          rule.every(_tableRule.hasMatch)) {
        final rows = [names];
        for (i += 2; i < lines.length; i++) {
          final row = _cells(lines[i]);
          if (row == null) break;
          rows.add(row);
        }
        i--;
        out.add(_table(rows));
        continue;
      }
      out.add(_convertLine(lines[i], headingOffset));
      continue;
    }
    final fence = open[2]!;
    var close = i + 1;
    while (close < lines.length) {
      final marker = _fence.firstMatch(lines[close]);
      if (marker != null &&
          marker[2]![0] == fence[0] &&
          marker[2]!.length >= fence.length) {
        break;
      }
      close++;
    }
    final body = lines.sublist(i + 1, close);
    final closed = close < lines.length;
    // Text that ends in a line break has its last line empty.
    if (!closed && body.isNotEmpty && body.last.isEmpty) body.removeLast();
    // Typst's raw text has backticks only, and ends at the first run as long
    // as its own.
    var ticks = fence.length;
    for (final run in RegExp('`{3,}').allMatches(body.join('\n'))) {
      if (run[0]!.length >= ticks) ticks = run[0]!.length + 1;
    }
    final mark = '`' * ticks;
    final same = mark == fence;
    out
      ..add(same ? lines[i] : '${open[1]}$mark${open[3]}')
      ..addAll(body)
      ..add(same && closed ? lines[close] : '${open[1]}$mark');
    i = close;
  }
  return out.join('\n');
}

String _convertLine(String line, int headingOffset) {
  final heading = RegExp(r'^(#{1,6})\s+(.*)$').firstMatch(line);
  if (heading != null) {
    final level = heading[1]!.length + headingOffset;
    return '${'=' * (level < 1 ? 1 : level)} ${_convertInline(heading[2]!)}';
  }
  final list = RegExp(r'^(\s*)([-+*]|\d+\.)\s+(.*)$').firstMatch(line);
  if (list != null) {
    // In Typst "+" counts and "*" is bold.
    final bullet = RegExp(r'^\d').hasMatch(list[2]!) ? '+' : '-';
    return '${list[1]}$bullet ${_convertInline(list[3]!)}';
  }
  final converted = _convertInline(line);
  return converted.startsWith('=') ? '\\$converted' : converted;
}
