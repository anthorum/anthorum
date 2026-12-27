import '../values.dart';

/// A half-open range of UTF-16 offsets into the source string.
class TypstRange {
  const TypstRange(this.start, this.end);
  final int start;
  final int end;
}

enum TypstChildKind { cell, header, footer, hline, vline }

/// A named argument `name: value`; [range] covers all of it, [value] the value.
/// [entries] are the ranges of a literal tuple value `(a, b,)` (a top-level comma, no
/// top-level colon), else null.
class TypstArg {
  const TypstArg({
    required this.name,
    required this.range,
    required this.value,
    this.entries,
  });
  final String name;
  final TypstRange range;
  final TypstRange value;
  final List<TypstRange>? entries;
}

/// One child of `#table(...)` or of `table.header(...)` / `table.footer(...)`.
/// [range] covers the whole child (`[a]`, `table.cell(colspan: 2)[b]`, `table.header(...)`).
class TypstChild {
  const TypstChild({
    required this.kind,
    required this.range,
    this.args = const [],
    this.body,
    this.children = const [],
  });
  final TypstChildKind kind;
  final TypstRange range;
  final List<TypstArg> args; // named arguments of the call; empty for `[a]`
  final TypstRange?
  body; // inside the brackets of a cell; null for the other kinds
  final List<TypstChild> children; // cells of a header or footer
}

class TypstTable {
  const TypstTable({
    required this.source,
    required this.range,
    required this.args,
    required this.children,
    required this.columns,
    this.columnsValue,
    this.columnEntries,
  });
  final String source; // the string that was parsed; every range points into it
  final TypstRange range; // `#table(` up to and including the closing `)`
  final List<TypstArg>
  args; // the named arguments of the table, `columns` included
  final List<TypstChild> children;
  final int columns; // number of columns (1 when `columns:` is absent)
  final TypstRange? columnsValue; // the value of `columns:`; null when absent
  final List<TypstRange>?
  columnEntries; // entries of a tuple `columns:`; null for an int or absent
}

