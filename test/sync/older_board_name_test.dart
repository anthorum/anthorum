import 'dart:io';

import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/settings/sync_versions_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/settle.dart';
import '../support/temp_dir.dart';

void main() {
  testWidgets('an older whiteboard shows its title, a damaged one its file', (
    tester,
  ) async {
    late Vault vault;
    await tester.runAsync(() async {
      final root = await Directory.systemTemp.createTemp('older-boards-');
      addTearDown(() => deleteTempDir(root));
      vault = Vault(root);
      await vault.ensureCreated();
      for (final (stamp, id, text) in [
        (1000000, 'b1', '{"id": "b1", "title": "Garden plan"}'),
        (2000000, 'b2', '{"id": "b2", "ti'),
      ]) {
        await vault.storage.writeText(
          '.anthorum/undo/sync-$stamp/boards/$id.board.json',
          text,
        );
      }
    });
    await tester.pumpWidget(MaterialApp(home: SyncVersionsPage(vault: vault)));
    await settleUntil(
      tester,
      () => find.text('Garden plan').evaluate().isNotEmpty,
    );
    expect(find.text('b2.board.json'), findsWidgets);
  });
}
