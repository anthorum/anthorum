class CsvDialect {
  const CsvDialect({this.delimiter = ',', this.eol = '\n', this.bom = false});

  final String delimiter;
  final String eol;
  final bool bom;
}

class _CsvRecord {
  const _CsvRecord(
    this.cells,
    this.start,
    this.end,
    this.fields,
    this.contentEnd,
  );

  final List<String> cells;
  final int start;
  final int end;

  /// Raw `[start, end)` of each field (quotes included), and where the record
  /// ends before its line ending.
  final List<(int, int)> fields;
  final int contentEnd;

  /// A blank line: one empty, unquoted field.
  bool get isBlank => fields.length == 1 && fields[0].$1 == fields[0].$2;
}

class CsvDocument {
  CsvDocument._(
    this._text,
    this._dialect,
    this._header,
    this._headerEnd,
    this._headerRecord,
    this._records,
  );

  factory CsvDocument.parse(String text) {
    final bom = text.startsWith('\uFEFF');
    final source = bom ? text.substring(1) : text;
    final eolIndex = source.indexOf('\n');
    final eol = eolIndex > 0 && source.codeUnitAt(eolIndex - 1) == 13
        ? '\r\n'
        : '\n';
    var delimiter = ',';
    if (source.isNotEmpty) {
      final counts = <String, int>{',': 0, ';': 0, '\t': 0};
      var quoted = false;
      final lineEnd = source.indexOf('\n');
      final limit = lineEnd < 0 ? source.length : lineEnd;
      for (var i = 0; i < limit; i++) {
        final char = source[i];
        if (char == '"') {
          if (quoted && i + 1 < limit && source[i + 1] == '"') {
            i++;
          } else {
            quoted = !quoted;
          }
        } else if (!quoted && counts.containsKey(char)) {
          counts[char] = counts[char]! + 1;
        }
      }
      for (final candidate in [';', '\t']) {
        if (counts[candidate]! > counts[delimiter]!) delimiter = candidate;
      }
    }
    final records = _parseRecords(source, delimiter);
    final header = records.isEmpty ? <String>[] : records.first.cells;
    return CsvDocument._(
      source,
      CsvDialect(delimiter: delimiter, eol: eol, bom: bom),
      header,
      records.isEmpty ? 0 : records.first.end,
      records.isEmpty ? null : records.first,
      records.length < 2 ? <_CsvRecord>[] : records.sublist(1),
    );
  }

  final String _text;
  final CsvDialect _dialect;
  final List<String> _header;
  final int _headerEnd;
  final _CsvRecord? _headerRecord;
  final List<_CsvRecord> _records;

  String get text => _text;
  CsvDialect get dialect => _dialect;
  List<String> get header => List.unmodifiable(_header);

  /// Data rows, each padded with '' to the header length (a blank or short
  /// line must not make callers index past the end).
  List<List<String>> get rows => List.unmodifiable(
    _records.map(
      (record) => List<String>.unmodifiable([
        ...record.cells,
        for (var i = record.cells.length; i < _header.length; i++) '',
      ]),
    ),
  );

  String toText({
    Map<int, List<String>> edits = const {},
    List<List<String>> added = const [],
    Set<int> deleted = const {},
  }) {
    final out = StringBuffer();
    if (_dialect.bom) out.write('\uFEFF');
    out.write(_text.substring(0, _headerEnd));
    for (var i = 0; i < _records.length; i++) {
      if (deleted.contains(i)) continue;
      final record = _records[i];
      final replacement = edits[i];
      if (replacement == null) {
        out.write(_text.substring(record.start, record.end));
      } else {
        // Keep this row's own line ending (files can mix \r\n and \n).
        final raw = _text.substring(record.start, record.end);
        out
          ..write(encodeCsvRow(replacement, _dialect))
          ..write(
            raw.endsWith('\r\n')
                ? '\r\n'
                : raw.endsWith('\n') || raw.endsWith('\r')
                ? raw[raw.length - 1]
                : '',
          );
      }
    }
    if (added.isNotEmpty) {
      final current = out.toString();
      if (current.isNotEmpty &&
          !current.endsWith('\n') &&
          !current.endsWith('\r')) {
        out.write(_dialect.eol);
      }
    }
    for (final row in added) {
      out
        ..write(encodeCsvRow(row, _dialect))
        ..write(_dialect.eol);
    }
    return out.toString();
  }

