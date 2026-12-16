import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('CSV contents are excluded from the search index', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_search_csv_');
    addTearDown(() => root.delete(recursive: true));

    final storage = LocalVaultStorage(root);
    final notesDir = await Directory('${root.path}/notes').create();
    await File('${notesDir.path}/note.typ').writeAsString(
      '#show: tylog.note.with(id: "note", title: "Note")\n'
      'This note contains zebranote.',
    );
    final assetsDir = await Directory('${root.path}/assets').create();
    await File(
      '${assetsDir.path}/secret.csv',
    ).writeAsString('name\nzebracsv\n');

    final vault = await scanVaultStorage(storage);
    final index = await PkmsSearchIndex.buildStorage(storage, vault);

    expect(index.search('zebranote').map((result) => result.id), ['note']);
    expect(index.search('zebracsv'), isEmpty);
  });
}