({TypstTable? table, String? reason}) parseTypstTable(String source) {
  const notTable = 'This is not a #table(...).';
  const unclosed = 'This table is not closed: edit its source.';
  const spread = 'This table builds cells with a spread (..): edit its source.';
  const code =
      'This table has a cell that is code, not [content]: edit its source.';
  const bodyError =
      'This table has a cell whose body is not [content]: edit its source.';
  const numberError =
      'This table has a cell span or position that is not a number: edit its source.';
  const columnsError =
      'This table has columns: that is not a number or a list of sizes: edit its source.';
  final length = source.length;
  bool whitespace(int i) => source[i].trim().isEmpty;
  int trivia(int i, int end) {
    while (i < end) {
      if (whitespace(i)) {
        i++;
      } else if (source.startsWith('//', i)) {
        final next = source.indexOf('\n', i + 2);
        i = next < 0 || next >= end ? end : next + 1;
      } else if (source.startsWith('/*', i)) {
        final next = source.indexOf('*/', i + 2);
        if (next < 0 || next + 2 > end) throw unclosed;
        i = next + 2;
      } else {
        break;
      }
    }
    return i;
  }

  // Returns the offset after a balanced construct, ignoring its quoted text.
  late int Function(int) balanced;
  balanced = (int start) {
    final open = source[start];
    final close = open == '('
        ? ')'
        : open == '['
        ? ']'
        : '}';
    var i = start + 1;
    while (i < length) {
      final c = source[i];
      if (c == r'\') {
        i += 2;
      } else if (open != '[' && c == '"') {
        i++;
        while (i < length && source[i] != '"') {
          i += source[i] == r'\' ? 2 : 1;
        }
        if (i >= length) throw unclosed;
        i++;
      } else if (open != '[' &&
          (source.startsWith('//', i) || source.startsWith('/*', i))) {
        i = trivia(i, length);
      } else if (c == close) {
        return i + 1;
      } else if (c == '[' || (open != '[' && (c == '(' || c == '{'))) {
        i = balanced(i);
      } else if (open == '[' && c == '#') {
        final match = RegExp(
          r'^#[a-zA-Z_][\w.-]*\(',
        ).firstMatch(source.substring(i));
        i = match == null ? i + 1 : balanced(i + match.end - 1);
      } else {
        i++;
      }
    }
    throw unclosed;
  };

  // Split on delimiters only at the current nesting level.
  List<int> delimiters(int start, int end, String delimiter) {
    final result = <int>[];
    var i = start;
    while (i < end) {
      final c = source[i];
      if (c == '"') {
        i++;
        while (i < end && source[i] != '"') {
          i += source[i] == r'\' ? 2 : 1;
        }
        if (i >= end) throw unclosed;
        i++;
      } else if (source.startsWith('//', i) || source.startsWith('/*', i)) {
        i = trivia(i, end);
      } else if (c == '(' || c == '[' || c == '{') {
        i = balanced(i);
        if (i > end) throw unclosed;
      } else {
        if (c == delimiter) result.add(i);
        i++;
      }
    }
    return result;
  }

  TypstRange trimRange(int start, int end) {
    start = trivia(start, end);
    while (end > start && whitespace(end - 1)) {
      end--;
    }
    return TypstRange(start, end);
  }

  TypstArg? argument(TypstRange range) {
    final colons = delimiters(range.start, range.end, ':');
    if (colons.isEmpty) return null;
    final colon = colons.first;
    final name = source.substring(range.start, colon).trim();
    if (!RegExp(r'^[a-zA-Z_][\w-]*$').hasMatch(name)) return null;
    final value = trimRange(colon + 1, range.end);
    List<TypstRange>? entries;
    if (value.start < value.end &&
        source[value.start] == '(' &&
        balanced(value.start) == value.end) {
      final commas = delimiters(value.start + 1, value.end - 1, ',');
      if (commas.isNotEmpty &&
          delimiters(value.start + 1, value.end - 1, ':').isEmpty) {
        entries = [];
        var start = value.start + 1;
        for (final end in [...commas, value.end - 1]) {
          final entry = trimRange(start, end);
          if (entry.start < entry.end) entries.add(entry);
          start = end + 1;
        }
      }
    }
    return TypstArg(name: name, range: range, value: value, entries: entries);
  }

  late TypstChild Function(TypstRange) child;
  late void Function(int, int, List<TypstArg>, List<TypstChild>) parts;
  parts = (start, end, args, children) {
    var partStart = start;
    for (final partEnd in [...delimiters(start, end, ','), end]) {
      final range = trimRange(partStart, partEnd);
      partStart = partEnd + 1;
      if (range.start == range.end) continue;
      if (source.startsWith('..', range.start)) throw spread;
      final arg = argument(range);
      if (arg != null) {
        args.add(arg);
      } else {
        children.add(child(range));
      }
    }
  };
  child = (range) {
    final start = range.start;
    if (source[start] == '[') {
      final end = balanced(start);
      if (end != range.end) throw code;
      return TypstChild(
        kind: TypstChildKind.cell,
        range: range,
        body: TypstRange(start + 1, end - 1),
      );
    }
    final match = RegExp(
      r'^table\.(cell|header|footer|hline|vline)\(',
    ).firstMatch(source.substring(start, range.end));
    if (match == null) throw code;
    final kind = TypstChildKind.values.byName(match.group(1)!);
    final open = start + match.end - 1;
    final close = balanced(open);
    if (close > range.end) throw unclosed;
    final args = <TypstArg>[];
    final children = <TypstChild>[];
    try {
      parts(open + 1, close - 1, args, children);
    } on String catch (error) {
      if (kind == TypstChildKind.cell && error == code) throw bodyError;
      rethrow;
    }
    TypstRange? body;
    if (kind == TypstChildKind.cell) {
      for (final arg in args) {
        if (['colspan', 'rowspan', 'x', 'y'].contains(arg.name) &&
            !RegExp(
              r'^\d+$',
            ).hasMatch(source.substring(arg.value.start, arg.value.end))) {
          throw numberError;
        }
      }
      if (children.length == 1 &&
          children.single.kind == TypstChildKind.cell &&
          children.single.body != null &&
          close == range.end) {
        body = children.single.body;
      } else if (children.isEmpty &&
          close < range.end &&
          source[close] == '[' &&
          balanced(close) == range.end) {
        body = TypstRange(close + 1, range.end - 1);
      } else {
        throw bodyError;
      }
      children.clear();
    } else if (close != range.end) {
      throw code;
    }
    return TypstChild(
      kind: kind,
      range: range,
      args: args,
      body: body,
      children: children,
    );
  };

  try {
    var start = 0;
    while (start < length && whitespace(start)) {
      start++;
    }
    final marker = RegExp(
      r'^(?:[-+] |\d+\. )',
    ).firstMatch(source.substring(start));
    if (marker != null) {
      start += marker.end;
      while (start < length && whitespace(start)) {
        start++;
      }
    }
    if (!source.startsWith('#table(', start)) {
      return (table: null, reason: notTable);
    }
    final end = balanced(start + 6);
    if (source.substring(end).trim().isNotEmpty) {
      return (table: null, reason: notTable);
    }
    final args = <TypstArg>[];
    final children = <TypstChild>[];
    parts(start + 7, end - 1, args, children);
    var columns = 1;
    TypstRange? columnsValue;
    List<TypstRange>? columnEntries;
    for (final arg in args) {
      if (arg.name != 'columns') continue;
      columnsValue = arg.value;
      columnEntries = arg.entries;
      if (columnEntries != null && columnEntries.isNotEmpty) {
        columns = columnEntries.length;
      } else {
        final value = source.substring(arg.value.start, arg.value.end);
        if (!RegExp(r'^\d+$').hasMatch(value)) throw columnsError;
        columns = int.tryParse(value) ?? 0;
        if (columns < 1) throw columnsError;
      }
    }
    return (
      table: TypstTable(
        source: source,
        range: TypstRange(start, end),
        args: args,
        children: children,
        columns: columns,
        columnsValue: columnsValue,
        columnEntries: columnEntries,
      ),
      reason: null,
    );
  } on String catch (reason) {
    return (table: null, reason: reason);
  }
}

/// The largest table that is placed: a few digits in the source must not take
/// the memory of the device.
const maxTypstTableColumns = 1000;
const maxTypstTableSlots = 200000;
const _tooLarge =
    'This table is too large for the table view: edit its source.';

enum TypstGroup { header, body, footer }

