import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/entity_board.dart';
import 'package:anthorum_core/anthorum_core.dart';
import '../support/temp_dir.dart';

Future<Directory> _tmp(WidgetTester tester) async {
  final dir = await tester.runAsync(
    () => Directory.systemTemp.createTemp('w67-board'),
  );
  if (dir == null) throw StateError('No temp directory');
  addTearDown(() => deleteTempDir(dir));
  return dir;
}

/// Frames are pumped outside runAsync; the board load needs real I/O time.
Future<void> _io(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pump();
}

void main() {
  testWidgets('dragging a card to the right edge scrolls the columns', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final dir = await _tmp(tester);
    const entity = NoteRef(
      id: 'p',
      path: 'notes/p.typ',
      title: 'P',
      outgoingLinks: [],
    );
    const index = VaultIndex(
      notesByPath: {'notes/p.typ': entity},
      backlinksByTarget: {},
      tasks: [TaskRef(id: 'a', notePath: 'notes/p.typ', text: 'A task')],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: EntityBoard(
          boardId: 'scroll',
          entity: entity,
          vault: Vault(dir),
          index: index,
          setStatus: (_, _) async {},
          mutateNote: (_, _) async => false,
          refreshIndex: () async => index,
        ),
      ),
    );
    for (var i = 0; i < 50 && find.text('A task').evaluate().isEmpty; i++) {
      await _io(tester);
    }
    final horizontal = find.byWidgetPredicate(
      (w) => w is ListView && w.scrollDirection == Axis.horizontal,
    );
    double offset() => tester
        .state<ScrollableState>(
          find.descendant(of: horizontal, matching: find.byType(Scrollable)).first,
        )
        .position
        .pixels;
    expect(offset(), 0);
    // The middle of the card is out of view at this width.
    final start =
        tester.getTopLeft(find.text('A task')) + const Offset(8, 8);
    final gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(Offset(390, start.dy));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 300));
    expect(offset(), greaterThan(0));
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 100));
    final stopped = offset();
    await tester.pump(const Duration(milliseconds: 500));
    expect(offset(), stopped, reason: 'the edge timer must stop with the drag');
  });
}
