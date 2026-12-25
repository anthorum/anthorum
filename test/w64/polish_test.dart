// frame: w64_whiteboard
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/unified_board.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

Future<void> _emptyStartup() async {}

void main() {
  late Directory dir;
  late LocalVaultStorage storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('w64-polish');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => deleteTempDir(dir));

  Future<dynamic> mount(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = Vault.withStorage(storage);
    home.workspace.index = const VaultIndex(
      notesByPath: {},
      backlinksByTarget: {},
    );
    home.workspace.notifyListeners();
    await tester.pump();
    return home;
  }

  testWidgets('a board link in a note opens the board', (tester) async {
    await tester.runAsync(
      () => writeBoard(
        storage,
        const Board(id: 'b1', title: 'X', layout: 'free'),
      ),
    );
    final home = await mount(tester);
    await tester.runAsync(
      () =>
          home.openReferenceForTesting('#link("board:b1")[Board: X]')
              as Future<void>,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Board not found'), findsNothing);
    expect(find.byType(UnifiedBoard, skipOffstage: false), findsOneWidget);
  });

  testWidgets('a link to a missing board says Board not found', (tester) async {
    final home = await mount(tester);
    await tester.runAsync(
      () =>
          home.openReferenceForTesting('#link("board:nope")[Board: Y]')
              as Future<void>,
    );
    await tester.pump();
    expect(find.text('Board not found'), findsOneWidget);
    expect(find.byType(UnifiedBoard), findsNothing);
  });

  testWidgets('a moved viewport reopens as saved, not refitted', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final board = Board(
      id: 'mv',
      title: 'Moved',
      layout: 'free',
      viewport: const BoardViewport(x: -123, y: -45, zoom: 0.7),
      cards: const [
        BoardCard(id: 'far', type: 'note', text: 'far', x: 5000, y: 5000),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(board: board, storage: storage, index: null),
      ),
    );
    await tester.pumpAndSettle();
    final m =
        (tester.state(find.byType(Whiteboard)) as dynamic).transform.value
            as Matrix4;
    expect(m.storage[0], closeTo(0.7, 1e-6));
    // Whiteboard translates by x - origin * zoom; the saved x/y must survive.
    const origin = 50000;
    expect(m.storage[12], closeTo(-123 - origin * 0.7, 1e-6));
    expect(m.storage[13], closeTo(-45 - origin * 0.7, 1e-6));
  });

  testWidgets('the edge label field is outlined', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const board = Board(
      id: 'e',
      title: 'E',
      layout: 'free',
      cards: [
        BoardCard(id: 'a', type: 'text', text: 'A', x: 0, y: 0, w: 100, h: 70),
        BoardCard(
          id: 'b',
          type: 'text',
          text: 'B',
          x: 300,
          y: 0,
          w: 100,
          h: 70,
        ),
      ],
      edges: [BoardEdge(id: 'x', from: 'a', to: 'b')],
    );
    await tester.runAsync(() => writeBoard(storage, board));
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(board: board, storage: storage, index: null),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('edge-x')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edge-bar-label')));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(
      find.descendant(
        of: find.byKey(const ValueKey('edge-label')),
        matching: find.byType(TextField),
      ),
    );
    expect(field.decoration!.border, isA<OutlineInputBorder>());
  });
}
