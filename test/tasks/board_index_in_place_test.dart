import 'dart:io';

import 'package:anthorum/index_views.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/entity_board.dart';
import 'package:anthorum/widgets/gantt_view.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/settle.dart';
import '../support/temp_dir.dart';

const _entity = NoteRef(id: 'p', path: 'p.typ', title: 'P', outgoingLinks: []);
const _other = NoteRef(
  id: 'q',
  path: 'q.typ',
  title: 'Q',
  partOf: ['p'],
  outgoingLinks: [],
);

/// A board on an index that is changed in place, as the workspace does it.
class _Board {
  _Board(this.vault, List<TaskRef> tasks)
    : index = VaultIndex(
        notesByPath: {'p.typ': _entity, 'q.typ': _other},
        backlinksByTarget: {},
        tasks: [...tasks],
      );

  final Vault vault;
  final VaultIndex index;

  /// Ids of tasks that are not written.
  final refused = <String>{};
  final written = <String>[];

  Widget screen({bool gantt = false}) => MaterialApp(
    home: Scaffold(
      body: EntityBoard(
        boardId: 'board',
        entity: _entity,
        vault: vault,
        index: index,
        gantt: gantt,
        embedded: true,
        setStatus: (task, status) async {
          final at = index.tasks.indexWhere((t) => t.id == task.id);
          index.tasks[at] = TaskRef.fromJson({
            ...task.toJson(),
            'status': status,
          });
          index.viewsChanged();
        },
        mutateNote: (path, change) async {
          final id = index.tasks.map((t) => t.id).firstWhere(_holds(change));
          if (refused.contains(id)) return false;
          written.add(id);
          return true;
        },
        refreshIndex: () async => index,
      ),
    ),
  );
}

/// Whether [change] is one of the task with that id.
bool Function(String id) _holds(String Function(String) change) => (id) {
  try {
    return change(_source(id)) != _source(id);
  } on StateError {
    return false;
  }
};

String _source(String id) =>
    '#tylog.task(id: "$id", text: "T", scheduled: "2026-11-01", '
    'due: "2026-11-03")\n';

Future<_Board> _open(
  WidgetTester tester,
  List<TaskRef> tasks, {
  bool gantt = false,
}) async {
  tester.view.physicalSize = const Size(1600, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final dir = (await tester.runAsync(
    () => Directory.systemTemp.createTemp('board-in-place'),
  ))!;
  addTearDown(() => deleteTempDir(dir));
  final board = _Board(Vault(dir), tasks);
  await tester.pumpWidget(board.screen(gantt: gantt));
  await settleUntil(tester, () => find.text('Alpha').evaluate().isNotEmpty);
  return board;
}

Finder _in(String column, String text) => find.descendant(
  of: find.byKey(ValueKey('board-column-$column')),
  matching: find.text(text),
);

Future<void> _drag(WidgetTester tester, String text, Offset to) async {
  final gesture = await tester.startGesture(tester.getCenter(find.text(text)));
  await tester.pump(const Duration(milliseconds: 600));
  await gesture.moveTo(to);
  await tester.pump();
  await gesture.up();
  await tester.pump();
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
  }
}

TaskRef _task(
  String id,
  String text, {
  String path = 'p.typ',
  List<String> after = const [],
  String day = '2026-12-01',
  String due = '2026-12-03',
}) => TaskRef(
  id: id,
  notePath: path,
  text: text,
  scheduled: day,
  due: due,
  dependencies: after,
);

void main() {
  testWidgets('an open board shows what a sync brought, by itself', (
    tester,
  ) async {
    final board = await _open(tester, [_task('a', 'Alpha')]);
    board.index.tasks.add(_task('b', 'Beta'));
    board.index.viewsChanged();
    await tester.pumpAndSettle();
    expect(find.text('Beta'), findsOneWidget);
  });

  testWidgets('a moved card stays in its new column', (tester) async {
    await _open(tester, [_task('a', 'Alpha')]);
    await _drag(
      tester,
      'Alpha',
      tester.getBottomLeft(find.byKey(const ValueKey('board-column-doing'))) +
          const Offset(100, -30),
    );
    expect(_in('doing', 'Alpha'), findsOneWidget);
  });

  testWidgets('two tasks of one id keep the order they were given', (
    tester,
  ) async {
    // Both notes have a task "a".
    await _open(tester, [
      _task('a', 'Alpha'),
      _task('a', 'Beta', path: 'q.typ'),
      _task('c', 'Gamma'),
    ]);
    List<String> order() {
      final texts = ['Alpha', 'Beta', 'Gamma'];
      return texts..sort(
        (a, b) => tester
            .getTopLeft(find.text(a))
            .dy
            .compareTo(tester.getTopLeft(find.text(b)).dy),
      );
    }

    // To the place above the first card.
    Future<void> toTop(String text, List<String> then) async {
      await _drag(
        tester,
        text,
        tester.getCenter(find.byKey(const ValueKey('board-todo-0'))),
      );
      await settleUntil(tester, () => listEquals(order(), then));
      expect(order(), then);
    }

    await toTop('Beta', ['Beta', 'Alpha', 'Gamma']);
    await toTop('Gamma', ['Gamma', 'Beta', 'Alpha']);
  });

  group('Gantt', () {
    setUp(() => GanttView.debugToday = DateTime(2026, 12, 2));
    tearDown(() => GanttView.debugToday = null);

    Future<_Board> move(WidgetTester tester, Set<String> refused) async {
      // With a mouse a bar is dragged at once.
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final board = await _open(tester, [
        _task('a', 'Alpha'),
        _task('b', 'Beta', after: ['a'], day: '2026-12-04', due: '2026-12-05'),
      ], gantt: true);
      board.refused.addAll(refused);
      await tester.drag(
        find.byKey(const ValueKey('gantt-bar-a')),
        const Offset(48, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      debugDefaultTargetPlatformOverride = null;
      return board;
    }

    testWidgets('a move that was not written is not called moved', (
      tester,
    ) async {
      final board = await move(tester, {'a'});
      expect(find.textContaining('Moved'), findsNothing);
      expect(find.text('Undo'), findsNothing);
      expect(find.textContaining('Could not update'), findsOneWidget);
      // What follows it stays too.
      expect(board.written, isEmpty);
    });

    testWidgets('a move written in part says so, Undo takes that part back', (
      tester,
    ) async {
      final board = await move(tester, {'b'});
      expect(find.textContaining('Moved 1 of 2 tasks'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(board.written, ['a', 'a']);
    });
  });
}
