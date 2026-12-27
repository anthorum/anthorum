import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/reading_log.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/entity_board.dart';
import 'package:anthorum_core/anthorum_core.dart';
import '../support/task_board.dart';
import '../support/typst_compile.dart';

Future<(Completer<bool>, List<String>)> _mount(
  WidgetTester tester,
  List<String> logged,
) async {
  final dir = await boardFolder(tester);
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
  final write = Completer<bool>();
  final started = <String>[];
  await tester.pumpWidget(
    MaterialApp(
      home: EntityBoard(
        boardId: 'optimistic',
        entity: entity,
        vault: Vault(dir),
        index: index,
        setStatus: (_, _) async {},
        mutateNote: (path, edit) {
          started.add(path);
          return write.future;
        },
        refreshIndex: () async => index,
        onTaskAdded: (entity, text) => logged.add('${entity.id}|$text'),
      ),
    ),
  );
  for (
    var i = 0;
    i < 100 && find.byKey(const Key('board-add-task')).evaluate().isEmpty;
    i++
  ) {
    await letFilesFinish(tester);
  }
  await tester.tap(find.byKey(const Key('board-add-task')));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const Key('board-new-task-text')),
    'Book the table',
  );
  await tester.pump();
  await tester.tap(find.text('Add'));
  await tester.pump(const Duration(milliseconds: 400));
  // Wait for a visible state: the card, or the write having started.
  for (
    var i = 0;
    i < 100 &&
        started.isEmpty &&
        find.widgetWithText(Card, 'Book the table').evaluate().isEmpty;
    i++
  ) {
    await letFilesFinish(tester);
  }
  return (write, started);
}

void main() {
  testWidgets('a + task is logged on today only after it is saved (W66.N24)', (
    tester,
  ) async {
    final logged = <String>[];
    final (write, _) = await _mount(tester, logged);
    expect(logged, isEmpty);
    write.complete(true);
    await letFilesFinish(tester);
    expect(logged, ['p|Book the table']);
  });

  testWidgets('a failed save logs nothing', (tester) async {
    final logged = <String>[];
    final (write, _) = await _mount(tester, logged);
    write.complete(false);
    await letFilesFinish(tester);
    await tester.pumpAndSettle();
    expect(logged, isEmpty);
  });

  testWidgets('the today line compiles and links the entity', (tester) async {
    final line = boardTaskLogLine(
      '20261102-104635-tylog',
      'TyLog #1',
      'Fix @ rows *now*',
    );
    expect(
      line,
      startsWith('- Added task #tylog.ref-note("20261102-104635-tylog")'),
    );
    await expectTypstCompiles(
      tester,
      '#import "/_system/tylog.typ" as tylog\n\n$line\n',
    );
  });
}