/// A cell of the placed grid. [child] is null for a filler: an empty slot Typst adds.
class PlacedCell {
  const PlacedCell({
    required this.child,
    required this.row,
    required this.column,
    required this.rowSpan,
    required this.colSpan,
    required this.group,
  });
  final TypstChild?
  child; // a `[a]` or `table.cell(...)` child (the inner one inside a header or footer)
  final int row;
  final int column;
  final int rowSpan;
  final int colSpan;
  final TypstGroup group;
}

class TypstGrid {
  const TypstGrid({
    required this.cells,
    required this.rows,
    required this.columns,
    required this.namesRow,
  });
  final List<PlacedCell> cells; // sorted by row, then column; fillers included
  final int rows;
  final int columns;
  final int
  namesRow; // last row of the first header; 0 when the table has no header
}

class TypstTableModel {
  const TypstTableModel({required this.table, required this.grid});
  final TypstTable table;
  final TypstGrid grid;
}

({TypstGrid? grid, String? reason}) placeTypstTable(TypstTable table) {
  final slots = <List<bool>>[];
  final groups = <TypstGroup>[];
  final cells = <PlacedCell>[];
  var cursor = 0;
  var namesRow = 0;
  var foundHeader = false;
  var footerEnd = -1;
  var group = TypstGroup.body;

  void ensureRow(int row, TypstGroup rowGroup) {
    if (row >= maxTypstTableSlots ~/ table.columns) throw _tooLarge;
    while (slots.length <= row) {
      slots.add(List.filled(table.columns, false));
      groups.add(rowGroup);
    }
  }

  int? value(TypstChild child, String name) {
    for (final arg in child.args) {
      if (arg.name == name) {
        final digits = table.source.substring(arg.value.start, arg.value.end);
        return int.tryParse(digits) ?? (throw _tooLarge);
      }
    }
    return null;
  }

  void place(TypstChild child) {
    final width = value(child, 'colspan') ?? 1;
    final height = value(child, 'rowspan') ?? 1;
    final x = value(child, 'x');
    final y = value(child, 'y');
    if (width == 0 || height == 0) throw 'number must be positive';
    if (x != null && x >= table.columns) {
      throw 'cell could not be placed at invalid column $x';
    }
    var row = y ?? (x == null ? cursor ~/ table.columns : 0);
    var column = x ?? (y == null ? cursor % table.columns : 0);
    ensureRow(row, group);
    if (x == null || y == null) {
      while (slots[row][column]) {
        if (x != null) {
          row++;
        } else {
          column++;
          if (column == table.columns) {
            if (y != null) {
              throw 'cell could not be placed at invalid column $column';
            }
            column = 0;
            row++;
          }
        }
        ensureRow(row, group);
      }
    }
    // Not a sum: a huge number would go round to a negative one.
    if (height > maxTypstTableSlots) throw _tooLarge;
    if (width > table.columns - column) {
      throw "cell's colspan would cause it to exceed the available column(s)";
    }
    for (var r = row; r < row + height; r++) {
      ensureRow(r, group);
      for (var c = column; c < column + width; c++) {
        if (slots[r][c]) {
          throw 'attempted to place a second cell at column $c, row $r';
        }
      }
    }
    for (var r = row; r < row + height; r++) {
      for (var c = column; c < column + width; c++) {
        slots[r][c] = true;
      }
    }
    cells.add(
      PlacedCell(
        child: child,
        row: row,
        column: column,
        rowSpan: height,
        colSpan: width,
        group: group,
      ),
    );
    if (x == null && y == null) cursor = row * table.columns + column + width;
  }

  try {
    if (table.columns > maxTypstTableColumns) throw _tooLarge;
    for (final child in table.children) {
      if (child.kind == TypstChildKind.cell) {
        group = TypstGroup.body;
        place(child);
      } else if (child.kind == TypstChildKind.header ||
          child.kind == TypstChildKind.footer) {
        group = child.kind == TypstChildKind.header
            ? TypstGroup.header
            : TypstGroup.footer;
        cursor = slots.length * table.columns;
        for (final inner in child.children) {
          if (inner.kind == TypstChildKind.cell) place(inner);
        }
        if (group == TypstGroup.header && !foundHeader) {
          namesRow = slots.isEmpty ? 0 : slots.length - 1;
          foundHeader = true;
        }
        if (group == TypstGroup.footer) footerEnd = slots.length;
        cursor = slots.length * table.columns;
      }
    }
    if (footerEnd >= 0 && footerEnd != slots.length) {
      throw 'footer must end at the last row';
    }
    for (var r = 0; r < slots.length; r++) {
      for (var c = 0; c < table.columns; c++) {
        if (!slots[r][c]) {
          cells.add(
            PlacedCell(
              child: null,
              row: r,
              column: c,
              rowSpan: 1,
              colSpan: 1,
              group: groups[r],
            ),
          );
        }
      }
    }
    cells.sort(
      (a, b) => a.row != b.row
          ? a.row.compareTo(b.row)
          : a.column.compareTo(b.column),
    );
    return (
      grid: TypstGrid(
        cells: cells,
        rows: slots.length,
        columns: table.columns,
        namesRow: namesRow,
      ),
      reason: null,
    );
  } on String catch (reason) {
    return (grid: null, reason: reason);
  }
}

/// parseTypstTable + placeTypstTable; the first failure's reason.
({TypstTableModel? model, String? reason}) loadTypstTable(String source) {
  final parsed = parseTypstTable(source);
  if (parsed.table == null) return (model: null, reason: parsed.reason);
  final placed = placeTypstTable(parsed.table!);
  if (placed.grid == null) return (model: null, reason: placed.reason);
  return (
    model: TypstTableModel(table: parsed.table!, grid: placed.grid!),
    reason: null,
  );
}

