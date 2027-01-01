import 'dart:io';

import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/share_with_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/temp_dir.dart';

/// "Share with someone": what it asks before the Share page.
void main() {
  Future<(VaultRegistry, List<String>)> open(
    WidgetTester tester, {
    bool paired = false,
  }) async {
    late VaultRegistry registry;
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('share-with-');
      addTearDown(() => deleteTempDir(dir));
      registry = VaultRegistry(File('${dir.path}/vaults.json'), [], '');
      final mine = await registry.createAppLocal(
        'My notes',
        supportDirectory: dir,
      );
      await registry.select(mine);
      if (paired) {
        await registry.setPeers(mine.id, [
          PeerEntry(nodeId: 'n', name: 'Phone', pairedAt: DateTime.utc(2026)),
        ]);
      }
    });
    final did = <String>[];
    late BuildContext page;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            page = context;
            return const Scaffold();
          },
        ),
      ),
    );
    openShareWithSomeone(
      page,
      registry: registry,
      showSharePage: () async => did.add('share page'),
      switchVault: (entry) async => did.add('switch'),
      newSharedVault: () async => did.add('new'),
      addPerson: () async => did.add('add a person'),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    return (registry, did);
  }

  testWidgets('a vault not shared yet asks what to share', (tester) async {
    final (_, did) = await open(tester);
    expect(find.text('What do you want to share?'), findsOneWidget);
    await tester.tap(find.text('Add a person to My notes'));
    await tester.pumpAndSettle();
    expect(did, ['add a person']);
  });

  testWidgets('a paired vault of your own asks too', (tester) async {
    final (_, did) = await open(tester, paired: true);
    expect(did, isEmpty);
    await tester.tap(find.text('A new shared box'));
    await tester.pumpAndSettle();
    expect(did, ['new']);
  });

  testWidgets('a new shared vault that was not made shares nothing', (
    tester,
  ) async {
    final (_, did) = await open(tester);
    await tester.tap(find.text('A new shared box'));
    await tester.pumpAndSettle();
    expect(did, ['new']);
  });
}
