import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/boards_tab.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

void main() {
  late Directory dir;
  late LocalVaultStorage storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('boards-menu');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => deleteTempDir(dir));

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await tester.pump();
  }

  Future<void> mount(WidgetTester tester, VaultIndex? index) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BoardsTab(storage: storage, index: index),
        ),
      ),
    );
    for (var i = 0; i < 30 && find.byType(ListTile).evaluate().isEmpty; i++) {
      await settle(tester);
    }
  }

  testWidgets('renames a free board and deletes an entity board file only', (
    tester,
  ) async {
    const place = NoteRef(
      id: 'castle',
      path: 'notes/castle.typ',
      title: 'Castle',
      kind: 'place',
      outgoingLinks: [],
    );
    await tester.runAsync(() async {
      await writeBoard(
        storage,
        const Board(id: 'free', title: 'Canvas', layout: 'free'),
      );
      await writeBoard(
        storage,
        const Board(id: 'castle', title: 'Castle', scopeEntity: 'castle'),
      );
    });
    await mount(
      tester,
      VaultIndex(
        notesByPath: const {'notes/castle.typ': place},
        backlinksByTarget: const {},
      ),
    );

    await tester.tap(find.byKey(const ValueKey('board-menu-free')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Map');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 30 && find.text('Map').evaluate().isEmpty; i++) {
      await settle(tester);
    }
    expect(find.text('Map'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('board-menu-castle')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete board'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete board'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 90 && find.text('Castle').evaluate().isNotEmpty; i++) {
      await settle(tester);
    }
    expect(
      await tester.runAsync(() => storage.exists(boardPath('castle'))),
      isFalse,
    );
    expect(
      await tester.runAsync(() => storage.exists(boardPath('free'))),
      isTrue,
    );
    // Entity has no tasks/children now: row is gone.
    expect(find.text('Castle'), findsNothing);
  });

  testWidgets('entity-only row cannot be removed', (tester) async {
    const place = NoteRef(
      id: 'castle',
      path: 'notes/castle.typ',
      title: 'Castle',
      kind: 'place',
      outgoingLinks: [],
    );
    const child = NoteRef(
      id: 'tower',
      path: 'notes/tower.typ',
      title: 'Tower',
      outgoingLinks: [],
      partOf: ['castle'],
    );
    await mount(
      tester,
      VaultIndex(
        notesByPath: const {
          'notes/castle.typ': place,
          'notes/tower.typ': child,
        },
        backlinksByTarget: const {},
      ),
    );
    await tester.tap(find.byKey(const ValueKey('board-menu-castle')));
    await tester.pumpAndSettle();
    final item = tester.widget<PopupMenuItem<String>>(
      find.ancestor(
        of: find.textContaining('Remove'),
        matching: find.byType(PopupMenuItem<String>),
      ),
    );
    expect(item.enabled, isFalse);
  });
}
