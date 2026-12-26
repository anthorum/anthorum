import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/unified_board.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

void main() {
  testWidgets('second drop is accepted while the first save is pending', (
    tester,
  ) async {
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('kanban-pending'),
    );
    if (dir == null) throw StateError('Could not create test vault');
    addTearDown(() => deleteTempDir(dir));
    const entity = NoteRef(
      id: 'project',
      path: 'notes/project.typ',
      title: 'Project',
      outgoingLinks: [],
    );
    final index = VaultIndex(
      notesByPath: const {'notes/project.typ': entity},
      backlinksByTarget: const {},
      tasks: const [
        TaskRef(id: 'a', notePath: 'notes/project.typ', text: 'Card A'),
        TaskRef(id: 'b', notePath: 'notes/project.typ', text: 'Card B'),
      ],
    );
    await tester.binding.setSurfaceSize(const Size(1600, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final gate = Completer<void>();
    final writes = <String>[];
    Future<void> settleIo() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }

    await tester.pumpWidget(
      MaterialApp(
        home: UnifiedBoard(
          entity: entity,
          vault: Vault(dir),
          index: index,
          setStatus: (task, status) async {
            writes.add('${task.id}:$status');
            await gate.future;
          },
          mutateNote: (_, _) async => false,
          refreshIndex: () async => index,
        ),
      ),
    );
    for (var i = 0; i < 50 && find.text('Card A').evaluate().isEmpty; i++) {
      await settleIo();
    }
    Future<void> drag(String text, String column) async {
      final g = await tester.startGesture(tester.getCenter(find.text(text)));
      await tester.pump(const Duration(milliseconds: 600));
      await g.moveTo(
        tester.getBottomLeft(find.byKey(ValueKey('board-column-$column'))) +
            const Offset(100, -30),
      );
      await tester.pump();
      await g.up();
      await tester.pump();
    }

    Finder inColumn(String text, String column) => find.descendant(
      of: find.byKey(ValueKey('board-column-$column')),
      matching: find.text(text),
    );

    await drag('Card A', 'doing');
    await drag('Card B', 'done');
    expect(inColumn('Card A', 'doing'), findsOneWidget);
    expect(inColumn('Card B', 'done'), findsOneWidget);
    // One running timer: a second card to Doing sends the first back to
    // Todo at once, as the write will (W66.G1b, P30 2026-12-06).
    await drag('Card B', 'doing');
    expect(inColumn('Card B', 'doing'), findsOneWidget);
    expect(inColumn('Card A', 'todo'), findsOneWidget);
    gate.complete();
    await settleIo();
    await settleIo();
    expect(writes, ['a:doing', 'b:done', 'b:doing']);
  });
}
