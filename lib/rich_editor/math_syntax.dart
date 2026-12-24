/// Where a formula (`$…$`) starts and ends in Typst source. The editor keeps
/// every formula as one protected part, so an edit beside it never rewrites it.
library;

const _dollar = 36;
const _backslash = 92;
const _newline = 10;

/// The exclusive end of the formula that opens at [open] (a `$`), or null when
/// it never closes before [limit]. A `$` in a "quoted text" or after a
/// backslash does not close it. A blank line ends the search, unless
/// [blankLines]: prose with one stray `$` must not swallow the next paragraph.
int? mathEnd(String source, int open, {int? limit, bool blankLines = false}) {
  final end = limit ?? source.length;
  // `$$` is Markdown's habit, no formula in Typst.
  if (open + 1 < end && source.codeUnitAt(open + 1) == _dollar) return null;
  var quoted = false;
  for (var i = open + 1; i < end; i++) {
    switch (source.codeUnitAt(i)) {
      case _backslash:
        i++;
      case 34: // "
        quoted = !quoted;
      case _dollar when !quoted:
        return i + 1;
      case _newline when !blankLines:
        var next = i + 1;
        while (next < end &&
            const {32, 9, 13}.contains(source.codeUnitAt(next))) {
          next++;
        }
        if (next < end && source.codeUnitAt(next) == _newline) return null;
    }
  }
  return null;
}

/// The end of a formula that is a block of its own and starts at [start]:
/// `$ … $`, over one or many lines, with an optional `<label>`, and nothing
/// after it on its last line. Null for a formula inside a sentence.
int? mathBlockEnd(String source, int start, {int? limit}) {
  final end = limit ?? source.length;
  if (start >= end || source.codeUnitAt(start) != _dollar) return null;
  final display =
      start + 1 < end &&
      const {32, 9, 13, 10}.contains(source.codeUnitAt(start + 1));
  final close = mathEnd(source, start, limit: end, blankLines: display);
  if (close == null) return null;
  final newline = source.indexOf('\n', close);
  final lineEnd = newline < 0 || newline > end ? end : newline;
  return _afterBlock.hasMatch(source.substring(close, lineEnd))
      ? lineEnd
      : null;
}

final _afterBlock = RegExp(r'^[ \t]*(?:<[^<>\s]+>)?[ \t\r]*$');

/// Whether [source] is one formula with space inside its dollars, which Typst
/// sets on a line of its own.
bool isDisplayMath(String source) => RegExp(r'^\$\s').hasMatch(source);

/// The formula between the dollars of [source], on one line.
String mathText(String source) {
  final close = source.lastIndexOf(r'$');
  return (close > 0 ? source.substring(1, close) : source)
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

/// The formulas in markup [source], in order. Code between backticks and
/// escaped dollars are not formulas.
List<({int start, int end})> mathSpans(String source) {
  if (!source.contains(r'$')) return const [];
  final spans = <({int start, int end})>[];
  for (var i = 0; i < source.length; i++) {
    switch (source.codeUnitAt(i)) {
      case _backslash:
        i++;
      case 96: // `
        final run = source.startsWith('```', i) ? '```' : '`';
        final close = source.indexOf(run, i + run.length);
        i = close < 0 ? i + run.length - 1 : close + run.length - 1;
      case _dollar when source.startsWith(r'$$', i):
        i++;
      case _dollar:
        final end = mathEnd(source, i);
        if (end != null) {
          spans.add((start: i, end: end));
          i = end - 1;
        }
    }
  }
  return spans;
}

/// The line break that ends the line at [start], or -1: a break inside a
/// formula that opens on this line does not count.
int lineBreakAfterMath(String source, int start, int limit) {
  for (var i = start; i < limit; i++) {
    switch (source.codeUnitAt(i)) {
      case _newline:
        return i;
      case _backslash:
        // Not over a line break: `\` at the end of a line is Typst's break.
        if (i + 1 < limit && source.codeUnitAt(i + 1) != _newline) i++;
      case 96:
        final close = source.indexOf('`', i + 1);
        final newline = source.indexOf('\n', i + 1);
        if (close > 0 && close < limit && (newline < 0 || close < newline)) {
          i = close;
        }
      case _dollar when source.startsWith(r'$$', i):
        i++;
      case _dollar:
        final end = mathEnd(source, i, limit: limit);
        if (end != null) i = end - 1;
    }
  }
  return -1;
}

/// [change] applied to each line of markup [source]; the lines that begin
/// inside a formula stay as they are (`+ e^x` there is no list item).
String mapLinesOutsideMath(String source, String Function(String line) change) {
  final spans = mathSpans(source);
  var offset = 0;
  var span = 0;
  return source
      .split('\n')
      .map((line) {
        final start = offset;
        offset += line.length + 1;
        while (span < spans.length && spans[span].end <= start) {
          span++;
        }
        final inside = span < spans.length && spans[span].start < start;
        return inside ? line : change(line);
      })
      .join('\n');
}

/// Markup [source] without its formulas, to look for list markers in it.
String withoutMath(String source) {
  final spans = mathSpans(source);
  if (spans.isEmpty) return source;
  final buffer = StringBuffer();
  var at = 0;
  for (final span in spans) {
    buffer.write(source.substring(at, span.start));
    at = span.end;
  }
  buffer.write(source.substring(at));
  return buffer.toString();
}