class TypstCellText {
  const TypstCellText(this.text, {required this.bold, required this.plain});
  final String text; // what the table view shows
  final bool bold; // the whole cell is `*...*`
  final bool
  plain; // no unescaped `#` or `$`, no emphasis other than whole-cell bold
}

/// [body] is the source between the brackets of a cell.
TypstCellText typstCellText(String body) {
  final raw = body.trim();
  final emphasis = RegExp(
    r'(?<!\\)(?!(?<=[\p{L}\p{N}])[*_][\p{L}\p{N}])([*_])(.+?)(?<!\\)(?!(?<=[\p{L}\p{N}])\1[\p{L}\p{N}])\1',
    dotAll: true,
    unicode: true,
  );
  bool hasUnescaped(String value, String chars) {
    for (var i = 0; i < value.length; i++) {
      if (value[i] == r'\') {
        i++;
      } else if (chars.contains(value[i])) {
        return true;
      }
    }
    return false;
  }

  final matches = emphasis.allMatches(raw).toList();
  final bold =
      matches.length == 1 &&
      matches.single.start == 0 &&
      matches.single.end == raw.length &&
      matches.single[1] == '*' &&
      !hasUnescaped(matches.single[2]!, '*');
  var plain = !hasUnescaped(raw, r'#$') && (matches.isEmpty || bold);

  String? flatten(String value) {
    final result = StringBuffer();
    var pos = 0;
    var depth = 0;
    while (pos < value.length) {
      if (value[pos] == r'\' && pos + 1 < value.length) {
        result.write(value.substring(pos, pos + 2));
        pos += 2;
        continue;
      }
      if (value[pos] == '#') {
        final rest = value.substring(pos);
        final spacer = RegExp(r'^#h\([^()\[\]]*\)').firstMatch(rest);
        if (spacer != null) {
          pos += spacer.end;
          continue;
        }
        // `#text("...")` with a plain string: show the string (thesis notes use it everywhere).
        final textCall = RegExp(
          r'^#text\("((?:\\.|[^"\\])*)"\)',
        ).firstMatch(rest);
        if (textCall != null) {
          result.write(textCall[1]!.replaceAll(r'\"', '"'));
          pos += textCall.end;
          continue;
        }
        final match = RegExp(
          r'^#(?:strong|emph|underline)\[|^#(?:link|(?:tylog|anthorum)\.ref-note|(?:tylog|anthorum)\.date-ref)\("(?:\\.|[^"\\])*"\)\[',
        ).firstMatch(rest);
        if (match == null) return null;
        final start = pos + match.end;
        var end = start;
        var innerDepth = 1;
        while (end < value.length && innerDepth > 0) {
          if (value[end] == r'\') {
            end += 2;
            continue;
          }
          if (value[end] == '[') innerDepth++;
          if (value[end] == ']') innerDepth--;
          end++;
        }
        if (innerDepth != 0) return null;
        final inner = flatten(value.substring(start, end - 1));
        if (inner == null) return null;
        result.write(inner);
        pos = end;
        continue;
      }
      if (value[pos] == r'$') return null;
      if (value[pos] == '[') depth++;
      if (value[pos] == ']' && --depth < 0) return null;
      result.write(value[pos++]);
    }
    if (depth != 0) return null;
    return result.toString().replaceAllMapped(emphasis, (match) => match[2]!);
  }

  final flattened = flatten(raw);
  if (flattened == null) {
    plain = false;
    return TypstCellText(raw, bold: bold, plain: plain);
  }
  if (RegExp(r'\\\s').hasMatch(flattened)) {
    return TypstCellText(raw, bold: bold, plain: false); // `\ ` is a line break
  }
  return TypstCellText(_unescapeCell(flattened), bold: bold, plain: plain);
}

/// A cell that is one `#strong[...]`, `#link("...")[...]`, `#tylog.ref-note("...")[...]`
/// (and the like) around plain text: [open] is everything up to the inner
/// text, which ends at the cell's last `]`. Null for anything else.
({String open, String inner})? typstCellWrapper(String body) {
  final raw = body.trim();
  final head = RegExp(
    r'^#(?:strong|emph|underline)\[|^#(?:link|(?:tylog|anthorum)\.ref-note|(?:tylog|anthorum)\.date-ref)\("(?:\\.|[^"\\])*"\)\[',
  ).firstMatch(raw);
  if (head == null || !raw.endsWith(']')) return null;
  final inner = raw.substring(head.end, raw.length - 1);
  final text = typstCellText(inner);
  if (!text.plain || text.bold || inner.contains(RegExp(r'(?<!\\)[\[\]]'))) {
    return null;
  }
  return (open: raw.substring(0, head.end), inner: inner);
}

// Typst markup: `\X` is X, `\u{41}` is A (escapeMarkup writes the inverse).
String _unescapeCell(String value) => value.replaceAllMapped(
  RegExp(r'\\u\{([0-9A-Fa-f]{1,6})\}|\\(\S)'),
  (m) =>
      m[1] != null ? String.fromCharCode(int.parse(m[1]!, radix: 16)) : m[2]!,
);

/// The outcome of a patch: the new source, or why it was refused (never both).
class TypstPatch {
  const TypstPatch.ok(String this.source) : reason = null;
  const TypstPatch.refused(String this.reason) : source = null;
  final String? source;
  final String? reason;
}

