import 'table_data.dart';
import 'table_settings.dart';

enum SaveResult { saved, changedOnDisk, readOnly, failed }

abstract interface class RefusingTableSource {
  String? get lastRefusal;
}

abstract interface class TableSource {
  Future<TableData> load();
  Future<SaveResult> save(TableChanges changes);
  Future<String?> saveCopy(TableChanges changes);
  TableSettings get settings;
  Future<void> saveSettings(TableSettings settings);
}
