import 'dart:async';
import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart'
    show UnreadableSettings, readSettingsJson;
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/write_turns.dart';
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

  /// The settings file as it was read or written last; empty when there was
  /// none.
  Map _settingsRead = const {};
  CsvDocument? _document;
  String? _loadedText;
  bool _readOnly = false;

  /// Grows with each file written, see [load].
  int _writes = 0;

  /// The save that runs now, see [load].
  Future<void>? _saving;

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
    var settings = const {};
    if (!_readOnly) {
      try {
        settings = await _readSettings();
      } on UnreadableSettings {
        // The table opens without them; [saveSettings] says so.
      }
    }
    _settingsRead = settings;
    _settings = TableSettings.fromJson(settings);
    final columns = text.length < _largeText
        ? _columnsOf((document, _settings))
        : await compute(_columnsOf, (document, _settings));
    // The same for a cell saved since: the next edit writes the whole row, and
    // the old text would come back with it.
    await _saving;
    if (writes != _writes) return load();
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
    final done = Completer<void>();
    final mine = _saving = done.future;
    try {
      return await _save(changes);
    } finally {
      if (identical(_saving, mine)) _saving = null;
      done.complete();
    }
  }

  Future<SaveResult> _save(TableChanges changes) async {
    if (_readOnly) return SaveResult.readOnly;
    final document = _document;
    final loadedText = _loadedText;
    if (document == null || loadedText == null) return SaveResult.failed;
    // A sync that brings the file waits, and sees what was written here.
    final text = await inWriteTurn(storage, path, () async {
      try {
        if (_decode(await storage.readBytes(path)) != loadedText) return null;
      } on FormatException {
        return null;
      }
      final text = _textWith(document, changes);
      _writes++;
      await storage.writeText(path, text);
      return text;
    });
    if (text == null) {
      _refused = document;
      return SaveResult.changedOnDisk;
    }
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
    final text = _textWith(document, changes);
    var candidate = '$directory$name (conflict).csv';
    for (var n = 2; !await _writeNew(candidate, text); n++) {
      candidate = '$directory$name (conflict) $n.csv';
    }
    return candidate;
  }

  /// Writes [path]; false when there is such a file already.
  Future<bool> _writeNew(String path, String text) =>
      inWriteTurn(storage, path, () async {
        if (await storage.exists(path)) return false;
        await storage.writeText(path, text);
        return true;
      });

  /// Empty when there is no settings file. Throws [UnreadableSettings] when it
  /// is damaged or from a newer version.
  Future<Map> _readSettings() async {
    final json = await readSettingsJson(storage, _sidecar);
    if (json == null) return const {};
    final version = json is Map ? json['version'] : null;
    if (json is Map && (version == 1 || version == 2)) return json;
    throw UnreadableSettings(
      storage,
      _sidecar,
      newer: version is int && version > 2,
    );
  }

  /// [mine] with what [theirs] changed since [read]; where both changed the
  /// same setting, mine stays.
  static Map _joined(Map read, Map mine, Map theirs) {
    final joined = {...theirs};
    for (final key in {...read.keys, ...mine.keys}) {
      if (_sameJson(mine[key], read[key])) continue;
      if ((mine[key], theirs[key]) case (final Map my, final Map their)) {
        final before = read[key];
        joined[key] = _joined(before is Map ? before : const {}, my, their);
      } else if (mine.containsKey(key)) {
        joined[key] = mine[key];
      } else {
        joined.remove(key);
      }
    }
    return joined;
  }

  static bool _sameJson(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);

  @override
  TableSettings get settings => _settings;

  @override
  Future<void> saveSettings(TableSettings settings) async {
    if (_readOnly || tableReadOnlyPath(path)) return;
    final before = _settings;
    var written = false;
    // At once: the next change is made in these.
    _settings = settings;
    try {
      await inWriteTurn(storage, _sidecar, () async {
        final theirs = await _readSettings();
        var next = settings;
        if (!_sameJson(theirs, _settingsRead)) {
          final joined = _joined(_settingsRead, settings.toJson(), theirs);
          next = TableSettings.fromJson({
            ...joined,
            'version': joined.containsKey('views') ? 2 : 1,
          });
        }
        final json = next.toJson();
        await storage.writeText(_sidecar, jsonEncode(json));
        _settingsRead = jsonDecode(jsonEncode(json)) as Map;
        if (identical(_settings, settings)) _settings = next;
      });
      written = true;
    } finally {
      if (!written && identical(_settings, settings)) _settings = before;
    }
  }
}
