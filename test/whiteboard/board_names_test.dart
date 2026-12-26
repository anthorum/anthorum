import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum/widgets/whiteboard_export.dart';
import 'package:anthorum/widgets/whiteboard_paint.dart';
import 'package:anthorum/widgets/whiteboard_names.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/settle.dart';
import '../support/temp_dir.dart';

/// What a board's cards are called and show, on screen and as a picture.
void main() {
  const index = VaultIndex(
    notesByPath: {
      'notes/castle.typ': NoteRef(
        id: 'castle',
        path: 'notes/castle.typ',
        title: 'Castle',
        outgoingLinks: [],
      ),
    },
    backlinksByTarget: {},
    tasks: [TaskRef(id: 't-17', notePath: 'a.typ', text: 'Paint the gate')],
  );
  const task = BoardCard(id: '1', type: 'task', ref: 't-17', x: 20, y: 20);

  test('a task card has the words of its task, never its id', () {
    expect(boardCardTitle(task, index), 'Paint the gate');
    expect(boardCardTitle(task, null), 'Untitled');
    expect(boardRefTitle('t-17', index), 'Paint the gate');
    expect(boardRefTitle('castle', index), 'Castle');
  });

  testWidgets('the screen reader hears the words of a task card', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final dir = Directory.systemTemp.createTempSync('board-names');
    addTearDown(() => deleteTempDir(dir));
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(
          board: const Board(
            id: 'b',
            title: 'B',
            layout: 'free',
            cards: [task],
          ),
          storage: LocalVaultStorage(dir),
          index: index,
        ),
      ),
    );
    await tester.pump();
    expect(
      find.bySemanticsLabel(RegExp('task card Paint the gate')),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel(RegExp('t-17')), findsNothing);
    handle.dispose();
  });

  testWidgets('a picture shows record rows and family signs', (tester) async {
    Future<Uint8List> png(BoardCard card, [Map<String, Object?>? line]) async {
      final board = Board(
        id: 'b',
        title: 'B',
        cards: [
          card,
          const BoardCard(id: 'z', type: 'text', text: 'Z', x: 500, y: 0),
        ],
        edges: [
          if (line != null)
            BoardEdge(id: 'e', from: card.id, to: 'z', extra: line),
        ],
      );
      late BoardLook look;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              look = BoardLook.of(context, board);
              return const SizedBox();
            },
          ),
        ),
      );
      return (await tester.runAsync(
        () => boardPngBytes(board, look, titleOf: (_) => 'Ada'),
      ))!;
    }

    BoardCard card(String type, [Map<String, Object?> extra = const {}]) =>
        BoardCard(
          id: 'a',
          type: type,
          text: 'Ada',
          x: 0,
          y: 0,
          w: 240,
          h: 120,
          extra: extra,
        );

    final record = await png(card('record'));
    final person = await png(card('person'));
    final plain = await png(card('person'), const {});
    expect(
      await png(
        card('record', {
          'rows': ['id: int', 'name: text'],
        }),
      ),
      isNot(record),
    );
    for (final extra in <Map<String, Object?>>[
      {
        'lines': ['* 1950'],
      },
      {'sex': 'female'},
      {'adopted': true},
    ]) {
      expect(await png(card('person', extra)), isNot(person), reason: '$extra');
    }
    expect(await png(card('person'), {'sign': 'married'}), isNot(plain));
  }, tags: 'extension');

  testWidgets('a preview in a note names the pages on the board', (
    tester,
  ) async {
    addTearDown(() => BoardPreview.index = null);
    const board = Board(
      id: 'b',
      title: 'B',
      layout: 'free',
      cards: [
        BoardCard(id: '1', type: 'note', ref: 'castle', x: 0, y: 0),
        BoardCard(id: '2', type: 'url', ref: 'https://example.org/a', x: 400),
      ],
    );
    Finder drawn() => find.descendant(
      of: find.byKey(const ValueKey('board-preview-b')),
      matching: find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter != null,
      ),
    );
    Future<void> show() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BoardPreview(
              key: UniqueKey(),
              id: 'b',
              title: 'B',
              load: (_) async =>
                  Uint8List.fromList(encodeBoard(board).codeUnits),
              fallback: const Text('no board'),
            ),
          ),
        ),
      );
      await settleUntil(tester, () => drawn().evaluate().isNotEmpty);
    }

    BoardPreview.index = () => null;
    await show();
    String title([String id = '1']) =>
        (tester.widget<CustomPaint>(drawn().first).painter! as dynamic).titleOf(
              id,
            )
            as String;
    expect(title(), '');
    expect(title('2'), 'https://example.org/a');
    BoardPreview.index = () => index;
    await show();
    expect(title(), 'Castle');
  });
}
