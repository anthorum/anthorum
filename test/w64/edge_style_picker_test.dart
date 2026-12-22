// frame: w64_edge_sheet
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/settle.dart';
import '../support/temp_dir.dart';

void main() {
  late Directory dir;
  late LocalVaultStorage storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('edge-style');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => deleteTempDir(dir));

  const board = Board(
    id: 'e',
    title: 'Edges',
    layout: 'free',
    cards: [
      BoardCard(
        id: 'a',
        type: 'text',
        text: 'Lord Byron',
        x: 0,
        y: 0,
        w: 100,
        h: 70,
      ),
      BoardCard(
        id: 'b',
        type: 'text',
        text: 'Ada Lovelace',
        x: 300,
        y: 0,
        w: 100,
        h: 70,
      ),
    ],
    edges: [
      BoardEdge(
        id: 'x',
        from: 'a',
        to: 'b',
        extra: {'keep': 'me', 'style': 'dashed'},
      ),
    ],
  );

  Future<Board> saved(WidgetTester tester, bool Function(Board) ready) async {
    Board? value;
    // The save is debounced, so the fake clock must move too.
    await settleUntilAsync(tester, () async {
      value = await readBoard(storage, 'e');
      return value != null && ready(value!);
    }, pump: const Duration(milliseconds: 600));
    return value!;
  }

  Future<void> open(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() => writeBoard(storage, board));
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(board: board, storage: storage, index: null),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('edge-x')));
    await tester.pumpAndSettle();
  }

  for (final (name, size) in [
    ('phone sheet', const Size(360, 800)),
    ('desktop popover', const Size(900, 700)),
  ]) {
    testWidgets('$name: head crow-many keeps the other extra keys', (
      tester,
    ) async {
      await open(tester, size);
      expect(find.text('Lord Byron to Ada Lovelace'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edge-head-crow-many')));
      await tester.pumpAndSettle();
      final value = await saved(
        tester,
        (b) => b.edges.single.toJson()['head'] == 'crow-many',
      );
      final edge = value.edges.single.toJson();
      expect(edge['head'], 'crow-many');
      expect(edge['keep'], 'me');
      expect(edge['style'], 'dashed');
      expect(edge.containsKey('tail'), isFalse);
    });
  }

  testWidgets('line style, tail and label save; Delete edge removes it', (
    tester,
  ) async {
    await open(tester, const Size(360, 800));
    await tester.tap(find.byKey(const ValueKey('edge-tail-inherit')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('edge-line-dotted')));
    await tester.tap(find.byKey(const ValueKey('edge-line-dotted')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('edge-label')),
      'father of',
    );
    await tester.pumpAndSettle();
    var value = await saved(tester, (b) => b.edges.single.label == 'father of');
    expect(value.edges.single.toJson()['tail'], 'inherit');
    expect(value.edges.single.toJson()['style'], 'dotted');
    await tester.ensureVisible(find.text('Delete edge'));
    await tester.tap(find.text('Delete edge'));
    await tester.pumpAndSettle();
    value = await saved(tester, (b) => b.edges.isEmpty);
    expect(value.edges, isEmpty);
  });
}
