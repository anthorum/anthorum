// frame: w64_whiteboard_removed
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

/// Deleting a card removes it at once and offers Undo (the shared removal
/// rule, docs/design-system.md → Removing); Undo puts the card back.
void main() {
  late Directory dir;
  late LocalVaultStorage storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('wb-undo');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => deleteTempDir(dir));

  testWidgets('Delete selected card offers Undo', (tester) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(
          board: const Board(
            id: 'u',
            title: 'Undo me',
            layout: 'free',
            cards: [
              BoardCard(id: 'a', type: 'text', text: 'Alpha', x: 0, y: 0),
              BoardCard(id: 'b', type: 'text', text: 'Beta', x: 300, y: 0),
            ],
          ),
          storage: storage,
          index: null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Beta'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete selected card'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Beta'), findsNothing);
    expect(find.text('Removed card'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Beta'), findsOneWidget);
    expect(find.text('Alpha'), findsOneWidget);

    // Work done after the removal stays.
    await tester.tap(find.text('Beta'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete selected card'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final state = tester.state(find.byType(Whiteboard)) as dynamic;
    state.addCard('text', text: 'Gamma');
    await tester.pump();
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Beta'), findsOneWidget);
    expect(find.text('Gamma'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });
}
