import 'package:anthorum_core/table.dart';

/// A table that says yes to every save and keeps nothing. A test gives it
/// rows with `load`, and overrides what it looks at.
abstract class LoadOnlySource implements TableSource {
  const LoadOnlySource();

  @override
  Future<SaveResult> save(TableChanges changes) async => SaveResult.saved;

  @override
  Future<String?> saveCopy(TableChanges changes) async => null;

  @override
  TableSettings get settings => const TableSettings();

  @override
  Future<void> saveSettings(TableSettings settings) async {}
}

/// [LoadOnlySource] over a fixed table.
class DataSource extends LoadOnlySource {
  const DataSource(this.data);

  final TableData data;

  @override
  Future<TableData> load() async => data;
}
