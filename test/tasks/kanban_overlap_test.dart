import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/unified_board.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

/// P30 2026-12-06: a finishing save cleared a card's shown column even after a
/// later drop had moved it (one-timer rule), so it flashed back for seconds.
void main() {
  testWidgets('a finished save keeps a later drop\'s column (W66.G1c)', (
    tester,
  ) async {
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('kanban-overlap'),
    );
    if (dir == null) throw StateError('no temp dir');
    addTearDown(() => deleteTempDir(dir));
    const entity = NoteRef(
      id: 'project',
      path: 'notes/project.typ',
      title: 'Project',
      outgoingLinks: [],
    );
    final status = {'a': 'todo', 'b': 'todo'};
    VaultIndex current() => VaultIndex(
      notesByPath: const {'notes/project.typ': entity},
      backlinksByTarget: const {},
      tasks: [
        for (final e in status.entries)
          TaskRef(
            id: e.key,
            notePath: 'notes/project.typ',
            text: 'Card ${e.key.toUpperCase()}',
            status: e.value,
          ),
      ],
    );
    final gates = [Completer<void>(), Completer<void>()];
    var n = 0;
    Future<void> io() async {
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
          index: current(),
          setStatus: (task, next) async {
            await gates[n++].future;
            if (next == 'doing') {
              status.updateAll((k, v) => v == 'doing' ? 'todo' : v);
            }
            status[task.id] = next;
          },
          mutateNote: (_, _) async => false,
          refreshIndex: () async => current(),
        ),
      ),
    );
    for (var i = 0; i < 50 && find.text('Card A').evaluate().isEmpty; i++) {
      await io();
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
    await drag('Card B', 'doing');
    expect(inColumn('Card A', 'todo'), findsOneWidget);
    gates[0].complete(); // A's save lands: the index now says A is doing
    await io();
    await io();
    expect(inColumn('Card A', 'todo'), findsOneWidget);
    expect(inColumn('Card B', 'doing'), findsOneWidget);
    gates[1].complete();
    await io();
    await io();
    expect(inColumn('Card A', 'todo'), findsOneWidget);
    expect(inColumn('Card B', 'doing'), findsOneWidget);
  });
}
