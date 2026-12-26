import 'dart:io';

import 'package:anthorum/retrieval/vault_pages.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/scanner.dart';
import 'package:anthorum_core/storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/memory_vault.dart';
import '../support/temp_dir.dart';

void main() {
  test('the stamp follows the text that was read, a lost page waits', () async {
    final root = await Directory.systemTemp.createTemp('vault_pages_');
    addTearDown(() => deleteTempDir(root));
    final storage = LocalVaultStorage(root);
    await storage.writeText('notes/a.typ', '= First');
    await storage.writeText('notes/b.typ', '= Second');
    final index = await scanVaultStorage(storage);
    final pages = vaultPages(index, storage);
    expect(pages.stamps.keys, unorderedEquals(['notes/a.typ', 'notes/b.typ']));

    var read = await pages.read(['notes/a.typ', 'notes/b.typ']);
    expect(read['notes/a.typ']!.text, '= First');
    expect({
      for (final MapEntry(:key, :value) in read.entries) key: value.stamp,
    }, pages.stamps);

    // Saved after the scan: the next refresh must read it again.
    await storage.writeText('notes/a.typ', '= Newer');
    await storage.delete('notes/b.typ');
    read = await pages.read(['notes/a.typ', 'notes/b.typ']);
    expect(read.keys, ['notes/a.typ']);
    expect(read['notes/a.typ']!.text, '= Newer');
    expect(read['notes/a.typ']!.stamp, isNot(pages.stamps['notes/a.typ']));
  });

  test('pages are gone only in a folder that can be reached', () async {
    final storage = MemoryVault();
    const index = VaultIndex(notesByPath: {}, backlinksByTarget: {});
    final pages = vaultPages(index, storage);
    expect(await pages.gone(['a.typ']), isFalse);
    await storage.createDirectory('_system');
    expect(await pages.gone(['a.typ']), isTrue);
    await storage.writeText('a.typ', 'x');
    expect(await pages.gone(['a.typ']), isFalse);
  });
}
