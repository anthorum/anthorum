
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/entity_board.dart';
import 'package:anthorum_core/anthorum_core.dart';
import '../support/task_board.dart';

Future<void> _mount(WidgetTester tester, NoteRef entity, VaultIndex index) async {
  final dir = await boardFolder(tester);
  await tester.pumpWidget(
    MaterialApp(
      home: EntityBoard(
        boardId: 'guard',
        entity: entity,
        vault: Vault(dir),
        index: index,
        setStatus: (_, _) async {},
        mutateNote: (_, _) async => false,
        refreshIndex: () async => index,
      ),
    ),
  );
  for (
    var i = 0; i < 100 && find.byKey(const Key('board-add-task')).evaluate().isEmpty;
    i++
  ) {
    await letFilesFinish(tester);
  }
}

NoteRef _child(String id) => NoteRef(
  id: id,
  path: 'notes/$id.typ',
  title: 'Child $id',
  partOf: const ['p'],
  outgoingLinks: const [],
);

void main() {
  testWidgets('a child-only entity cannot add a task and names its children', (
    tester,
  ) async {
    const entity = NoteRef(id: 'p', path: '', title: 'Trip', outgoingLinks: []);
    final index = VaultIndex(
      notesByPath: {'': entity, 'notes/a.typ': _child('a'), 'notes/b.typ': _child('b')},
      backlinksByTarget: const {},
    );
    await _mount(tester, entity, index);
    final add = tester.widget<IconButton>(find.byKey(const Key('board-add-task')));
    expect(add.onPressed, isNull);
    expect(add.tooltip, 'Open or create the page first');
    expect(find.textContaining('2 child pages'), findsOneWidget);
  });

  testWidgets('an entity with a page still adds tasks', (tester) async {
    const entity = NoteRef(
      id: 'p',
      path: 'notes/p.typ',
      title: 'Trip',
      outgoingLinks: [],
    );
    const index = VaultIndex(
      notesByPath: {'notes/p.typ': entity},
      backlinksByTarget: {},
    );
    await _mount(tester, entity, index);
    final add = tester.widget<IconButton>(find.byKey(const Key('board-add-task')));
    expect(add.onPressed, isNotNull);
  });
}
