import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/board_table.dart';
import 'package:anthorum/widgets/unified_board.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

const _entity = NoteRef(id: 'p', path: 'p.typ', title: 'P', outgoingLinks: []);

/// The note behind the board: what a cell writes is read back from it.
const _source = '''
#tylog.task(id: "g", text: "Goal one")
#tylog.task(id: "a", text: "Fix sync", priority: "high", due: "2026-12-06T09:00", properties: ("parent": "g",))
#tylog.task(id: "b", text: "Write docs", status: "done", properties: ("parent": "g",))
#tylog.task(id: "c", text: "Paint shed")
''';

const _tasks = [
  TaskRef(id: 'g', notePath: 'p.typ', text: 'Goal one'),
  TaskRef(
    id: 'a',
    notePath: 'p.typ',
    text: 'Fix sync',
    priority: 'high',
    due: '2026-12-06T09:00',
    properties: {'parent': 'g'},
  ),
  TaskRef(
    id: 'b',
    notePath: 'p.typ',
    text: 'Write docs',
    status: 'done',
    properties: {'parent': 'g'},
  ),
  TaskRef(id: 'c', notePath: 'p.typ', text: 'Paint shed'),
];

typedef _Written = ({List<String> status, List<String> source, Vault vault});

Future<_Written> _open(WidgetTester tester, {double width = 1280}) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final dir = (await tester.runAsync(
    () => Directory.systemTemp.createTemp('board-table'),
  ))!;
  addTearDown(() => deleteTempDir(dir));
  final vault = Vault(dir);
  await tester.runAsync(() async {
    await vault.storage.createDirectory('boards');
    await writeBoard(
      vault.storage,
      const Board(id: 'p', title: 'P', scopeEntity: 'p', layout: 'table'),
    );
  });
  final written = (status: <String>[], source: [_source], vault: vault);
  final index = VaultIndex(
    notesByPath: const {'p.typ': _entity},
    backlinksByTarget: const {},
    tasks: _tasks,
  );
  await tester.pumpWidget(
    MaterialApp(
      home: UnifiedBoard(
        entity: _entity,
        vault: vault,
        index: index,
        setStatus: (task, status) async =>
            written.status.add('${task.id}|$status'),
        mutateNote: (_, edit) async {
          written.source.add(edit(written.source.last));
          return true;
        },
        refreshIndex: () async => index,
      ),
    ),
  );
  for (var i = 0; i < 300 && find.text('Goal one').evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
  return written;
}

/// The cell of [column] in the row of the task at [row] of [_tasks].
Finder _cell(int row, int column) => find.byKey(Key('grid-cell-$row-$column'));

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a board kept as a table opens folded and unfolds', (
    tester,
  ) async {
    await _open(tester);
    expect(find.byType(BoardTable), findsOneWidget);
    expect(find.text('1/2'), findsOneWidget);
    expect(find.text('Fix sync'), findsNothing);
    await _tap(tester, find.byKey(const ValueKey('board-fold-g')));
    expect(find.text('Fix sync'), findsOneWidget);
    // The Gantt view opens the same parents.
    await _tap(tester, find.byTooltip('Gantt'));
    for (var i = 0; i < 300 && find.text('Week').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      if (find.text('Month').evaluate().isNotEmpty) break;
    }
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('gantt-row-a')), findsOneWidget);
  });

  testWidgets('cells write status, priority, date and parent', (tester) async {
    final written = await _open(tester);
    await _tap(tester, find.byKey(const ValueKey('board-fold-g')));

    // Task, Done, Status, Parent, Priority, Start, Due.
    await _tap(tester, _cell(1, 2));
    await _tap(tester, find.text('Cancelled').last);
    expect(written.status, ['a|cancelled']);

    await _tap(tester, _cell(1, 4));
    await _tap(tester, find.text('urgent').last);
    expect(written.source.last, contains('priority: "urgent"'));

    await _tap(tester, _cell(1, 6));
    await _tap(tester, find.text('15'));
    await _tap(tester, find.text('Choose'));
    expect(written.source.last, contains('due: "2026-12-15T09:00"'));

    await _tap(tester, _cell(1, 3));
    expect(find.text('Filter tasks'), findsOneWidget);
    expect(find.text('Paint shed'), findsNWidgets(2));
    await _tap(tester, find.text('Paint shed').last);
    expect(written.source.last, contains('"parent": "c"'));

    // Its name opens the task.
    await _tap(tester, _cell(1, 0));
    expect(find.byKey(const Key('task-edit-text')), findsOneWidget);
  });

  testWidgets('a phone switches views from one button', (tester) async {
    await _open(tester, width: 360);
    expect(tester.takeException(), isNull);
    await _tap(tester, find.byTooltip('View: Table'));
    for (final view in ['Kanban', 'Gantt', 'Table', 'Whiteboard']) {
      expect(find.text(view), findsOneWidget);
    }
    await _tap(tester, find.text('Kanban'));
    for (
      var i = 0;
      i < 300 && find.byTooltip('View: Kanban').evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(find.byTooltip('View: Kanban'), findsOneWidget);
  });

  testWidgets('an own field is added, filled in and removed', (tester) async {
    final written = await _open(tester, width: 2400);
    Future<void> settle(Finder until) async {
      for (var i = 0; i < 300 && until.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    await _tap(tester, find.byKey(const Key('grid-add-column')));
    expect(find.text('Link to'), findsNothing);
    final name = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == 'Name',
    );
    await tester.enterText(name, 'Due');
    await tester.pump();
    await _tap(tester, find.text('Add'));
    expect(find.text('This field already exists'), findsOneWidget);
    await tester.enterText(name, 'Cost');
    await tester.pump();
    await _tap(tester, find.text('Number'));
    await _tap(tester, find.text('Add'));
    final header = find.byKey(const Key('grid-header-cost'));
    await settle(find.text('Added field Cost'));
    expect(header, findsOneWidget);
    final board = await tester.runAsync(
      () => readBoard(written.vault.storage, 'p'),
    );
    expect(board!.layout, 'table');
    expect((board.extra['fields'] as List).single, {
      'key': 'cost',
      'type': 'number',
      'label': 'Cost',
    });

    // Paint shed is row 3; Cost comes after People.
    await _tap(tester, _cell(3, 9));
    await tester.enterText(find.byKey(const Key('cell-edit')), '12');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(written.source.last, contains('"cost": "12"'));

    // The opened task has it too.
    await _tap(tester, _cell(3, 0));
    expect(find.byKey(const Key('task-edit-field-cost')), findsOneWidget);
    await tester.tapAt(const Offset(640, 10));
    await tester.pumpAndSettle();

    await tester.longPress(header);
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Remove field'));
    await settle(find.text('Undo'));
    expect(header, findsNothing);
    await _tap(tester, find.text('Undo'));
    await settle(header);
    expect(header, findsOneWidget);
  });
}
