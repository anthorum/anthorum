import 'dart:convert';

import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/table.dart';

/// `utf8.decode` drops a leading BOM; keep it so the file round-trips.
String _decode(List<int> bytes) {
  final text = utf8.decode(bytes);
  final bom = bytes.length > 2 && bytes[0] == 0xEF && bytes[1] == 0xBB;
  return bom && bytes[2] == 0xBF ? '\uFEFF$text' : text;
}

class CsvTableSource implements TableSource {
  CsvTableSource({required this.storage, required this.path});

  final VaultStorage storage;
  final String path;

  TableSettings _settings = const TableSettings();
  CsvDocument? _document;
  String? _loadedText;
  bool _readOnly = false;

  String get _sidecar => TableSettings.sidecarPath(path);

  @override
  Future<TableData> load() async {
    final bytes = await storage.readBytes(path);
    String? notice;
    String text;
    try {
      text = _decode(bytes);
    } on FormatException {
      text = latin1.decode(bytes);
      notice = 'Not UTF-8: opened read-only';
    }
    _loadedText = text;
    _readOnly = notice != null || tableReadOnlyPath(path);
    _document = CsvDocument.parse(text);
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
    final document = _document!;
    final columns = [
      for (var i = 0; i < document.header.length; i++)
        () {
          final name = document.header[i];
          final values = document.rows.map((row) => row[i]).toList();
          final type = _settings.types[name] ?? detectColumnType(values);
          final choices = <String>{};
          for (final value in values) {
            choices.addAll(
              type == ColumnType.multiSelect
                  ? splitMultiSelect(value)
                  : value.isEmpty
                  ? const <String>[]
                  : [value],
            );
          }
          choices.addAll(_settings.options[name] ?? const []);
          return TableColumn(name, type, options: choices.toList());
        }(),
    ];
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
      return SaveResult.changedOnDisk;
    }
    if (diskText != loadedText) return SaveResult.changedOnDisk;
    final text = changes.allRows != null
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
    await storage.writeText(path, text);
    _loadedText = text;
    _document = CsvDocument.parse(text);
    return SaveResult.saved;
  }

  @override
  Future<String?> saveCopy(TableChanges changes) async {
    if (_readOnly || _document == null) return null;
    final document = _document!;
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
    final text = changes.allRows != null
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
