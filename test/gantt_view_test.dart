import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/gantt_view.dart';
import 'package:anthorum_core/anthorum_core.dart';

TaskRef task(
  String id, {
  String? scheduled,
  String? due,
  String status = 'todo',
  List<String> deps = const [],
}) => TaskRef(
  id: id,
  notePath: 'p.typ',
  text: 'Task $id',
  status: status,
  scheduled: scheduled,
  due: due,
  dependencies: deps,
);

void main() {
  group('ganttSpan', () {
    test('start to due, due only is a milestone, no dates is null', () {
      final bar = ganttSpan(
        task('a', scheduled: '2026-12-01', due: '2026-12-03'),
      )!;
      expect(bar.end.difference(bar.start).inDays, 2);
      expect(bar.milestone, isFalse);
      expect(ganttSpan(task('b', due: '2026-12-03'))!.milestone, isTrue);
      expect(ganttSpan(task('c')), isNull);
      final oneDay = ganttSpan(task('d', scheduled: '2026-12-05T09:30'))!;
      expect(oneDay.start, oneDay.end);
    });
  });

  test('shiftTaskDate keeps a time and crosses months', () {
    expect(shiftTaskDate('2026-12-30', 3), '2027-01-02');
    expect(shiftTaskDate('2026-12-30T09:00', 1), '2026-12-31T09:00');
  });

  group('planGanttMove', () {
    final a = task('a', scheduled: '2026-12-01', due: '2026-12-03');
    final b = task(
      'b',
      scheduled: '2026-12-04',
      due: '2026-12-05',
      deps: ['a'],
    );
    final c = task(
      'c',
      scheduled: '2026-12-10',
      due: '2026-12-12',
      deps: ['b'],
    );
    final done = task(
      'd',
      scheduled: '2026-12-04',
      due: '2026-12-04',
      status: 'done',
      deps: ['a'],
    );
    final all = [a, b, c, done];

    test('moving pushes followers that now overlap, keeps their length', () {
      final changes = {for (final c in planGanttMove(a, 2, all)) c.task.id: c};
      expect(changes['a']!.scheduled, '2026-12-03');
      expect(changes['a']!.due, '2026-12-05');
      expect(changes['b']!.scheduled, '2026-12-06');
      expect(changes['b']!.due, '2026-12-07');
      expect(changes.containsKey('c'), isFalse, reason: 'c still starts later');
      expect(
        changes.containsKey('d'),
        isFalse,
        reason: 'done tasks never move',
      );
    });

    test('a push travels down the chain', () {
      final ids = planGanttMove(a, 8, all).map((c) => c.task.id).toSet();
      expect(ids, {'a', 'b', 'c'});
    });

    test('moving back does not pull followers', () {
      final changes = planGanttMove(a, -2, all);
      expect(changes.map((c) => c.task.id), ['a']);
    });

    test('stretching the end moves only the due date', () {
      final change = planGanttMove(a, 1, all, edge: GanttEdge.end).first;
      expect(change.scheduled, '2026-12-01');
      expect(change.due, '2026-12-04');
    });

    test('a stretch past the other end is refused', () {
      expect(planGanttMove(a, 5, all, edge: GanttEdge.start), isEmpty);
    });

    test('a milestone moves its due date only', () {
      final m = task('m', due: '2026-12-08');
      final change = planGanttMove(m, 1, [m]).single;
      expect(change.scheduled, isNull);
      expect(change.due, '2026-12-09');
    });

    test('stretching a start-only task gives it a due date', () {
      final s = task('s', scheduled: '2026-12-08');
      final change = planGanttMove(s, 2, [s], edge: GanttEdge.end).single;
      expect(change.scheduled, '2026-12-08');
      expect(change.due, '2026-12-10');
    });
  });

  testWidgets('dragging a bar on desktop writes both dates', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    GanttView.debugToday = DateTime(2026, 12, 2);
    addTearDown(() => GanttView.debugToday = null);
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final a = task('a', scheduled: '2026-12-01', due: '2026-12-06');
    List<GanttChange>? written;
    TaskRef? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GanttView(
            tasks: [a, task('u')],
            columns: const ['todo', 'doing', 'done'],
            onOpen: (t) => opened = t,
            onSetDates: (changes) async => written = changes,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Todo · 1'), findsOneWidget);
    expect(find.textContaining('1 task without dates'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('gantt-bar-a')));
    expect(opened?.id, 'a');
    // Month zoom on desktop: 16 px a day; three days to the right.
    await tester.drag(
      find.byKey(const ValueKey('gantt-bar-a')),
      const Offset(48, 0),
    );
    await tester.pumpAndSettle();
    expect(written, isNotNull);
    expect(written!.single.scheduled, '2026-12-04');
    expect(written!.single.due, '2026-12-09');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Late filter and zoom menu', (tester) async {
    GanttView.debugToday = DateTime(2026, 12, 10);
    addTearDown(() => GanttView.debugToday = null);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GanttView(
            tasks: [
              task('late', scheduled: '2026-12-01', due: '2026-12-05'),
              task('ok', scheduled: '2026-12-09', due: '2026-12-15'),
            ],
            columns: const ['todo'],
            onOpen: (_) {},
            onSetDates: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Late · 1'), findsOneWidget);
    expect(find.text('Todo · 2'), findsOneWidget);
    await tester.tap(find.text('Late · 1'));
    await tester.pumpAndSettle();
    expect(find.text('Todo · 1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('gantt-zoom')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quarter').last);
    await tester.pumpAndSettle();
    expect(find.text('Quarter'), findsOneWidget);
  });
}
