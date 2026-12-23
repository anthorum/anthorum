import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/unified_board.dart';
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
  testWidgets('tapping a task card opens its edit sheet and Open note works', (
    tester,
  ) async {
    final dir = await _tmp(tester);
    const entity = NoteRef(
      id: 'project',
      path: 'notes/project.typ',
      title: 'Project',
      outgoingLinks: [],
    );
    const index = VaultIndex(
      notesByPath: {'notes/project.typ': entity},
      backlinksByTarget: {},
      tasks: [
        TaskRef(id: 'task', notePath: 'notes/project.typ', text: 'A task'),
      ],
    );
    String? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: UnifiedBoard(
          entity: entity,
          vault: Vault(dir),
          index: index,
          setStatus: (_, _) async {},
          mutateNote: (_, _) async => false,
          refreshIndex: () async => index,
          onOpenPath: (path) => opened = path,
        ),
      ),
    );
    for (var i = 0; i < 50 && find.text('A task').evaluate().isEmpty; i++) {
      await _io(tester);
    }
    expect(find.text('A task'), findsOneWidget);
    await tester.tap(find.text('A task'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('task-edit-text')), findsOneWidget);
    await tester.ensureVisible(find.text('Open note'));
    await tester.tap(find.text('Open note'));
    await tester.pumpAndSettle();
    expect(opened, 'notes/project.typ');
  });
}
