import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/database/note_persistence.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/retrieval/hybrid_search.dart';
import 'package:anthorum/vault_storage.dart';
import 'package:anthorum_core/search_index.dart';
import 'support/temp_dir.dart';

void main() {
  test('real copied vault screenshot keyword paths', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_ocr_search_');
    addTearDown(() => deleteTempDir(root));
    final storage = LocalVaultStorage(root);
    final sample = Platform.environment['ANTHORUM_SEARCH_SAMPLE'];
    if (sample != null) {
      for (final file in Directory(
        sample,
      ).listSync(recursive: true).whereType<File>()) {
        final path = file.path.substring(sample.length + 1);
        await storage.writeText(path, await file.readAsString());
      }
    } else {
      await storage.writeText(
        'screenshots/2025/04/shot-7f61352333c11c52.typ',
        '#show: tylog.note.with(id: "shot-7f61352333c11c52", title: "Screenshot", kind: "screenshot")\n'
            '#image("/assets/shot.webp")\n== Description\nA concert\n== Text\nMONSANTOS',
      );
    }
    final index = await scanVaultStorage(storage, force: true);
    final search = await PkmsSearchIndex.buildStorage(storage, index);
    final db = AnthorumDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    for (final note in index.notes) {
      await persistNoteSource(
        database: db,
        path: note.path,
        source: await storage.readText(note.path),
      );
    }
    for (final query in ['MONSANTOS', 'monsant']) {
      expect(await db.searchNodeIds(query), contains('shot-7f61352333c11c52'));
      expect(
        mergeKeywordResults([], search.search(query)).map((e) => e.id),
        contains('shot-7f61352333c11c52'),
      );
      expect(
        search.search(query).map((e) => e.id),
        contains('shot-7f61352333c11c52'),
      );
    }
    await db.markNodeProjectionComplete(1);
    await db.customStatement('DELETE FROM node_search_fts WHERE node_id = ?', [
      'shot-7f61352333c11c52',
    ]);
    expect(await db.nodeProjectionComplete(), isTrue);
    expect(await db.searchNodeIds('MONSANTOS'), isEmpty);
    expect(
      mergeKeywordResults([], search.search('MONSANTOS')).single.id,
      'shot-7f61352333c11c52',
    );
  });

  test('real copied vault does not return unrelated note for Пробежка', () async {
    final sample = Platform.environment['ANTHORUM_SEARCH_SAMPLE'];
    if (sample == null) return;
    final root = await Directory.systemTemp.createTemp(
      'anthorum_search_repro_',
    );
    addTearDown(() => deleteTempDir(root));
    final storage = LocalVaultStorage(root);
    for (final file
        in Directory(sample)
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('.typ'))) {
      final path = file.path.substring(sample.length + 1);
      await storage.writeText(path, await file.readAsString());
    }
    final index = await scanVaultStorage(storage, force: true);
    final search = await PkmsSearchIndex.buildStorage(storage, index);
    final hits = search.search('пробежка');
    expect(
      hits.where(
        (hit) =>
            hit.path == 'notes/blender___project___Malinki___13-main stage.typ',
      ),
      isEmpty,
      reason:
          'false hits: ${hits.map((hit) => '${hit.path} (${hit.score})').join(', ')}',
    );
  });
}