/// Replaces the text of the cell that covers grid slot ([row], [column]).
///
/// [text] is the cell's shown text. With [asSource] it is the Typst source the
/// user typed in the rich-cell editor: a cell with markup then takes it as
/// typed (a link or emphasis is not kept around it) or refuses it.
TypstPatch patchTypstCellText(
  TypstTableModel model,
  int row,
  int column,
  String text, {
  bool asSource = false,
}) {
  final grid = model.grid;
  if (row < 0 || column < 0 || row >= grid.rows || column >= grid.columns) {
    return const TypstPatch.refused('There is no such cell.');
  }
  final cell = grid.cells.firstWhere(
    (cell) =>
        cell.row <= row &&
        row < cell.row + cell.rowSpan &&
        cell.column <= column &&
        column < cell.column + cell.colSpan,
  );
  final source = model.table.source;
  final body = cell.child?.body;
  var content = escapeMarkup(text);
  if (body != null) {
    final old = typstCellText(source.substring(body.start, body.end));
    // The cell's own text: nothing to write (the app never rewrites an unedited
    // cell). Typed as the source of a cell with markup, it takes that away.
    if (text == old.text && (!asSource || old.plain)) {
      return TypstPatch.ok(source);
    }
    final wrapper = asSource
        ? null
        : typstCellWrapper(source.substring(body.start, body.end));
    if (old.plain) {
      if (old.bold && text.isNotEmpty) {
        content = '*${escapeMarkup(text, marked: true)}*';
      }
    } else if (wrapper != null) {
      // Keep the link or emphasis; only its text is edited.
      if (text.isNotEmpty) content = '${wrapper.open}$content]';
    } else {
      final stack = <String>[];
      var quoted = false;
      for (var i = 0; i < text.length; i++) {
        final char = text[i];
        if (char == r'\') {
          if (++i == text.length) {
            return const TypstPatch.refused(
              'The text ends with a lone backslash.',
            );
          }
        } else if (char == '"') {
          quoted = !quoted;
        } else if (!quoted) {
          if ('([{'.contains(char)) {
            stack.add(char);
          } else if (')]}'.contains(char)) {
            final index = ')]}'.indexOf(char);
            if (stack.isEmpty || stack.removeLast() != '([{'[index]) {
              return const TypstPatch.refused(
                'The text has an unclosed bracket, parenthesis, brace or quote.',
              );
            }
          }
        }
      }
      if (quoted || stack.isNotEmpty) {
        return const TypstPatch.refused(
          'The text has an unclosed bracket, parenthesis, brace or quote.',
        );
      }
      content = text;
    }
    final after = source.replaceRange(body.start, body.end, content);
    return _verified(
      model,
      after,
      (newGrid) => newGrid.cells.any(
        (c) =>
            c.child != null &&
            c.row == cell.row &&
            c.column == cell.column &&
            c.rowSpan == cell.rowSpan &&
            c.colSpan == cell.colSpan,
      ),
    );
  }

  bool atSlot(TypstGrid result, int bodyStart) => result.cells.any(
    (c) =>
        c.child != null &&
        c.row == row &&
        c.column == column &&
        c.child!.body!.start == bodyStart &&
        result.cells.where((other) => other.child != null).length ==
            grid.cells.where((other) => other.child != null).length + 1,
  );

  final groupCells = grid.cells
      .where((c) => c.group == cell.group && c.child != null)
      .toList();
  TypstChild? last;
  if (cell.group == TypstGroup.body) {
    final bodyChildren = model.table.children
        .where(
          (c) =>
              c.kind != TypstChildKind.header &&
              c.kind != TypstChildKind.footer,
        )
        .toList();
    if (bodyChildren.isNotEmpty) last = bodyChildren.last;
  } else {
    for (final group in model.table.children) {
      if (group.children.any(
            (child) => groupCells.any((c) => identical(c.child, child)),
          ) &&
          group.children.any(
            (child) => groupCells.any(
              (c) => identical(c.child, child) && c.row == row,
            ),
          )) {
        if (group.children.isNotEmpty) last = group.children.last;
        break;
      }
    }
  }
  if (last != null) {
    final after = source.replaceRange(
      last.range.end,
      last.range.end,
      ', [$content]',
    );
    final result = _verified(
      model,
      after,
      (grid) => atSlot(grid, last!.range.end + 3),
    );
    if (result.source != null) return result;
  }
  final bodyChildren = model.table.children
      .where(
        (c) =>
            c.kind != TypstChildKind.header && c.kind != TypstChildKind.footer,
      )
      .toList();
  if (bodyChildren.isEmpty) {
    return const TypstPatch.refused(
      "This change could not be applied: edit the table's source.",
    );
  }
  final offset = bodyChildren.last.range.end;
  final prefix = ', table.cell(x: $column, y: $row)[';
  final after = source.replaceRange(offset, offset, '$prefix$content]');
  return _verified(
    model,
    after,
    (grid) => atSlot(grid, offset + prefix.length),
  );
}

TypstPatch _verified(
  TypstTableModel before,
  String after,
  bool Function(TypstGrid) check,
) {
  final loaded = loadTypstTable(after).model;
  if (loaded == null || !check(loaded.grid)) {
    return const TypstPatch.refused(
      "This change could not be applied: edit the table's source.",
    );
  }
  return TypstPatch.ok(after);
}

