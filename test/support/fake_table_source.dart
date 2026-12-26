import 'dart:io';

import 'package:anthorum_core/table.dart';

class FakeTableSource implements TableSource {
  final saveCalls = <TableChanges>[];
  final saveCopyCalls = <TableChanges>[];
  final saveSettingsCalls = <TableSettings>[];
  bool changedOnDisk = false;
  TableSettings _settings = const TableSettings();

  @override
  Future<TableData> load() async {
    final document = CsvDocument.parse(
      // Sync read: real async I/O never completes inside testWidgets' fake clock.
      File('test/fixtures/students_fake.csv').readAsStringSync(),
    );
    final columns = <TableColumn>[];
    for (var i = 0; i < document.header.length; i++) {
      final name = document.header[i];
      final values = document.rows.map((row) => row[i]).toList();
      final type = _settings.types[name] ?? detectColumnType(values);
      final options = <String>{};
      for (final value in values) {
        options.addAll(
          type == ColumnType.multiSelect
              ? splitMultiSelect(value)
              : value.isEmpty
              ? const <String>[]
              : [value],
        );
      }
      options.addAll(_settings.options[name] ?? const []);
      columns.add(TableColumn(name, type, options: options.toList()));
    }
    return TableData(
      title: 'students_fake',
      columns: columns,
      rows: document.rows,
    );
  }

  @override
  Future<SaveResult> save(TableChanges changes) async {
    saveCalls.add(changes);
    return changedOnDisk ? SaveResult.changedOnDisk : SaveResult.saved;
  }

  @override
  Future<String?> saveCopy(TableChanges changes) async {
    saveCopyCalls.add(changes);
    return 'students_fake (conflict).csv';
  }

  @override
  TableSettings get settings => _settings;

  @override
  Future<void> saveSettings(TableSettings settings) async {
    saveSettingsCalls.add(settings);
    _settings = settings;
  }
}
