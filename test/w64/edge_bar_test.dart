// frame: w64_edge_bar
// frame: w64_edge_bar_menu
// frame: w64_edge_bar_desktop
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/edge_bar.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../design/support/frame_digest.dart';
import '../design/support/screen_compare.dart';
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

  final bar = find.byKey(const ValueKey('edge-bar'));

  Finder key(String value) => find.byKey(ValueKey(value));

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester tester,
    Size size, {
    Board on = board,
    Brightness brightness = Brightness.light,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() => writeBoard(storage, on));
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(brightness),
        home: Whiteboard(board: on, storage: storage, index: null),
      ),
    );
    await tap(tester, key('edge-x'));
  }

  for (final (name, size) in [
    ('phone', const Size(360, 800)),
    ('desktop', const Size(1440, 900)),
  ]) {
    testWidgets('$name: End, Many keeps the other extra keys', (tester) async {
      await open(tester, size);
      await tap(tester, key('edge-bar-end'));
      expect(find.text('None'), findsOneWidget);
      expect(find.text('Many'), findsNothing);
      await tap(tester, find.text('More shapes…'));
      for (final name in [
        'One',
        'Many',
        'Zero or one',
        'Zero or many',
        'Inherits',
        'Is part of',
        'Is made of',
      ]) {
        expect(find.text(name), findsOneWidget);
      }
      await tap(tester, key('edge-head-crow-many'));
      final value = await saved(
        tester,
        (b) => b.edges.single.toJson()['head'] == 'crow-many',
      );
      final edge = value.edges.single.toJson();
      expect(edge['head'], 'crow-many');
      expect(edge['keep'], 'me');
      expect(edge['style'], 'dashed');
      expect(edge.containsKey('tail'), isFalse);
      expect(bar, findsOneWidget);
    });

    testWidgets('$name: the bar is inside the window, off the middle', (
      tester,
    ) async {
      // The arrow lies low, where a phone's bar would sit.
      for (final y in [0, size.height.round() - 140]) {
        final on = Board(
          id: 'e',
          title: 'Edges',
          layout: 'free',
          cards: [
            for (final c in board.cards)
              BoardCard(
                id: c.id,
                type: c.type,
                text: c.text,
                x: c.x,
                y: y,
                w: c.w,
                h: c.h,
              ),
          ],
          edges: board.edges,
        );
        await tester.pumpWidget(const SizedBox());
        await open(tester, size, on: on);
        final rect = tester.getRect(bar);
        final middle = tester.getCenter(key('edge-x'));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(size.width));
        expect(rect.top, greaterThanOrEqualTo(0));
        expect(rect.bottom, lessThanOrEqualTo(size.height));
        expect(rect.inflate(8).contains(middle), isFalse);
        if (size.width < 600 && y == 0) {
          expect(rect.bottom, size.height - 8);
        }
      }
      for (final id in ['start', 'end', 'line', 'label']) {
        final target = tester.getSize(key('edge-bar-$id'));
        expect(target.width, greaterThanOrEqualTo(48));
        expect(target.height, greaterThanOrEqualTo(48));
      }
    });
  }

  testWidgets('line, start and label save at once; the bin and Undo', (
    tester,
  ) async {
    await open(tester, const Size(360, 800));
    await tap(tester, key('edge-bar-start'));
    await tap(tester, find.text('More shapes…'));
    await tap(tester, key('edge-tail-inherit'));
    await tap(tester, key('edge-bar-line'));
    await tap(tester, key('edge-line-dotted'));
    await tap(tester, key('edge-bar-label'));
    await tester.enterText(key('edge-label'), 'father of');
    await tester.pumpAndSettle();
    // Backspace in the field edits the text, it does not remove the arrow.
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pumpAndSettle();
    expect(bar, findsOneWidget);
    var value = await saved(tester, (b) => b.edges.single.label == 'father o');
    expect(value.edges.single.toJson()['tail'], 'inherit');
    expect(value.edges.single.toJson()['style'], 'dotted');
    await tap(tester, find.byTooltip('Close label'));
    expect(key('edge-label'), findsNothing);
    await tap(tester, find.byTooltip('Delete arrow'));
    expect(bar, findsNothing);
    // Undo while the snack bar is still up, then look at what was saved.
    await tap(tester, find.text('Undo'));
    value = await saved(tester, (b) => b.edges.isNotEmpty);
    expect(value.edges.single.label, 'father o');
    await tap(tester, key('edge-x'));
    await tap(tester, find.byTooltip('Delete arrow'));
    value = await saved(tester, (b) => b.edges.isEmpty);
    expect(value.edges, isEmpty);
  });

  testWidgets('Escape and a tap on the empty canvas put the bar away', (
    tester,
  ) async {
    await open(tester, const Size(360, 800));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(bar, findsNothing);
    await tap(tester, key('edge-x'));
    await tester.tapAt(const Offset(180, 500));
    await tester.pumpAndSettle();
    expect(bar, findsNothing);
  });

  testWidgets('the menus picture the ends and lines', (tester) async {
    await open(tester, const Size(360, 800));
    await tap(tester, key('edge-bar-start'));
    expect(find.byType(EdgeEndPicture), findsNWidgets(3));
    await tester.tapAt(const Offset(350, 300));
    await tester.pumpAndSettle();
    await tap(tester, key('edge-bar-line'));
    expect(find.byType(EdgeLinePicture), findsNWidgets(3));
    for (final name in ['Solid', 'Dashed', 'Dotted']) {
      expect(find.bySemanticsLabel(RegExp(name)), findsOneWidget);
    }
  });

  for (final (frame, size) in [
    ('w64_edge_bar', const Size(360, 800)),
    ('w64_edge_bar_menu', const Size(360, 800)),
    ('w64_edge_bar_desktop', const Size(1280, 800)),
  ]) {
    for (final brightness in Brightness.values) {
      testWidgets('$frame ${brightness.name} frame', (tester) async {
        await open(tester, size, brightness: brightness);
        if (frame.endsWith('menu')) await tap(tester, key('edge-bar-start'));
        final spec =
            (jsonDecode(
                      File(
                        'design/figcraft/specs/${frame}_${brightness.name}.json',
                      ).readAsStringSync(),
                    )
                    as Map)
                .cast<String, Object?>();
        final result = compareScreen(
          tester,
          // The frame places the canvas layers absolutely; only the menu is
          // a route of its own.
          frameDigest({
            ...spec,
            'body': [
              for (final o in (spec['overlay'] as List).cast<Map>())
                if ((o['node'] as Map)['name'] != 'Start menu') o['node'],
            ],
            'overlay': [
              for (final o in (spec['overlay'] as List).cast<Map>())
                if ((o['node'] as Map)['name'] == 'Start menu') o,
            ],
          }),
          brightness: brightness,
          // The arrow's label is painted on the canvas.
          knownDrift: const {'father of'},
        );
        expect(result.ok, isTrue, reason: result.toString());
      });
    }
  }
}