// Remove adjacent children together, preserving separators on the remaining line.
List<TypstRange> _removeChildren(String source, List<TypstChild> children) {
  final sorted = [...children]
    ..sort((a, b) => a.range.start.compareTo(b.range.start));
  final ranges = <TypstRange>[];
  for (var i = 0; i < sorted.length; i++) {
    var start = sorted[i].range.start;
    var end = sorted[i].range.end;
    while (i + 1 < sorted.length &&
        RegExp(
          r'^, *$',
        ).hasMatch(source.substring(end, sorted[i + 1].range.start))) {
      end = sorted[++i].range.end;
    }
    final lineStart = source.lastIndexOf('\n', start - 1) + 1;
    final newline = source.indexOf('\n', end);
    final lineEnd = newline < 0 ? source.length : newline;
    final prefix = source.substring(lineStart, start);
    final suffix = source.substring(end, lineEnd);
    if (newline >= 0 &&
        prefix.trim().isEmpty &&
        RegExp(r'^,?\s*$').hasMatch(suffix)) {
      start = lineStart;
      end = newline + 1;
    } else {
      final after = RegExp(r'^, *').firstMatch(suffix);
      if (after != null &&
          after.end < suffix.length &&
          !')]}'.contains(suffix[after.end])) {
        end += after.end;
      } else {
        final before = RegExp(r', *$').firstMatch(prefix);
        if (before != null) start = lineStart + before.start;
      }
    }
    ranges.add(TypstRange(start, end));
  }
  return ranges;
}

bool _survivorsMatch(
  TypstTableModel before,
  TypstGrid after,
  String source,
  int Function(PlacedCell) targetRow, {
  Set<TypstChild> removed = const {},
  int? deletedRow,
}) {
  final oldCells = before.grid.cells
      .where((c) => c.child != null && !removed.contains(c.child))
      .toList();
  final newCells = after.cells.where((c) => c.child != null).toList();
  for (final old in oldCells) {
    final body = old.child!.body!;
    final text = before.table.source.substring(body.start, body.end);
    if (!newCells.any(
      (c) =>
          c.row == targetRow(old) &&
          c.column == old.column &&
          c.colSpan == old.colSpan &&
          c.rowSpan ==
              old.rowSpan -
                  ((deletedRow != null &&
                          old.row < deletedRow &&
                          old.row + old.rowSpan > deletedRow)
                      ? 1
                      : 0) &&
          source.substring(c.child!.body!.start, c.child!.body!.end) == text,
    )) {
      return false;
    }
  }
  return true;
}

/// Adds one empty row after the last body row (before a footer).
TypstPatch addTypstRow(TypstTableModel model) {
  final grid = model.grid;
  final cells = grid.cells.where((c) => c.child != null).toList();
  if (cells.isEmpty) {
    return const TypstPatch.refused('This table has no cells.');
  }
  final beforeFooter = model.table.children
      .takeWhile((c) => c.kind != TypstChildKind.footer)
      .toList();
  if (beforeFooter.isEmpty) {
    return const TypstPatch.refused(
      "This change could not be applied: edit the table's source.",
    );
  }
  final last = beforeFooter.last;
  final bodyCells = cells.where((c) => c.group != TypstGroup.footer).toList();
  if (bodyCells.isEmpty) {
    return const TypstPatch.refused(
      "This change could not be applied: edit the table's source.",
    );
  }
  final row = bodyCells
      .map((c) => c.row + c.rowSpan)
      .reduce((a, b) => a > b ? a : b);
  final fillers = grid.cells
      .where((c) => c.row == row - 1 && c.child == null)
      .length;
  final source = model.table.source;
  final lineStart = source.lastIndexOf('\n', last.range.start - 1) + 1;
  final prefix = source.substring(lineStart, last.range.start);
  final indent = RegExp(r'^[ \t]*').firstMatch(prefix)!.group(0)!;
  final insertion =
      '${List.filled(fillers, ', []').join()},\n$indent${List.filled(grid.columns, '[]').join(', ')}';
  final after = source.replaceRange(last.range.end, last.range.end, insertion);
  return _verified(
    model,
    after,
    (result) =>
        result.rows == grid.rows + 1 &&
        _survivorsMatch(
          model,
          result,
          after,
          (c) => c.row >= row ? c.row + 1 : c.row,
        ) &&
        result.cells
                .where(
                  (c) =>
                      c.row == row &&
                      c.child != null &&
                      c.rowSpan == 1 &&
                      c.colSpan == 1,
                )
                .length ==
            grid.columns,
  );
}

