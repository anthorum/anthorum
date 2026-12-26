import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/review_queue.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

void main() {
  test('drafts with a status are never queue items', () async {
    final dir = await Directory.systemTemp.createTemp('w67-fill');
    addTearDown(() => deleteTempDir(dir));
    final storage = LocalVaultStorage(dir);
    Future<void> write(String stem, Map<String, Object?> extra) =>
        storage.writeText(
          '_system/enrich/fill/$stem.json',
          jsonEncode({
            'note': 'notes/$stem.typ',
            'title': stem,
            'generated_at': 't1',
            ...extra,
          }),
        );
    await write('lost', {'status': 'not_found'});
    await write('other', {'status': 'mismatch'});
    await write('skipped', {'status': 'skipped_private'});
    await write('real', {
      'properties': {'type': 'castle'},
    });
    final drafts = await loadFillDrafts(storage, const []);
    expect([for (final d in drafts) d.item], ['real@t1']);
  });
}
