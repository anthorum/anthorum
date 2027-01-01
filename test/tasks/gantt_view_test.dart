import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/gantt_view.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/table.dart';

TaskRef task(
  String id, {
  String? scheduled,
  String? due,
  String status = 'todo',
  List<String> deps = const [],
  String? parent,
}) => TaskRef(
  id: id,
  notePath: 'p.typ',
  text: 'Task $id',
  status: status,
  scheduled: scheduled,
  due: due,
  dependencies: deps,
  properties: {'parent': ?parent},
);

void main() {
  testWidgets('an empty timeline speaks of the tray only when it is there', (
    tester,
  ) async {
    for (final tasks in [
      <TaskRef>[],
      [task('u')],
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GanttView(
              tasks: tasks,
              columns: const ['todo', 'doing', 'done'],
              onOpen: (_) {},
              onSetDates: (_) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('No dates yet'), findsOneWidget);
      final tray = tasks.isEmpty ? findsNothing : findsOneWidget;
      expect(find.textContaining('without dates'), tray);
      expect(find.textContaining('tray below'), tray);
    }
  });

  testWidgets('a long tray builds its chips as they are scrolled to', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GanttView(
            tasks: [for (var i = 0; i < 250; i++) task('$i')],
            columns: const ['todo'],
            onOpen: (_) {},
            onSetDates: (_) async {},
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Show'));
    await tester.pumpAndSettle();
    final chips = find.byType(ActionChip, skipOffstage: false);
    expect(chips, findsNWidgets(100));
    for (var i = 0; i < 3; i++) {
      await tester.drag(chips.hitTestable().first, const Offset(0, -20000));
      await tester.pumpAndSettle();
    }
    expect(chips, findsNWidgets(250));
  });

  testWidgets('a task without dates can be dropped on an empty timeline', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final written = <GanttChange>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GanttView(
            tasks: [task('u')],
            columns: const ['todo'],
            onOpen: (_) {},
            onSetDates: (dates) async => written.addAll(dates),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Show'));
    await tester.pumpAndSettle();
    final chip = tester.getCenter(find.text('Task u'));
    final to = tester.getCenter(find.text('No dates yet'));
    await tester.dragFrom(chip, to - chip);
    await tester.pumpAndSettle();
    expect(written.single.task.id, 'u');
    expect(written.single.due, isNotNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a milestone says its name and day to a screen reader', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GanttView(
            tasks: [task('m', due: '2026-12-03')],
            columns: const ['todo'],
            onOpen: (_) {},
            onSetDates: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Task m, 2026-12-03'), findsOneWidget);
    handle.dispose();
  });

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

  group('levels', () {
    final phase = task('p');
    final a = task(
      'a',
      parent: 'p',
      scheduled: '2026-12-01',
      due: '2026-12-03',
    );
    final b = task(
      'b',
      parent: 'p',
      scheduled: '2026-12-04',
      due: '2026-12-08',
      deps: ['a'],
    );
    final old = task('o', parent: 'p', due: '2026-12-01', status: 'done');
    final next = task('n', deps: ['p']);
    final n1 = task(
      'n1',
      parent: 'n',
      scheduled: '2026-12-09',
      due: '2026-12-10',
    );
    final all = [phase, a, b, old, next, n1];
    final tree = TaskTree(all);

    test('a parent runs from the first start to the last end below it', () {
      final span = ganttSpan(phase, tree: tree)!;
      expect(span.start, DateTime.utc(2026, 12));
      expect(span.end, DateTime.utc(2026, 12, 8));
      expect(ganttSpan(phase), isNull);
      final due = task('p', due: '2026-12-05');
      final own = ganttSpan(due, tree: TaskTree([due, a, b]))!;
      expect(own.start, DateTime.utc(2026, 12));
      expect(own.end, DateTime.utc(2026, 12, 5), reason: 'its own date wins');
    });

    test('moving a parent moves what is open below it, once', () {
      final changes = {
        for (final c in planGanttMove(phase, 2, all, tree: tree)) c.task.id: c,
      };
      expect(changes['a']!.scheduled, '2026-12-03');
      expect(changes['b']!.scheduled, '2026-12-06');
      expect(changes['b']!.due, '2026-12-10');
      expect(changes.containsKey('o'), isFalse, reason: 'done');
      expect(changes.containsKey('p'), isFalse, reason: 'has no own dates');
      // The next phase waits for this one, so its tasks are pushed.
      expect(changes['n1']!.scheduled, '2026-12-11');
    });

    test('a child that makes its parent longer pushes what waits for it', () {
      final ids = planGanttMove(
        b,
        1,
        all,
        edge: GanttEdge.end,
      ).map((c) => c.task.id);
      expect(ids, ['b', 'n1']);
    });

    test('tasks that wait for each other do not push for ever', () {
      final x = task('x', scheduled: '2026-12-01', deps: ['z']);
      final y = task('y', scheduled: '2026-12-01', deps: ['x', 'z']);
      final z = task('z', scheduled: '2026-12-01', deps: ['y']);
      expect(planGanttMove(x, 1, [x, y, z]), isNotEmpty);
    });

    for (final wide in [true, false]) {
      testWidgets('rows fold, ${wide ? 'desktop' : 'phone'}', (tester) async {
        GanttView.debugToday = DateTime(2026, 12, 2);
        addTearDown(() => GanttView.debugToday = null);
        tester.view.physicalSize = Size(wide ? 1280 : 360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        TaskRef? opened;
        final undated = task('u', parent: 'p');
        final tasks = [
          task('m'),
          task('p', parent: 'm', due: '2026-12-05'),
          a,
          b,
          old,
          undated,
          task('lone'),
        ];
        Widget view({List<TaskRef>? shown}) => MaterialApp(
          home: Scaffold(
            body: GanttView(
              tasks: tasks,
              shown: shown,
              columns: const ['todo', 'doing', 'done'],
              onOpen: (t) => opened = t,
              onSetDates: (_) async {},
            ),
          ),
        );
        Finder row(String id) => find.byKey(ValueKey('gantt-row-$id'));
        Finder fold(String id) => find.byKey(ValueKey('board-fold-$id'));
        await tester.pumpWidget(view());
        await tester.pumpAndSettle();
        expect(find.textContaining('Todo ·'), findsNothing);
        expect(row('m'), findsOneWidget);
        expect(row('p'), findsNothing, reason: 'folded at first');
        expect(find.text('1/4'), findsOneWidget);
        expect(find.textContaining('1 task without dates'), findsOneWidget);

        await tester.tap(fold('m'));
        await tester.pumpAndSettle();
        await tester.tap(fold('p'));
        await tester.pumpAndSettle();
        expect(row('a'), findsOneWidget);
        expect(row('u'), findsOneWidget);
        expect(find.byKey(const ValueKey('gantt-late-p')), findsOneWidget);
        expect(find.byKey(const ValueKey('gantt-late-m')), findsNothing);
        await tester.tap(find.text('Task u'));
        expect(opened?.id, 'u');

        // A filter opens the way to what it finds, and hides the rest.
        await tester.pumpWidget(view(shown: [b]));
        await tester.pumpAndSettle();
        expect(row('m'), findsOneWidget);
        expect(row('b'), findsOneWidget);
        expect(row('a'), findsNothing);
        await tester.tap(fold('p'));
        await tester.pumpAndSettle();
        expect(row('b'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }
  });

  for (final width in [390.0, 1280.0]) {
    testWidgets(
      'a long chart builds only the rows near the screen, $width wide',
      (tester) async {
        GanttView.debugToday = DateTime(2026, 12, 2);
        addTearDown(() => GanttView.debugToday = null);
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        Future<void> show(int count) => tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: GanttView(
                tasks: [
                  for (var i = 0; i < count; i++)
                    task('t$i', scheduled: '2026-12-01', due: '2026-12-06'),
                ],
                sorted: true,
                columns: const ['todo', 'doing', 'done'],
                onOpen: (_) {},
                onSetDates: (_) async {},
              ),
            ),
          ),
        );
        Finder row(int i) => find.byKey(ValueKey('gantt-row-t$i'));
        bool onScreen(int i) {
          final view = tester.getRect(find.byType(GanttView));
          final rect = tester.getRect(row(i));
          return rect.top >= view.top && rect.bottom <= view.bottom;
        }

        final built = find.byWidgetPredicate(
          (w) => switch (w.key) {
            ValueKey(value: final String key) => key.startsWith('gantt-row-'),
            _ => false,
          },
        );
        await show(1000);
        await tester.pumpAndSettle();
        expect(row(0), findsOneWidget);
        expect(built.evaluate().length, lessThan(50));

        final down = tester
            .widgetList<SingleChildScrollView>(
              find.byType(SingleChildScrollView),
            )
            .firstWhere((view) => view.scrollDirection == Axis.vertical)
            .controller!;
        // A header, then the tasks, each 48 high.
        expect(
          down.position.maxScrollExtent + down.position.viewportDimension,
          1001 * 48,
        );
        down.jumpTo(500 * 48);
        await tester.pumpAndSettle();
        expect(row(0), findsNothing);
        expect(onScreen(500), isTrue);
        expect(built.evaluate().length, lessThan(50));
        down.jumpTo(down.position.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(onScreen(999), isTrue);

        // Fewer tasks while scrolled down: their rows are there.
        await show(30);
        await tester.pumpAndSettle();
        expect(onScreen(29), isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }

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

  testWidgets('a done task of any length fits its bar at every zoom', (
    tester,
  ) async {
    GanttView.debugToday = DateTime(2026, 12, 2);
    addTearDown(() => GanttView.debugToday = null);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GanttView(
            tasks: [
              for (var days = 2; days < 16; days++)
                task(
                  'd$days',
                  scheduled: '2026-12-01',
                  due: '2026-12-${'$days'.padLeft(2, '0')}',
                  status: 'done',
                ),
            ],
            sorted: true,
            columns: const ['todo', 'done'],
            onOpen: (_) {},
            onSetDates: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final zoom in ['Week', 'Month', 'Quarter']) {
      await tester.tap(find.byKey(const ValueKey('gantt-zoom')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(zoom).last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: zoom);
      expect(find.byKey(const ValueKey('gantt-bar-d2')), findsOneWidget);
    }
  });
}