/// Deletes grid row [row].
TypstPatch deleteTypstRow(TypstTableModel model, int row) {
  final grid = model.grid;
  if (row < 0 || row >= grid.rows) {
    return const TypstPatch.refused('There is no such row.');
  }
  if (row == grid.namesRow) {
    return const TypstPatch.refused(
      'The first row holds the column names and cannot be deleted.',
    );
  }
  final starting = grid.cells
      .where((c) => c.child != null && c.row == row)
      .toList();
  if (starting.any((c) => c.rowSpan > 1)) {
    return const TypstPatch.refused(
      "This row holds a merged cell: edit the table's source to delete it.",
    );
  }
  final removed = starting.map((c) => c.child!).toSet();
  final children = <TypstChild>[];
  for (final child in model.table.children) {
    if (child.kind == TypstChildKind.header ||
        child.kind == TypstChildKind.footer) {
      final selected = child.children.where(removed.contains).toList();
      if (selected.isNotEmpty && selected.length == child.children.length) {
        children.add(child);
      } else {
        children.addAll(selected);
      }
    } else if (removed.contains(child)) {
      children.add(child);
    }
  }
  final source = model.table.source;
  final edits = <(TypstRange, String)>[
    for (final range in _removeChildren(source, children)) (range, ''),
    for (final cell in grid.cells.where(
      (c) => c.child != null && c.row < row && c.row + c.rowSpan > row,
    ))
      (
        cell.child!.args.firstWhere((a) => a.name == 'rowspan').value,
        '${cell.rowSpan - 1}',
      ),
  ]..sort((a, b) => b.$1.start.compareTo(a.$1.start));
  var after = source;
  for (final edit in edits) {
    after = after.replaceRange(edit.$1.start, edit.$1.end, edit.$2);
  }
  return _verified(
    model,
    after,
    (result) =>
        result.rows == grid.rows - 1 &&
        result.cells.where((c) => c.child != null).length ==
            grid.cells.where((c) => c.child != null).length - removed.length &&
        _survivorsMatch(
          model,
          result,
          after,
          (c) => c.row > row ? c.row - 1 : c.row,
          removed: removed,
          deletedRow: row,
        ),
  );
}

// The per-column entries of an argument: a literal tuple `(a, b)`, or the tuple
// of a column-indexed function `(x, y) => (a, b).at(x)`, any parameter names
// (W58.14: 21 vault tables, e.g. `(col, row) => (..).at(col)`).
List<TypstRange>? _columnEntriesOf(String source, TypstArg arg) {
  if (arg.entries != null) return arg.entries;
  final value = source.substring(arg.value.start, arg.value.end);
  final match = RegExp(
    r'^\(\s*([A-Za-z_][\w-]*)\s*,\s*[A-Za-z_][\w-]*\s*\)\s*=>\s*\((.*)\)\.at\(\s*\1\s*\)\s*$',
    dotAll: true,
  ).firstMatch(value);
  if (match == null) return null;
  final open = value.indexOf('(', value.indexOf('=>'));
  final inner = match[2]!;
  final base = arg.value.start + open + 1;
  final entries = <TypstRange>[];
  var depth = 0, quoted = false, start = 0;
  void add(int end) {
    var a = start, b = end;
    while (a < b && inner[a].trim().isEmpty) {
      a++;
    }
    while (b > a && inner[b - 1].trim().isEmpty) {
      b--;
    }
    if (a < b) entries.add(TypstRange(base + a, base + b));
  }

  for (var i = 0; i < inner.length; i++) {
    final c = inner[i];
    if (c == r'\') {
      i++;
    } else if (c == '"') {
      quoted = !quoted;
    } else if (!quoted && '([{'.contains(c)) {
      depth++;
    } else if (!quoted && ')]}'.contains(c)) {
      depth--;
    } else if (!quoted && depth == 0 && c == ',') {
      add(i);
      start = i + 1;
    } else if (!quoted && depth == 0 && c == ':') {
      return null; // a dictionary, not a tuple
    }
  }
  if (depth != 0 || quoted) return null;
  add(inner.length);
  return entries.length < 2 ? null : entries;
}

// Edit tuple entries using the same separator handling as table children.
List<TypstRange> _removeEntries(String source, List<TypstRange> entries) =>
    _removeChildren(source, [
      for (final entry in entries)
        TypstChild(kind: TypstChildKind.cell, range: entry),
    ]);

/// Appends a column; the names row gets [name].
TypstPatch addTypstColumn(TypstTableModel model, String name) {
  final table = model.table;
  final grid = model.grid;
  final source = table.source;
  if (table.columnsValue == null) {
    return const TypstPatch.refused(
      "This table has no columns: argument: edit its source.",
    );
  }
  const reason = "This column could not be added: edit the table's source.";
  final edits = <(TypstRange, String)>[];
  void appendEntry(List<TypstRange> entries, String value) {
    final end = entries.last.end;
    edits.add((TypstRange(end, end), ', $value'));
  }

  if (table.columnEntries case final entries?) {
    appendEntry(entries, 'auto');
  } else {
    edits.add((table.columnsValue!, '${grid.columns + 1}'));
  }
  for (final arg in table.args) {
    final entries = _columnEntriesOf(source, arg);
    if (arg.name != 'columns' && entries?.length == grid.columns) {
      appendEntry(
        entries!,
        source.substring(entries.last.start, entries.last.end),
      );
    }
  }
  var added = 0;
  final extraRow =
      grid.rows == 1 &&
      grid.cells.any((c) => c.child != null && c.group == TypstGroup.body);
  for (var row = 0; row < grid.rows; row++) {
    final starting = grid.cells
        .where((c) => c.row == row && c.child != null)
        .toList();
    final fillers = grid.cells
        .where((c) => c.row == row && c.child == null)
        .length;
    if (starting.isEmpty) {
      if (fillers > 0) return const TypstPatch.refused(reason);
      continue;
    }
    final last = starting.reduce(
      (a, b) => a.child!.range.end > b.child!.range.end ? a : b,
    );
    final content = row == grid.namesRow ? escapeMarkup(name) : '';
    // Bold only when every names cell is whole-cell bold (W58.6), not the last.
    final bold =
        row == grid.namesRow &&
        content.isNotEmpty &&
        starting.every(
          (c) =>
              c.child!.body != null &&
              typstCellText(
                source.substring(c.child!.body!.start, c.child!.body!.end),
              ).bold,
        );
    final value = bold ? '*$content*' : content;
    final insertion =
        '${List.filled(fillers, ', []').join()}, [$value]${extraRow ? ', []' : ''}';
    final end = last.child!.range.end;
    edits.add((TypstRange(end, end), insertion));
    added += fillers + 1 + (extraRow ? 1 : 0);
  }
  edits.sort((a, b) => b.$1.start.compareTo(a.$1.start));
  var after = source;
  for (final edit in edits) {
    after = after.replaceRange(edit.$1.start, edit.$1.end, edit.$2);
  }
  final result = _verified(
    model,
    after,
    (next) =>
        next.columns == grid.columns + 1 &&
        next.rows == grid.rows + (extraRow ? 1 : 0) &&
        (!extraRow ||
            next.cells.any(
              (c) =>
                  c.row == 1 &&
                  c.column == 0 &&
                  c.child != null &&
                  c.child!.body!.start == c.child!.body!.end,
            )) &&
        next.cells.where((c) => c.child != null).length ==
            grid.cells.where((c) => c.child != null).length + added &&
        _survivorsMatch(model, next, after, (c) => c.row) &&
        next.cells
                .where((c) => c.child != null && c.column == grid.columns)
                .length ==
            grid.cells
                .where((c) => c.row < grid.rows && c.child != null)
                .map((c) => c.row)
                .toSet()
                .length,
  );
  return result.source == null ? const TypstPatch.refused(reason) : result;
}

