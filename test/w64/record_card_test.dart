import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('record-card'));
  tearDown(() => deleteTempDir(dir));

  Future<void> pump(WidgetTester tester, List<BoardCard> cards) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(
          board: Board(id: 'rc', title: 'RC', layout: 'free', cards: cards),
          storage: LocalVaultStorage(dir),
          index: null,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('record card shows title, rows and a divider per section', (
    tester,
  ) async {
    await pump(tester, const [
      BoardCard(
        id: 'r1',
        type: 'record',
        text: 'Person',
        extra: {
          'rows': ['id: int', 'name: text'],
          'sections': [1],
        },
      ),
    ]);
    expect(find.text('Person'), findsOneWidget);
    expect(find.text('id: int'), findsOneWidget);
    expect(find.text('name: text'), findsOneWidget);
    expect(find.byKey(const ValueKey('record-divider-r1-1')), findsOneWidget);
    expect(find.text('missing'), findsNothing);
  });

  testWidgets('note card without a ref draws its text', (tester) async {
    await pump(tester, const [
      BoardCard(id: 'n1', type: 'note', text: 'Start node'),
    ]);
    expect(find.text('Start node'), findsOneWidget);
    expect(find.text('missing'), findsNothing);
  });

  testWidgets(
    'every row of a 12-row record fits the ER card height (W64.38f)',
    (tester) async {
      final rows = [for (var i = 0; i < 12; i++) 'field$i: text'];
      await pump(tester, [
        BoardCard(
          id: 'r12',
          type: 'record',
          text: 'Article',
          w: 200,
          h: 28 + 20.0 * rows.length,
          extra: {'rows': rows, 'sections': const []},
        ),
      ]);
      expect(find.text('field11: text'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a person card shows its entity, not "missing" (W64.38d)', (
    tester,
  ) async {
    const person = NoteRef(
      id: 'p1',
      path: 'p1.typ',
      title: 'Ada Lovelace',
      kind: 'person',
      outgoingLinks: [],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(
          board: const Board(
            id: 'fam',
            title: 'Family',
            layout: 'free',
            cards: [
              BoardCard(id: 'p1', type: 'person', ref: 'p1', w: 200, h: 80),
            ],
          ),
          storage: LocalVaultStorage(dir),
          index: const VaultIndex(
            notesByPath: {'p1.typ': person},
            backlinksByTarget: {},
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Ada Lovelace'), findsOneWidget);
    expect(find.text('missing'), findsNothing);
  });
}
