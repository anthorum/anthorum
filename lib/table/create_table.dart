import 'dart:convert';

import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/safe_file_name.dart';
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/values.dart';

/// Creates `assets/<name>.csv` (header `Column 1..N`) plus its sidecar and
/// returns the vault path; a taken name gets ` 2`, ` 3`.
Future<String> createDataTable(
  VaultStorage storage,
  String name,
  int columns,
) async {
  final stem = safeNoteFileName(name.trim());
  var path = 'assets/$stem.csv';
  for (var n = 2; await storage.existsNow(path); n++) {
    path = 'assets/$stem $n.csv';
  }
  await storage.writeText(
    path,
    '${List.generate(columns, (i) => 'Column ${i + 1}').join(',')}\n',
  );
  await storage.writeText(
    TableSettings.sidecarPath(path),
    jsonEncode(const TableSettings().toJson()),
  );
  return path;
}

/// The attachment atom the editor inserts for a vault [path].
String dataTableAttachmentSource(String path) =>
    '#$helperName.attachment(${typstString('/$path')}, kind: "file")'
    '[${escapeMarkup(path.split('/').last)}]';
