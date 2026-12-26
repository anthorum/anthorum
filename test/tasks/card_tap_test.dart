
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/unified_board.dart';
import 'package:anthorum_core/anthorum_core.dart';
import '../support/task_board.dart';

void main() {
  testWidgets('tapping a task card opens its edit sheet and Open page works', (
    tester,
  ) async {
    final dir = await boardFolder(tester);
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
      await letFilesFinish(tester);
    }
    expect(find.text('A task'), findsOneWidget);
    await tester.tap(find.text('A task'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('task-edit-text')), findsOneWidget);
    await tester.ensureVisible(find.text('Open page'));
    await tester.tap(find.text('Open page'));
    await tester.pumpAndSettle();
    expect(opened, 'notes/project.typ');
  });
}
