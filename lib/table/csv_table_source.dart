import 'dart:convert';

import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/table.dart';
import 'package:flutter/foundation.dart';

/// `utf8.decode` drops a leading BOM; keep it so the file round-trips.
String _decode(List<int> bytes) {
  final text = utf8.decode(bytes);
  final bom = bytes.length > 2 && bytes[0] == 0xEF && bytes[1] == 0xBB;
  return bom && bytes[2] == 0xBF ? '\uFEFF$text' : text;
}

const _largeText = 200000;

/// A large file is read away from the screen, which would stand still.
Future<CsvDocument> _parse(String text) => text.length < _largeText
    ? Future.value(CsvDocument.parse(text))
    : compute(CsvDocument.parse, text);

/// The columns with their types and choices; reads every cell.
List<TableColumn> _columnsOf((CsvDocument, TableSettings) source) {
  final (document, settings) = source;
  final rows = document.rows;
  return [
    for (final (i, name) in document.header.indexed)
      () {
        final values = [for (final row in rows) row[i]];
        final type = settings.types[name] ?? detectColumnType(values);
        final choices = <String>{
          for (final value in values)
            ...type == ColumnType.multiSelect
                ? splitMultiSelect(value)
                : [if (value.isNotEmpty) value],
          ...?settings.options[name],
        };
        return TableColumn(name, type, options: choices.toList());
      }(),
  ];
}

class CsvTableSource implements TableSource {
  CsvTableSource({required this.storage, required this.path});

  final VaultStorage storage;
  final String path;

  TableSettings _settings = const TableSettings();
  CsvDocument? _document;
  String? _loadedText;
  bool _readOnly = false;

  /// Grows with each file written, see [load].
  int _writes = 0;

  /// The table that the last refused changes were made in: a copy is made of
  /// that one, also when the file has been read again since.
  CsvDocument? _refused;

  String get _sidecar => TableSettings.sidecarPath(path);

  @override
  Future<TableData> load() async {
    final writes = _writes;
    final bytes = await storage.readBytes(path);
    String? notice;
    String text;
    try {
      text = _decode(bytes);
    } on FormatException {
      text = latin1.decode(bytes);
      notice = 'Not UTF-8: opened read-only';
    }
    final document = await _parse(text);
    // A cell was saved meanwhile: what was read can be from before it.
    if (writes != _writes) return load();
    // Together: a save compares the file with the text and writes the document.
    _loadedText = text;
    _document = document;
    _readOnly = notice != null || tableReadOnlyPath(path);
    _settings = const TableSettings();
    if (!_readOnly && await storage.exists(_sidecar)) {
      try {
        _settings = TableSettings.fromJson(
          jsonDecode(await storage.readText(_sidecar)),
        );
      } on FormatException {
        _settings = const TableSettings();
      }
    }
    final columns = text.length < _largeText
        ? _columnsOf((document, _settings))
        : await compute(_columnsOf, (document, _settings));
    final filename = path.split('/').last;
    return TableData(
      title: filename.endsWith('.csv')
          ? filename.substring(0, filename.length - 4)
          : filename,
      columns: columns,
      // Mutable copy: the table screen writes saved rows back in place.
      rows: [for (final row in document.rows) List<String>.of(row)],
      readOnly: _readOnly,
      notice: notice,
    );
  }

  @override
  Future<SaveResult> save(TableChanges changes) async {
    if (_readOnly) return SaveResult.readOnly;
    final document = _document;
    final loadedText = _loadedText;
    if (document == null || loadedText == null) return SaveResult.failed;
    String diskText;
    try {
      diskText = _decode(await storage.readBytes(path));
    } on FormatException {
      _refused = document;
      return SaveResult.changedOnDisk;
    }
    if (diskText != loadedText) {
      _refused = document;
      return SaveResult.changedOnDisk;
    }
    final text = _textWith(document, changes);
    _writes++;
    await storage.writeText(path, text);
    final written = await _parse(text);
    _writes++;
    _loadedText = text;
    _document = written;
    _refused = null;
    return SaveResult.saved;
  }

  static String _textWith(CsvDocument document, TableChanges changes) {
    return changes.allRows != null
        ? (changes.header == null
                  ? null
                  : document.columnChangeText(
                      changes.header!,
                      changes.allRows!,
                    )) ??
              CsvDocument.encode(
                changes.header ?? document.header,
                changes.allRows!,
                document.dialect,
              )
        : changes.header != null
        ? CsvDocument.encode(changes.header!, document.rows, document.dialect)
        : document.toText(
            edits: changes.edited,
            added: changes.added,
            deleted: changes.deleted,
          );
  }

  @override
  Future<String?> saveCopy(TableChanges changes) async {
    final document = _refused ?? _document;
    if (_readOnly || document == null) return null;
    final slash = path.lastIndexOf('/');
    final directory = slash < 0 ? '' : path.substring(0, slash + 1);
    final filename = path.substring(slash + 1);
    final name = filename.endsWith('.csv')
        ? filename.substring(0, filename.length - 4)
        : filename;
    var candidate = '$directory$name (conflict).csv';
    for (var n = 2; await storage.exists(candidate); n++) {
      candidate = '$directory$name (conflict) $n.csv';
    }
    final text = _textWith(document, changes);
    await storage.writeText(candidate, text);
    return candidate;
  }

  @override
  TableSettings get settings => _settings;

  @override
  Future<void> saveSettings(TableSettings settings) async {
    if (_readOnly || tableReadOnlyPath(path)) return;
    _settings = settings;
    await storage.writeText(_sidecar, jsonEncode(settings.toJson()));
  }
}
