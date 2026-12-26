import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum_core/search_index.dart';
import '../support/temp_dir.dart';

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
    for (final query in ['MONSANTOS', 'monsant']) {
      expect(
        search.search(query).map((e) => e.id),
        contains('shot-7f61352333c11c52'),
      );
    }
  });

  test('real copied vault does not return unrelated note for Пробежка', () async {
    final sample = Platform.environment['ANTHORUM_SEARCH_SAMPLE'];
    if (sample == null) {
      return markTestSkipped('ANTHORUM_SEARCH_SAMPLE names no vault copy');
    }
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