/// Deletes grid column [column].
TypstPatch deleteTypstColumn(TypstTableModel model, int column) {
  final table = model.table;
  final grid = model.grid;
  if (column < 0 || column >= grid.columns) {
    return const TypstPatch.refused('There is no such column.');
  }
  if (grid.columns == 1) {
    return const TypstPatch.refused('A table needs at least one column.');
  }
  const reason = "This column could not be deleted: edit the table's source.";
  if (table.columnsValue == null) return const TypstPatch.refused(reason);
  final source = table.source;
  final edits = <(TypstRange, String)>[];
  if (table.columnEntries case final entries?) {
    for (final range in _removeEntries(source, [entries[column]])) {
      edits.add((range, ''));
    }
  } else {
    edits.add((table.columnsValue!, '${grid.columns - 1}'));
  }
  for (final arg in table.args) {
    final entries = _columnEntriesOf(source, arg);
    if (arg.name != 'columns' && entries?.length == grid.columns) {
      for (final range in _removeEntries(source, [entries![column]])) {
        edits.add((range, ''));
      }
      // `(right).at(x)` is no tuple: a function's last entry keeps a comma.
      if (arg.entries == null &&
          entries.length == 2 &&
          !source.substring(entries.last.end).trimLeft().startsWith(',')) {
        final kept = entries[column == 0 ? 1 : 0];
        edits.add((TypstRange(kept.end, kept.end), ','));
      }
    }
  }
  final cells = grid.cells.where((c) => c.child != null).toList();
  final removed = cells
      .where((c) => c.column == column && c.colSpan == 1)
      .map((c) => c.child!)
      .toSet();
  final children = <TypstChild>[];
  for (final child in table.children) {
    if (child.kind == TypstChildKind.header ||
        child.kind == TypstChildKind.footer) {
      final selected = child.children.where(removed.contains).toList();
      if (selected.isNotEmpty && selected.length == child.children.length) {
        children.add(child);
      } else {
        children.addAll(selected);
      }
    } else if (removed.contains(child)) {
      children.add(child);
    }
  }
  for (final range in _removeChildren(source, children)) {
    edits.add((range, ''));
  }
  for (final cell in cells.where(
    (c) => c.column <= column && c.column + c.colSpan > column && c.colSpan > 1,
  )) {
    edits.add((
      cell.child!.args.firstWhere((a) => a.name == 'colspan').value,
      '${cell.colSpan - 1}',
    ));
  }
  edits.sort((a, b) => b.$1.start.compareTo(a.$1.start));
  var after = source;
  for (final edit in edits) {
    after = after.replaceRange(edit.$1.start, edit.$1.end, edit.$2);
  }
  final result = _verified(model, after, (next) {
    final survivors = next.cells.where((c) => c.child != null).toList();
    if (next.columns != grid.columns - 1 ||
        next.rows != grid.rows ||
        survivors.length != cells.length - removed.length) {
      return false;
    }
    for (final old in cells.where((c) => !removed.contains(c.child))) {
      final body = old.child!.body!;
      final text = source.substring(body.start, body.end);
      final target = old.column > column ? old.column - 1 : old.column;
      final span =
          old.colSpan -
          (old.column <= column && old.column + old.colSpan > column ? 1 : 0);
      final index = survivors.indexWhere(
        (c) =>
            c.row == old.row &&
            c.column == target &&
            c.rowSpan == old.rowSpan &&
            c.colSpan == span &&
            after.substring(c.child!.body!.start, c.child!.body!.end) == text,
      );
      if (index < 0) return false;
      survivors.removeAt(index);
    }
    return true;
  });
  return result.source == null ? const TypstPatch.refused(reason) : result;
}
