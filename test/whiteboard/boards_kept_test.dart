import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/sync_versions.dart';
import 'package:anthorum/widgets/boards_tab.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

/// Library > Boards: deleting a board says what goes and can be undone, and
/// the copy a save conflict leaves is on the list.
void main() {
  late Directory dir;
  late LocalVaultStorage storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('boards-kept');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => deleteTempDir(dir));

  const castle = NoteRef(
    id: 'castle',
    path: 'notes/castle.typ',
    title: 'Castle',
    kind: 'place',
    outgoingLinks: [],
  );
  const index = VaultIndex(
    notesByPath: {'notes/castle.typ': castle},
    backlinksByTarget: {},
  );
  Board board(String id, String text) => Board(
    id: id,
    title: 'Castle',
    layout: 'free',
    scopeEntity: 'castle',
    cards: [
      BoardCard(id: 'c1', type: 'text', text: text, x: 20, y: 20),
      const BoardCard(id: 'c2', type: 'note', ref: 'castle', x: 20, y: 200),
    ],
    strokes: const [
      BoardStroke(id: 's1', points: [InkPoint(0, 0), InkPoint(9, 9)]),
    ],
  );

  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 60 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(done(), isTrue);
  }

  bool shows(String text) => find.textContaining(text).evaluate().isNotEmpty;

  Future<void> mount(WidgetTester tester, VaultStorage storage) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BoardsTab(storage: storage, index: index),
        ),
      ),
    );
    await until(tester, () => shows('Castle'));
  }

  Future<void> delete(WidgetTester tester, String row) async {
    await tester.tap(find.byKey(ValueKey('board-menu-$row')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete board'));
    await tester.pumpAndSettle();
  }

  testWidgets('Delete board says what goes, and Undo puts it back', (
    tester,
  ) async {
    late String before;
    await tester.runAsync(() async {
      await writeBoard(storage, board('castle', 'Only here'));
      before = await storage.readText(boardPath('castle'));
    });
    await mount(tester, storage);
    await delete(tester, 'castle');
    expect(shows('1 text card and 1 pen stroke'), isTrue);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete board'));
    await until(tester, () => shows('Undo'));
    expect(File('${dir.path}/${boardPath('castle')}').existsSync(), isFalse);
    // Also after the Undo is gone.
    final kept = await tester.runAsync(() => listSyncVersions(storage));
    expect(kept!.map((v) => v.path), [boardPath('castle')]);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    final file = File('${dir.path}/${boardPath('castle')}');
    await until(tester, file.existsSync);
    expect(file.readAsStringSync(), before);
  });

  testWidgets("a conflict copy of a page's board has its own row", (
    tester,
  ) async {
    await tester.runAsync(() async {
      await writeBoard(storage, board('castle', 'Theirs'));
      await writeBoard(storage, board('castle.conflict-phone', 'Mine'));
    });
    await mount(tester, storage);
    expect(find.text('Castle (conflict copy)'), findsOneWidget);
    // Deleting the board leaves the copy.
    await delete(tester, 'castle');
    await tester.tap(find.widgetWithText(FilledButton, 'Delete board'));
    final file = File('${dir.path}/${boardPath('castle')}');
    await until(tester, () => !file.existsSync());
    expect(
      File('${dir.path}/${boardPath('castle.conflict-phone')}').existsSync(),
      isTrue,
    );
    await until(tester, () => find.text('Castle').evaluate().isEmpty);
    // The copy opens as itself.
    await tester.tap(find.text('Castle (conflict copy)'));
    await until(tester, () => shows('Mine'));
  });

  testWidgets('a conflict copy of a family tree has a row too', (tester) async {
    await tester.runAsync(
      () => writeBoard(
        storage,
        const Board(
          id: 'family-castle.conflict-phone',
          title: 'Castle family tree',
          layout: 'free',
          scopeEntity: 'castle',
          cards: [BoardCard(id: 'castle', type: 'person', text: 'Castle')],
        ),
      ),
    );
    await mount(tester, storage);
    expect(find.text('Castle family tree (conflict copy)'), findsOneWidget);
  });
}
