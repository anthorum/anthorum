import 'package:anthorum/thing_bin.dart';
import 'package:anthorum_core/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/open_page.dart';

/// One deleted page can be put back, as a trip or a book can.
void main() {
  const path = 'notes/2026-03-04.typ';
  const text = 'Some words.';

  Future<(dynamic, VaultStorage)> deletePage(WidgetTester tester) async {
    final home = await openPage(tester, title: 'Boat repair');
    final storage = home.workspace.vault.storage as VaultStorage;
    await tester.tap(find.byTooltip('Page actions'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Delete page…'));
    await tester.tap(find.text('Delete page…'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('stays in Recently deleted for 30 days'),
      findsOneWidget,
    );
    await tester.tap(find.text('Delete'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    return (home, storage);
  }

  testWidgets('Undo brings a deleted page back exactly', (tester) async {
    final (_, storage) = await deletePage(tester);
    expect(await storage.exists(path), isFalse);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(await storage.readText(path), text);
    // Nothing is left to put back a second time.
    expect(await keptThings(storage), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a deleted page waits in Recently deleted', (tester) async {
    final (_, storage) = await deletePage(tester);
    final kept = await keptThings(storage);
    expect(kept.single.title, 'Boat repair');
    expect(kept.single.half, isFalse);
    expect(await storage.readText(kept.single.copyOf(path)), text);
    await tester.pumpWidget(const SizedBox());
  });
}
