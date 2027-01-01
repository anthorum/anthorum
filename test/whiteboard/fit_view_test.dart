// frame: w64_whiteboard
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

void main() {
  testWidgets('generated board with default viewport opens on its cards', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('fit_view'),
    ))!;
    addTearDown(() => deleteTempDir(dir));
    final ids = [for (var i = 0; i < 30; i++) 'n$i'];
    final pos = layoutLayers(
      ids,
      [for (var i = 1; i < 30; i++) ('n${(i - 1) ~/ 3}', 'n$i')],
      {for (final id in ids) id: (240.0, 120.0)},
    );
    final board = Board(
      id: 'gen',
      title: 'Gen',
      layout: 'free',
      cards: [
        for (final id in ids)
          BoardCard(
            id: id,
            type: 'note',
            text: id,
            x: pos[id]!.x,
            y: pos[id]!.y,
          ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(
          board: board,
          storage: LocalVaultStorage(dir),
          index: null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final state = tester.state(find.byType(Whiteboard));
    final m = (state as dynamic).transform.value as Matrix4;
    final z = m.getMaxScaleOnAxis();
    Rect screen(BoardCard c) => Rect.fromLTWH(
      m.storage[12] + (c.x + 50000) * z,
      m.storage[13] + (c.y + 50000) * z,
      c.w * z,
      c.h * z,
    );
    const view = Rect.fromLTWH(0, 0, 360, 800);
    final cards = [...board.cards];
    bool fully(BoardCard c) {
      final r = screen(c);
      return r.left >= view.left &&
          r.top >= view.top &&
          r.right <= view.right &&
          r.bottom <= view.bottom;
    }

    expect(cards.any(fully), isTrue);
    cards.sort((a, b) => a.y != b.y ? a.y.compareTo(b.y) : a.x.compareTo(b.x));
    expect(fully(cards.first), isTrue);
    expect(z, inInclusiveRange(0.25, 1));
  });

  testWidgets('a tree too wide to fit opens on its root, children both sides', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('fit_wide'),
    ))!;
    addTearDown(() => deleteTempDir(dir));
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(
          board: Board(
            id: 'wide',
            title: 'Wide',
            layout: 'free',
            cards: [
              const BoardCard(id: 'root', type: 'note', text: 'root', x: 3000),
              for (var i = 0; i < 21; i++)
                BoardCard(
                  id: 'c$i',
                  type: 'note',
                  text: 'c$i',
                  x: i * 300,
                  y: 200,
                ),
            ],
            edges: [
              for (var i = 0; i < 21; i++)
                BoardEdge(id: 'e$i', from: 'root', to: 'c$i'),
            ],
          ),
          storage: LocalVaultStorage(dir),
          index: null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final root = tester.getRect(find.byKey(const ValueKey('board-card-root')));
    expect(root.center.dx, closeTo(180, 1));
  });
}
