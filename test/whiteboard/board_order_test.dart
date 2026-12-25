import 'dart:io';

import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/entity_board.dart';
import 'package:anthorum/widgets/unified_board.dart';
import 'package:anthorum/widgets/boards_tab.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/settle.dart';
import '../support/temp_dir.dart';

/// Task boards: order inside every column, tasks that share an id, and a
/// board file that can't be read.
void main() {
  const entity = NoteRef(
    id: 'p',
    path: 'p.typ',
    title: 'Project',
    outgoingLinks: [],
  );
  VaultIndex indexOf(List<TaskRef> tasks) => VaultIndex(
    notesByPath: {
      'p.typ': entity,
      'q.typ': const NoteRef(
        id: 'q',
        path: 'q.typ',
        title: 'Part',
        outgoingLinks: [],
        partOf: ['p'],
      ),
    },
    backlinksByTarget: const {},
    tasks: tasks,
  );

  late Vault vault;
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('board-order');
    vault = Vault(dir);
  });
  tearDown(() => deleteTempDir(dir));

  Future<List<String>> mount(WidgetTester tester, VaultIndex index) async {
    tester.view.physicalSize = const Size(2200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final statuses = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: EntityBoard(
          boardId: 'p',
          entity: entity,
          vault: vault,
          index: index,
          setStatus: (task, status) async => statuses.add(status),
          mutateNote: (_, _) async => true,
          refreshIndex: () async => index,
        ),
      ),
    );
    await settleUntil(
      tester,
      () => find.text(index.tasks.first.text).evaluate().isNotEmpty,
    );
    return statuses;
  }

  testWidgets('a card moved inside Review keeps its status and its place', (
    tester,
  ) async {
    final statuses = await mount(
      tester,
      indexOf(const [
        TaskRef(
          id: 'a',
          notePath: 'p.typ',
          text: 'First',
          properties: {'column': 'review'},
        ),
        TaskRef(
          id: 'b',
          notePath: 'p.typ',
          text: 'Second',
          properties: {'column': 'review'},
        ),
      ]),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('First')),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(
      tester.getBottomLeft(find.byKey(const ValueKey('board-column-review'))) +
          const Offset(100, -30),
    );
    await tester.pump();
    await gesture.up();
    await settleUntilAsync(
      tester,
      () async => await vault.storage.exists(boardPath('p')),
    );
    final saved = await tester.runAsync(() => readBoard(vault.storage, 'p'));
    expect(saved?.order['review'], ['b', 'a']);
    expect(statuses, isEmpty);
  });

  testWidgets('two tasks with one id both show', (tester) async {
    await mount(
      tester,
      indexOf(const [
        TaskRef(id: 'a', notePath: 'p.typ', text: 'Here'),
        TaskRef(id: 'a', notePath: 'q.typ', text: 'There'),
      ]),
    );
    expect(find.text('Here'), findsOneWidget);
    expect(find.text('There'), findsOneWidget);
  });

  testWidgets('a damaged board file says so, and Retry opens it later', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await vault.storage.createDirectory('boards');
      await vault.storage.writeText(boardPath('p'), '{"id": "p", "ca');
    });
    final index = indexOf(const []);
    await tester.pumpWidget(
      MaterialApp(
        home: UnifiedBoard(
          entity: entity,
          vault: vault,
          index: index,
          setStatus: (_, _) async {},
          mutateNote: (_, _) async => false,
          refreshIndex: () async => index,
        ),
      ),
    );
    final retry = find.byKey(const ValueKey('board-retry'));
    await settleUntil(tester, () => retry.evaluate().isNotEmpty);
    expect(find.text('This board could not be opened'), findsOneWidget);
    await tester.runAsync(
      () => writeBoard(
        vault.storage,
        const Board(id: 'p', title: 'Project', scopeEntity: 'p'),
      ),
    );
    await tester.tap(retry);
    await settleUntil(
      tester,
      () => find.byType(EntityBoard).evaluate().isNotEmpty,
    );
    expect(find.byType(EntityBoard), findsOneWidget);
  });

  testWidgets('a whiteboard opened from the list has the saved pens', (
    tester,
  ) async {
    await tester.runAsync(
      () => writeBoard(
        vault.storage,
        const Board(id: 'wb-1', title: 'Sketch', layout: 'free'),
      ),
    );
    void keep(Map<String, String> _) {}
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BoardsTab(
            storage: vault.storage,
            index: null,
            prefs: const {'pens': 'mine'},
            onPrefs: keep,
          ),
        ),
      ),
    );
    await settleUntil(tester, () => find.text('Sketch').evaluate().isNotEmpty);
    await tester.tap(find.text('Sketch'));
    await settleUntil(
      tester,
      () => find.byType(Whiteboard).evaluate().isNotEmpty,
    );
    final opened = tester.widget<Whiteboard>(find.byType(Whiteboard));
    expect(opened.prefs, {'pens': 'mine'});
    expect(opened.onPrefs, keep);
  });
}
