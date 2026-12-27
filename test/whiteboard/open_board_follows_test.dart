import 'package:anthorum/index_views.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum/widgets/whiteboard_export.dart';
import 'package:anthorum/widgets/whiteboard_names.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/memory_vault.dart';

/// A board stays open on a page of its own while scans and syncs change the
/// index in place, and it is left for a linked page only when it is saved.
void main() {
  late MemoryVault storage;
  late VaultIndex index;

  NoteRef castle(String title, String hash) => NoteRef(
    id: 'castle',
    path: 'castle.typ',
    title: title,
    contentHash: hash,
    outgoingLinks: const [],
  );

  const board = Board(
    id: 'plan',
    title: 'Plan',
    layout: 'free',
    cards: [
      BoardCard(id: 'c', type: 'note', ref: 'castle', x: 20, y: 20),
      BoardCard(id: 'a', type: 'asset', ref: 'gate.png', x: 20, y: 300),
    ],
  );

  setUp(() async {
    storage = MemoryVault();
    await storage.writeText('castle.typ', 'Old walls');
    await writeBoard(storage, board);
    index = VaultIndex(
      notesByPath: {'castle.typ': castle('Castle', '1')},
      backlinksByTarget: {},
    );
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  test('the names of cards follow an index changed in place', () {
    expect(boardCardTitle(board.cards.first, index), 'Castle');
    index.notesByPath['castle.typ'] = castle('Fortress', '2');
    index.viewsChanged();
    expect(boardCardTitle(board.cards.first, index), 'Fortress');
  });

  testWidgets('an open board shows what a scan changed', (tester) async {
    final read = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(
          board: board,
          storage: storage,
          index: index,
          imageResolver: (path) async {
            read.add(path);
            return null;
          },
        ),
      ),
    );
    await storage.writeText('gate.png', 'one');
    index.viewsChanged();
    await settle(tester);
    expect(find.textContaining('Old walls'), findsOneWidget);
    read.clear();

    await storage.writeText('castle.typ', 'New walls');
    await storage.writeText('gate.png', 'two');
    index.notesByPath['castle.typ'] = castle('Fortress', '2');
    index.viewsChanged();
    await settle(tester);
    expect(find.textContaining('New walls'), findsOneWidget);
    expect(find.textContaining('Fortress'), findsWidgets);
    expect(read, ['gate.png']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the small picture in a note follows a synced board', (
    tester,
  ) async {
    BoardPreview.index = () => index;
    addTearDown(() => BoardPreview.index = null);
    final loads = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BoardPreview(
            id: 'later',
            title: 'Later',
            load: (path) async {
              loads.add(path);
              return storage.files[path];
            },
            fallback: const Text('a link'),
          ),
        ),
      ),
    );
    await settle(tester);
    expect(find.text('a link'), findsOneWidget);
    await writeBoard(
      storage,
      Board.fromJson({...board.toJson(), 'id': 'later'}),
    );
    index.viewsChanged();
    await settle(tester);
    expect(find.text('a link'), findsNothing);
    // The same board again reads no pictures.
    loads.clear();
    index.viewsChanged();
    await settle(tester);
    expect(loads, [boardPath('later')]);
  });

  testWidgets('a linked page waits for the save, and asks when it fails', (
    tester,
  ) async {
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => openWhiteboard(
              context,
              board,
              storage: storage,
              index: index,
              onOpenPath: opened.add,
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await settle(tester);
    final state = tester.state(find.byType(Whiteboard)) as dynamic;
    storage.full = true;
    state.addCard('text', text: 'Last words');
    state.openCard(board.cards.first);
    await settle(tester);
    // Still here, with a question.
    expect(opened, isEmpty);
    expect(find.byType(Whiteboard), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);
    Navigator.of(tester.element(find.byType(AlertDialog))).pop(false);
    await settle(tester);
    expect(find.byType(Whiteboard), findsOneWidget);

    storage.full = false;
    state.openCard(board.cards.first);
    await settle(tester);
    expect(opened, ['castle.typ']);
    expect(find.byType(Whiteboard), findsNothing);
    expect(await storage.readText(boardPath('plan')), contains('Last words'));
  });
}
