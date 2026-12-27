import 'dart:convert';

import 'package:anthorum_core/safe_file_name.dart';
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/write_turns.dart';

/// Creates `assets/<name>.csv` (header `Column 1..N`) plus its sidecar and
/// returns the vault path; a taken name gets ` 2`, ` 3`.
Future<String> createDataTable(
  VaultStorage storage,
  String name,
  int columns,
) async {
  final stem = safeNoteFileName(name.trim());
  final text =
      '${List.generate(columns, (i) => 'Column ${i + 1}').join(',')}\n';
  var path = 'assets/$stem.csv';
  for (var n = 2; ; n++) {
    // Settings without their table wait for it: they are not this one's.
    if (!await storage.existsNow(path) &&
        !await storage.existsNow(TableSettings.sidecarPath(path)) &&
        await createInTurn(
          storage,
          path,
          () => storage.writeText(path, text),
        )) {
      break;
    }
    path = 'assets/$stem $n.csv';
  }
  final settings = TableSettings.sidecarPath(path);
  await createInTurn(
    storage,
    settings,
    () =>
        storage.writeText(settings, jsonEncode(const TableSettings().toJson())),
  );
  return path;
}
