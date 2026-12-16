import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/entity_board.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

const _entity = NoteRef(
  id: 'p',
  path: 'p.typ',
  title: 'P',
  outgoingLinks: [],
);
const _five = ['backlog', 'todo', 'doing', 'review', 'done'];
const _source = '#tylog.task(id: "a", text: "Alpha")\n';

class _Harness {
  final statuses = <String>[];
  final writes = <String, String>{};
}

Future<_Harness> _mount(
  WidgetTester tester,
  List<TaskRef> tasks,
) async {
  tester.view.physicalSize = const Size(1600, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final dir = await tester.runAsync(
    () => Directory.systemTemp.createTemp('column-drop'),
  );
  if (dir == null) throw StateError('No temp directory');
  addTearDown(() => deleteTempDir(dir));
  final vault = Vault(dir);
  await tester.runAsync(
    () => writeBoard(
      vault.storage,
      Board.fromJson({
        'id': 'board',
        'title': 'P',
        'scopeEntity': 'p',
        'columns': {'field': 'status', 'values': _five},
      }),
    ),
  );
  final index = VaultIndex(
    notesByPath: {'p.typ': _entity},
    backlinksByTarget: const {},
    tasks: tasks,
  );
  final h = _Harness();
  await tester.pumpWidget(
    MaterialApp(
      home: EntityBoard(
        boardId: 'board',
        entity: _entity,
        vault: vault,
        index: index,
        setStatus: (task, status) async => h.statuses.add('${task.id}:$status'),
        mutateNote: (path, change) async {
          h.writes[path] = change(_source);
          return true;
        },
        refreshIndex: () async => index,
      ),
    ),
  );
  for (var i = 0; i < 60 && find.text('Alpha').evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    await tester.pump();
  }
  return h;
}

Future<void> _dragToReview(WidgetTester tester) async {
  final gesture = await tester.startGesture(tester.getCenter(find.text('Alpha')));
  await tester.pump(const Duration(milliseconds: 600));
  await gesture.moveTo(
    tester.getBottomLeft(find.byKey(const ValueKey('board-column-review'))) +
        const Offset(100, -30),
  );
  await tester.pump();
  await gesture.up();
  for (var i = 0; i < 30; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    await tester.pump();
  }
}

void main() {
  testWidgets('a todo card dropped into Review gets column review, status stays (W67.A2-11)', (
    tester,
  ) async {
    final h = await _mount(tester, const [
      TaskRef(id: 'a', notePath: 'p.typ', text: 'Alpha'),
    ]);
    await _dragToReview(tester);
    expect(h.statuses, isEmpty);
    expect(h.writes.keys, ['p.typ']);
    expect(taskProperties(h.writes['p.typ']!)['column'], 'review');
  });

  testWidgets('a doing card dropped into Review goes back to todo and gets column review', (
    tester,
  ) async {
    final h = await _mount(tester, const [
      TaskRef(id: 'a', notePath: 'p.typ', text: 'Alpha', status: 'doing'),
    ]);
    await _dragToReview(tester);
    expect(h.statuses, ['a:todo']);
    expect(taskProperties(h.writes['p.typ']!)['column'], 'review');
  });

  testWidgets('a task with column review is drawn in the Review column; headers use labels', (
    tester,
  ) async {
    await _mount(tester, const [
      TaskRef(
        id: 'a',
        notePath: 'p.typ',
        text: 'Alpha',
        properties: {'column': 'review'},
      ),
    ]);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('board-column-review')),
        matching: find.text('Alpha'),
      ),
      findsOneWidget,
    );
    expect(find.text('In progress'), findsOneWidget);
    expect(find.text('Backlog'), findsOneWidget);
  });
}
