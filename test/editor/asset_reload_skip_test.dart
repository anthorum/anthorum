// ignore_for_file: depend_on_referenced_packages

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/vault.dart';

import '../support/memory_vault.dart';

Future<void> _emptyStartup() async {}

void main() {
  testWidgets('unchanged referenced assets skip reloads while typing', (
    tester,
  ) async {
    final storage = MemoryVault();
    await storage.writeBytes('assets/a.png', [1, 2, 3]);
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = Vault.withStorage(storage);

    const source = '#image("assets/a.png")';
    await tester.runAsync(() => home.refreshNoteAssetsForTesting(source));
    final readsAfterInitialLoad = storage.readBytesCalls;
    expect(readsAfterInitialLoad, greaterThanOrEqualTo(1));

    for (var i = 1; i <= 10; i++) {
      await tester.runAsync(
        () => home.refreshNoteAssetsForTesting('$source${'x' * i}'),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(storage.readBytesCalls, readsAfterInitialLoad);

    await tester.runAsync(
      () => home.refreshNoteAssetsForTesting(source, force: true),
    );
    expect(storage.readBytesCalls, greaterThan(readsAfterInitialLoad));
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}

