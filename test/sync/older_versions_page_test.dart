import 'dart:io';

import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/widgets/settings/sync_versions_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/temp_dir.dart';

class _Unreadable extends LocalVaultStorage {
  _Unreadable(super.root);

  bool broken = true;

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) => broken
      ? Future.error(const FileSystemException('no access'))
      : super.list(path: path, recursive: recursive);
}

void main() {
  testWidgets('copies that cannot be read are not "none"', (tester) async {
    final storage = (await tester.runAsync(() async {
      final root = await Directory.systemTemp.createTemp('older-versions-');
      addTearDown(() => deleteTempDir(root));
      return _Unreadable(root);
    }))!;
    await tester.pumpWidget(
      MaterialApp(home: SyncVersionsPage(vault: Vault.withStorage(storage))),
    );
    await tester.pumpAndSettle();
    expect(find.text('No older versions'), findsNothing);
    expect(find.text('Could not read the older versions'), findsOneWidget);

    storage.broken = false;
    await tester.runAsync(() async {
      await tester.tap(find.text('Retry'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(find.text('No older versions'), findsOneWidget);
  });
}