  /// The text after one column was renamed, added or deleted, or null when
  /// [header] and [rows] are not exactly one such change of this document.
  /// Only the touched field changes: rename replaces that header field, add
  /// appends an empty field to the header and every record, delete removes the
  /// field and one adjacent separator. Everything else is copied as written.
  String? columnChangeText(List<String> header, List<List<String>> rows) {
    final old = _header;
    final current = this.rows;
    if (rows.length != current.length) return null;
    bool sameRows(List<String> Function(List<String> row) map) {
      for (var r = 0; r < rows.length; r++) {
        final want = map(current[r]);
        if (rows[r].length != want.length) return false;
        for (var c = 0; c < want.length; c++) {
          if (rows[r][c] != want[c]) return false;
        }
      }
      return true;
    }

    final edits = <int, (int, int, String)>{}; // record -> splice
    final headerRecord = _headerRecord;
    if (headerRecord == null) return null;
    (int, int, String)? headerEdit;
    final delimiter = _dialect.delimiter;
    if (header.length == old.length) {
      final changed = [
        for (var i = 0; i < old.length; i++)
          if (header[i] != old[i]) i,
      ];
      if (changed.length != 1 || !sameRows((row) => row)) return null;
      final field = headerRecord.fields[changed.single];
      headerEdit = (
        field.$1,
        field.$2,
        encodeCsvRow([header[changed.single]], _dialect),
      );
    } else if (header.length == old.length + 1) {
      for (var i = 0; i < old.length; i++) {
        if (header[i] != old[i]) return null;
      }
      if (!sameRows((row) => [...row, ''])) return null;
      headerEdit = (
        headerRecord.contentEnd,
        headerRecord.contentEnd,
        '$delimiter${encodeCsvRow([header.last], _dialect)}',
      );
      for (var r = 0; r < _records.length; r++) {
        if (_records[r].isBlank) continue;
        edits[r] = (_records[r].contentEnd, _records[r].contentEnd, delimiter);
      }
    } else if (header.length == old.length - 1) {
      int? index;
      for (var i = 0; i < old.length && index == null; i++) {
        final without = [...old]..removeAt(i);
        var same = true;
        for (var c = 0; c < without.length; c++) {
          if (without[c] != header[c]) same = false;
        }
        if (same && sameRows((row) => [...row]..removeAt(i))) index = i;
      }
      if (index == null) return null;
      final col = index;
      (int, int, String) cut(_CsvRecord record) {
        final f = record.fields;
        if (col < f.length - 1) return (f[col].$1, f[col + 1].$1, '');
        if (col > 0) return (f[col - 1].$2, f[col].$2, '');
        return (f[0].$1, f[0].$2, '');
      }

      headerEdit = cut(headerRecord);
      for (var r = 0; r < _records.length; r++) {
        if (_records[r].isBlank || col >= _records[r].fields.length) continue;
        edits[r] = cut(_records[r]);
      }
    } else {
      return null;
    }
    final splices = [
      headerEdit,
      for (var r = 0; r < _records.length; r++)
        if (edits[r] != null) edits[r]!,
    ];
    final out = StringBuffer();
    if (_dialect.bom) out.write('\uFEFF');
    var at = 0;
    for (final (from, to, text) in splices) {
      out
        ..write(_text.substring(at, from))
        ..write(text);
      at = to;
    }
    out.write(_text.substring(at));
    return out.toString();
  }

  static String encode(
    List<String> header,
    List<List<String>> rows,
    CsvDialect dialect,
  ) =>
      [
        header,
        ...rows,
      ].map((row) => encodeCsvRow(row, dialect)).join(dialect.eol) +
      dialect.eol;
}

List<_CsvRecord> _parseRecords(String source, String delimiter) {
  if (source.isEmpty) return [];
  final records = <_CsvRecord>[];
  var rowStart = 0;
  var i = 0;
  var quoted = false;
  var afterQuote = false;
  var field = StringBuffer();
  final cells = <String>[];
  final spans = <(int, int)>[];
  var fieldStart = 0;

  void finishField() {
    cells.add(field.toString());
    spans.add((fieldStart, i));
    fieldStart = i + 1;
    field = StringBuffer();
    afterQuote = false;
  }

  void finishRecord(int end) {
    finishField();
    records.add(
      _CsvRecord(List.unmodifiable(cells), rowStart, end, List.of(spans), i),
    );
    cells.clear();
    spans.clear();
    rowStart = end;
    fieldStart = end;
  }

  while (i < source.length) {
    final char = source[i];
    if (quoted) {
      if (char == '"') {
        if (i + 1 < source.length && source[i + 1] == '"') {
          field.write('"');
          i += 2;
          continue;
        }
        quoted = false;
        afterQuote = true;
      } else {
        field.write(char);
      }
    } else if (char == '\r' || char == '\n') {
      final end = char == '\r' && i + 1 < source.length && source[i + 1] == '\n'
          ? i + 2
          : i + 1;
      finishRecord(end);
      i = end;
      continue;
    } else if (char == delimiter) {
      finishField();
    } else if (char == '"' && field.isEmpty && !afterQuote) {
      quoted = true;
    } else {
      // Lenient like spreadsheet apps: text after a closing quote is kept.
      field.write(char);
    }
    i++;
  }
  if (quoted) throw const FormatException('Unclosed quoted CSV field');
  if (rowStart < source.length ||
      cells.isNotEmpty ||
      field.isNotEmpty ||
      afterQuote) {
    finishRecord(source.length);
  }
  return records;
}

String encodeCsvRow(List<String> cells, CsvDialect dialect) => cells
    .map((cell) {
      if (cell.contains(dialect.delimiter) ||
          cell.contains('"') ||
          cell.contains('\r') ||
          cell.contains('\n')) {
        return '"${cell.replaceAll('"', '""')}"';
      }
      return cell;
    })
    .join(dialect.delimiter);
