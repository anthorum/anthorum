import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/gantt_view.dart';
import 'package:anthorum/widgets/unified_board.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

void main() {
  testWidgets('Gantt drag writes the note text and Undo puts it back', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    GanttView.debugToday = DateTime(2026, 12, 2);
    addTearDown(() => GanttView.debugToday = null);
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('gantt-board'),
    ))!;
    addTearDown(() => deleteTempDir(dir));
    final vault = Vault(dir);
    const entity = NoteRef(
      id: 'p',
      path: 'p.typ',
      title: 'P',
      outgoingLinks: [],
    );
    const original =
        '#tylog.task(id: "a", text: "Plan", scheduled: "2026-12-01", due: "2026-12-06")\n';
    var source = original;
    final index = VaultIndex(
      notesByPath: const {'p.typ': entity},
      backlinksByTarget: const {},
      tasks: const [
        TaskRef(
          id: 'a',
          notePath: 'p.typ',
          text: 'Plan',
          scheduled: '2026-12-01',
          due: '2026-12-06',
        ),
      ],
    );
    await tester.runAsync(() async {
      await vault.storage.createDirectory('boards');
      await writeBoard(
        vault.storage,
        const Board(id: 'p', title: 'P', scopeEntity: 'p', layout: 'gantt'),
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        home: UnifiedBoard(
          entity: entity,
          vault: vault,
          index: index,
          setStatus: (_, _) async {},
          mutateNote: (path, edit) async {
            source = edit(source);
            return true;
          },
          refreshIndex: () async => index,
        ),
      ),
    );
    for (var i = 0; i < 300 && find.byType(GanttView).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const ValueKey('gantt-bar-a')),
      const Offset(32, 0),
    );
    await tester.pumpAndSettle();
    expect(source, contains('scheduled: "2026-12-03"'));
    expect(source, contains('due: "2026-12-08"'));
    expect(find.text('Moved Plan'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(source, original);
    debugDefaultTargetPlatformOverride = null;
  });
}
