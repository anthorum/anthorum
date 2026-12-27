import 'dart:convert';
import 'dart:io';

import 'package:anthorum/sync_versions.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/ds/ds.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/widgets/settings/sync_versions_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/settle.dart';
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

  testWidgets('an Undo that comes too late says so', (tester) async {
    final vault = (await tester.runAsync(() async {
      final root = await Directory.systemTemp.createTemp('older-versions-');
      addTearDown(() => deleteTempDir(root));
      final vault = Vault(root);
      await vault.ensureCreated();
      await vault.storage.writeText('notes/a.typ', 'present');
      await keepSyncVersion(vault.storage, 'notes/a.typ', utf8.encode('old'));
      return vault;
    }))!;
    Future<void> tap(Finder finder) async {
      await settleUntil(tester, () => finder.evaluate().isNotEmpty);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(finder);
      await tester.pump();
    }

    await tester.pumpWidget(MaterialApp(home: SyncVersionsPage(vault: vault)));
    await tap(find.byType(AppTile));
    await tap(find.text('Restore'));
    await settleUntil(tester, () => find.text('Undo').evaluate().isNotEmpty);
    await tester.runAsync(
      () => vault.storage.writeText('notes/a.typ', 'typed since'),
    );
    await tap(find.text('Undo'));
    final said = find.textContaining('changed since');
    await settleUntil(
      tester,
      () => said.evaluate().isNotEmpty,
      pump: const Duration(milliseconds: 50),
    );
    expect(said, findsOneWidget);
  });
}
