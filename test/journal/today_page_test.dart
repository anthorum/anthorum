import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/agenda_timeline.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum_core/models.dart';

NoteRef _article(String id) => NoteRef(
  id: id,
  path: 'articles/$id.typ',
  title: 'Article $id',
  kind: 'article',
  outgoingLinks: const [],
  tags: const [],
);

TaskRef _task(String id, {String? due}) => TaskRef(
  id: id,
  text: 'Task $id',
  notePath: 'notes/$id.typ',
  status: 'todo',
  due: due,
);

void main() {
  Future<void> openDock(WidgetTester t, String name) async {
    await t.tap(find.byKey(ValueKey('today-dock-$name')));
    await t.pumpAndSettle();
  }

  testWidgets('indexing', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TodayPage(
            indexing: true,
            tasks: const [],
            recent: const [],
            editor: const SizedBox(),
            onOpenPath: (_) {},
            onSetStatus: (_, _) async {},
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('today-dock-agenda')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an event with a badly written date does not break the day', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TodayPage(
            shownDay: DateTime(2027, 1, 2),
            events: const [
              CalendarItem(
                date: '2027-1-5',
                title: 'Trip',
                kind: CalendarItemKind.dateRef,
                notePath: 'notes/trip.typ',
              ),
            ],
            tasks: const [],
            recent: const [],
            editor: const Text('The day'),
            onOpenPath: (_) {},
            onSetStatus: (_, _) async {},
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('The day'), findsOneWidget);
  });

  testWidgets('timed events show on the agenda timeline with time and room', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TodayPage(
            shownDay: DateTime(2001, 1, 2),
            events: const [
              CalendarItem(
                date: '2001-01-02',
                start: '2001-01-02T14:00:00',
                end: '2001-01-02T15:30:00',
                detail: 'Lab 020',
                kind: CalendarItemKind.dateRef,
                title: 'Afternoon lab',
                notePath: 'events/lab.typ',
              ),
              CalendarItem(
                date: '2001-01-02',
                start: '09:00',
                end: '10:30',
                kind: CalendarItemKind.dateRef,
                title: 'Morning class',
                notePath: 'events/class.typ',
              ),
            ],
            tasks: const [],
            recent: const [],
            editor: const SizedBox(),
            onOpenPath: (_) {},
            onSetStatus: (_, _) async {},
          ),
        ),
      ),
    );
    await openDock(tester, 'agenda');
    expect(find.byType(AgendaTimeline), findsOneWidget);
    expect(find.text('09:00'), findsOneWidget);
    expect(find.text('15:30'), findsOneWidget);
    expect(find.text('Lab 020'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Morning class')).dy,
      lessThan(tester.getTopLeft(find.text('Afternoon lab')).dy),
    );
    // Not today: no now dot.
    expect(find.byKey(const ValueKey('agenda-now-dot')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Agenda lists events and due tasks for the shown day', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TodayPage(
            shownDay: DateTime(2001, 1, 2),
            events: const [
              CalendarItem(
                date: '2001-01-02',
                start: '09:00',
                kind: CalendarItemKind.dateRef,
                title: 'Shown class',
                notePath: 'events/class.typ',
              ),
              CalendarItem(
                date: '2001-01-03',
                kind: CalendarItemKind.dateRef,
                title: 'Other class',
                notePath: 'events/other.typ',
              ),
            ],
            tasks: [
              _task('shown', due: '2001-01-02'),
              _task('other', due: '2001-01-03'),
            ],
            recent: const [],
            editor: const SizedBox(),
            onOpenPath: (_) {},
            onSetStatus: (_, _) async {},
          ),
        ),
      ),
    );
    expect(find.text('2'), findsOneWidget);
    expect(find.text('Shown class'), findsNothing);
    await openDock(tester, 'agenda');
    expect(find.text('Shown class'), findsOneWidget);
    expect(find.text('Task shown'), findsOneWidget);
    expect(find.text('Other class'), findsNothing);
    expect(find.text('Task other'), findsNothing);
  });

  testWidgets('Empty shown day links to the next event', (tester) async {
    var day = DateTime(2001, 1, 2);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => TodayPage(
              shownDay: day,
              onOpenDay: (next) => setState(() => day = next),
              events: const [
                CalendarItem(
                  date: '2001-01-04',
                  start: '2001-01-04T08:00',
                  kind: CalendarItemKind.dateRef,
                  title: 'Later class',
                  notePath: 'events/later.typ',
                ),
                CalendarItem(
                  date: '2001-01-03',
                  start: '08:00',
                  kind: CalendarItemKind.dateRef,
                  title: 'Lab',
                  notePath: 'events/lab.typ',
                ),
                CalendarItem(
                  date: '2001-01-03',
                  start: '2001-01-03T09:00',
                  kind: CalendarItemKind.dateRef,
                  title: 'Consultation',
                  notePath: 'events/consultation.typ',
                ),
                CalendarItem(
                  date: '2001-01-01',
                  start: '2001-01-01T08:00',
                  kind: CalendarItemKind.dateRef,
                  title: 'Past class',
                  notePath: 'events/past.typ',
                ),
              ],
              tasks: const [],
              recent: const [],
              editor: const SizedBox(),
              onOpenPath: (_) {},
              onSetStatus: (_, _) async {},
            ),
          ),
        ),
      ),
    );
    expect(find.text('Next: Wed'), findsOneWidget);
    expect(find.text('2'), findsNothing);
    await openDock(tester, 'agenda');
    final next = find.text('Nothing today · Next: Wed 3 Jan 08:00 Lab');
    expect(next, findsOneWidget);
    expect(find.text('Lab'), findsNothing);
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(day, DateTime(2001, 1, 3));
    expect(find.byKey(const ValueKey('today-dock-agenda')), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('Consultation'), findsNothing);
    await openDock(tester, 'agenda');
    expect(find.text('Consultation'), findsOneWidget);
    expect(find.text('Lab'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Lab')).dy,
      lessThan(tester.getTopLeft(find.text('Consultation')).dy),
    );
  });

  testWidgets('a task ticked in the open sheet leaves it', (tester) async {
    final today = DateTime.now().toIso8601String().substring(0, 10);
    var tasks = [_task('one', due: today), _task('two', due: today)];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => TodayPage(
              tasks: tasks,
              recent: const [],
              editor: const SizedBox(),
              onOpenPath: (_) {},
              onSetStatus: (done, _) async => setState(
                () => tasks = [
                  for (final task in tasks)
                    if (task.id != done.id) task,
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await openDock(tester, 'agenda');
    await tester.tap(find.byTooltip('Task status').first);
    await tester.pumpAndSettle();
    expect(find.text('Task one'), findsNothing);
    expect(find.text('Task two'), findsOneWidget);
    await tester.tap(find.byTooltip('Task status'));
    await tester.pumpAndSettle();
    expect(find.text('Task two'), findsNothing);
    expect(find.text('Nothing left here'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Overdue starts collapsed', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TodayPage(
            tasks: [
              _task('due', due: '2000-01-01'),
              _task('undated'),
            ],
            recent: const [],
            editor: const SizedBox(),
            onOpenPath: (_) {},
            onSetStatus: (_, _) async {},
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('today-dock-agenda')), findsOneWidget);
    await openDock(tester, 'agenda');
    expect(find.text('Task due'), findsNothing);
    expect(find.text('Task undated'), findsNothing);
    await tester.tap(find.text('Overdue · 1'));
    await tester.pumpAndSettle();
    expect(find.text('Task due'), findsOneWidget);
    expect(find.text('Task undated'), findsNothing);
  });

  testWidgets('Agenda orders events, shows today tasks and links to all tasks', (
    tester,
  ) async {
    final now = DateTime.now();
    final today =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    var openedTasks = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TodayPage(
            events: [
              CalendarItem(
                date: today,
                start: '${today}T15:00',
                kind: CalendarItemKind.dateRef,
                title: 'Lab',
                notePath: 'events/lab.typ',
              ),
              CalendarItem(
                date: today,
                start: '${today}T09:00',
                kind: CalendarItemKind.dateRef,
                title: 'Class',
                notePath: 'events/class.typ',
              ),
              CalendarItem(
                date: '2000-01-01',
                kind: CalendarItemKind.dateRef,
                title: 'Old event',
                notePath: 'events/old.typ',
              ),
            ],
            tasks: [
              _task('today', due: today),
              TaskRef(
                id: 'scheduled',
                text: 'Scheduled task',
                notePath: 'notes/s.typ',
                scheduled: today,
              ),
              _task('overdue', due: '2000-01-01'),
              _task('future', due: '9999-01-01'),
              _task('undated'),
              TaskRef(
                id: 'done',
                text: 'Done task',
                notePath: 'notes/d.typ',
                due: today,
                status: 'done',
              ),
            ],
            recent: const [],
            editor: const SizedBox(),
            onOpenPath: (_) {},
            onSetStatus: (_, _) async {},
            onAllTasks: () => openedTasks = true,
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('today-dock-agenda')), findsOneWidget);
    expect(find.text('All tasks →'), findsNothing);
    await openDock(tester, 'agenda');
    expect(
      tester.getTopLeft(find.text('Class')).dy,
      lessThan(tester.getTopLeft(find.text('Lab')).dy),
    );
    expect(find.text('Task today'), findsOneWidget);
    expect(find.text('Scheduled task'), findsOneWidget);
    expect(find.text('Task overdue'), findsNothing);
    expect(find.text('Task future'), findsNothing);
    expect(find.text('Task undated'), findsNothing);
    expect(find.text('Done task'), findsNothing);
    expect(find.text('Old event'), findsNothing);
    await tester.ensureVisible(find.text('All tasks →'));
    await tester.tap(find.text('All tasks →'));
    expect(openedTasks, isTrue);
    // AU.3: the sheet closes, so the task list is not opened under it.
    await tester.pumpAndSettle();
    expect(find.text('All tasks →'), findsNothing);
  });

  testWidgets('continue reading renders each entry as a card with progress', (
    tester,
  ) async {
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TodayPage(
            tasks: const [],
            recent: [(_article('a'), 0.4), (_article('b'), 0.0)],
            editor: const SizedBox(),
            onOpenPath: (_) {},
            onSetStatus: (task, status) async {},
            onReadPath: opened.add,
          ),
        ),
      ),
    );
    await openDock(tester, 'reading');
    expect(find.byType(Card), findsNWidgets(2));
    expect(find.text('40%'), findsOneWidget);
    expect(find.text('0%'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(Card),
        matching: find.byType(LinearProgressIndicator),
      ),
      findsNWidgets(2),
    );

    await tester.tap(find.text('Article a'));
    await tester.pumpAndSettle();
    expect(opened, ['articles/a.typ']);
  });

  testWidgets('with nothing due the editor gets the whole page', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TodayPage(
            tasks: const [],
            recent: const [],
            editor: Container(key: const Key('editor')),
            onOpenPath: (_) {},
            onSetStatus: (task, status) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final editorSize = tester.getSize(find.byKey(const Key('editor')));
    final pageSize = tester.getSize(find.byType(TodayPage));
    expect(editorSize.height, greaterThanOrEqualTo(pageSize.height * 0.8));
    expect(find.text('Nothing actionable today'), findsNothing);
  });

  testWidgets('the dock takes exactly 48 dp, however many items', (
    tester,
  ) async {
    Widget page({
      List<TaskRef> tasks = const [],
      List<(NoteRef, double)> recent = const [],
    }) => MaterialApp(
      home: Scaffold(
        body: TodayPage(
          tasks: tasks,
          recent: recent,
          editor: Container(key: const Key('editor')),
          onOpenPath: (_) {},
          onSetStatus: (task, status) async {},
        ),
      ),
    );
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    final emptyHeight = tester.getSize(find.byKey(const Key('editor'))).height;
    await tester.pumpWidget(
      page(
        tasks: [
          for (var i = 0; i < 8; i++) _task('t$i', due: '2000-01-0${i + 1}'),
        ],
        recent: [for (var i = 0; i < 8; i++) (_article('a$i'), 0.1 * i)],
      ),
    );
    await tester.pumpAndSettle();
    final fullHeight = tester.getSize(find.byType(TodayPage)).height;
    expect(emptyHeight, fullHeight);
    expect(
      tester.getSize(find.byKey(const Key('editor'))).height,
      fullHeight - 48,
    );
    await tester.pumpWidget(page(tasks: [_task('one', due: '2000-01-01')]));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byKey(const Key('editor'))).height,
      fullHeight - 48,
    );
  });

  testWidgets(
    'agenda row tap opens the note; completing stays the checkbox\'s job',
    (tester) async {
      final opened = <String>[];
      var setStatusCalls = 0;
      // Fixed past date so the task is always in today's agenda regardless
      // of when this test runs.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TodayPage(
              tasks: [_task('t1', due: '2000-01-01')],
              recent: const [],
              editor: const SizedBox(),
              onOpenPath: opened.add,
              onSetStatus: (task, status) async {
                setStatusCalls++;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Task t1'), findsNothing);
      await openDock(tester, 'agenda');
      await tester.tap(find.text('Overdue · 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Task t1'));
      expect(opened, ['notes/t1.typ']);
      expect(setStatusCalls, 0);
    },
  );

  testWidgets('incoming chip opens Incoming, not the sheet', (tester) async {
    var opened = 0;
    final questions = ValueNotifier(0);
    addTearDown(questions.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TodayPage(
            tasks: const [],
            recent: const [],
            editor: const SizedBox(),
            onOpenPath: (_) {},
            onSetStatus: (_, _) async {},
            incomingCount: 3,
            questions: questions,
            onIncoming: () => opened++,
          ),
        ),
      ),
    );
    expect(find.text('3 questions in Incoming'), findsOneWidget);
    // The rest of the vault is counted later.
    questions.value = 5;
    await tester.pump();
    expect(find.text('5 questions in Incoming'), findsOneWidget);
    await openDock(tester, 'incoming');
    expect(opened, 1);
    expect(find.byKey(const ValueKey('today-sheet-segments')), findsNothing);
  });

  testWidgets('typing hides the dock', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TodayPage(
            tasks: const [],
            recent: const [],
            editor: const SizedBox(),
            typing: true,
            onOpenPath: (_) {},
            onSetStatus: (_, _) async {},
            incomingCount: 3,
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('today-dock')), findsNothing);
  });
}
