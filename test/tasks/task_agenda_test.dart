import 'package:anthorum_ui/surfaces.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum/task_agenda.dart';
import 'package:anthorum/widgets/task_list.dart';
import 'package:anthorum/widgets/task_row.dart';
import 'package:anthorum/widgets/work_surface.dart';

TaskRef task(
  String id, {
  String? due,
  String? scheduled,
  String? project,
  String path = 'notes/a.typ',
  String status = 'todo',
  List<String> completed = const [],
}) => TaskRef(
  id: id,
  notePath: path,
  text: 'Task $id',
  due: due,
  scheduled: scheduled,
  project: project,
  status: status,
  completed: completed,
);

void main() {
  const today = '2026-10-05';
  final notes = {
    'notes/a.typ': const NoteRef(
      id: 'a',
      path: 'notes/a.typ',
      title: 'Alpha',
      kind: 'note',
      outgoingLinks: [],
      tags: [],
    ),
    'daily/today.typ': const NoteRef(
      id: 'd',
      path: 'daily/today.typ',
      title: 'Daily',
      kind: 'daily',
      date: today,
      outgoingLinks: [],
      tags: [],
    ),
  };

  String when(TaskRef t, [String day = today]) => taskWhen(t, notes, day);

  test('Today includes a written task before its daily page is indexed', () {
    final written = task('plan', path: 'daily/2026/10/$today.typ');
    expect(when(written), 'Today');
    expect(when(written, '2026-10-06'), 'From journal');
  });

  test('open, done and cancelled tasks each have a When', () {
    expect(when(task('todo')), 'No date');
    expect(when(task('doing', status: 'doing', due: today)), 'Today');
    expect(when(task('recent', status: 'done', completed: [today])), 'Done');
    expect(
      when(task('old', status: 'done', completed: ['2000-01-01'])),
      'Done',
    );
    expect(
      when(task('cancelled', status: 'cancelled', due: today)),
      'Cancelled',
    );
  });

  test('When precedence and date boundaries', () {
    expect(
      when(
        task('overdue', due: '2026-10-04T23:00:00', path: 'daily/today.typ'),
      ),
      'Overdue',
    );
    expect(when(task('due', due: today)), 'Today');
    expect(when(task('daily', path: 'daily/today.typ')), 'Today');
    expect(
      when(task('dated', due: '2026-10-06', path: 'daily/today.typ')),
      'Next 14 days',
    );
    expect(when(task('scheduled', scheduled: '2026-10-01')), 'Today');
    expect(when(task('tomorrow', due: '2026-10-06')), 'Next 14 days');
    expect(when(task('edge', due: '2026-10-19')), 'Next 14 days');
    expect(when(task('later', due: '2026-10-20')), 'Later');
    expect(when(task('project', project: 'Work')), 'No date');
    expect(when(task('a', due: today), '2026-10-06'), 'Overdue');
    expect(
      when(task('j', path: 'daily/2026/09/2026-09-30.typ')),
      'From journal',
    );
  });

  test('order is nearest date first, then journal days newest first', () {
    final ordered = tasksInAgendaOrder([
      task('older', path: 'daily/2026/09/2026-09-30.typ'),
      task('later', due: '2026-10-20'),
      task('newer', path: 'daily/2026/10/2026-10-01.typ'),
      task('soon', scheduled: '2026-10-06'),
    ], notes);
    expect(ordered.map((t) => t.id), ['soon', 'later', 'newer', 'older']);
  });

  testWidgets(
    'Library can open Tasks directly; grouped by When, rows keep actions',
    (tester) async {
      // The header fixtures added below push lazily built rows off a 600 px view.
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final tasks = [
        task('hidden', project: 'Work'),
        task('journal', path: 'daily/2020/10/2020-10-03.typ'),
        task(
          'overdue-header',
          due: DateTime.now()
              .subtract(const Duration(days: 1))
              .toIso8601String()
              .split('T')
              .first,
        ),
        task(
          'upcoming-header',
          due: DateTime.now()
              .add(const Duration(days: 1))
              .toIso8601String()
              .split('T')
              .first,
        ),
      ];
      String? opened;
      String? status;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LibraryView(
              searchOpen: true,
              initialTab: Surface.libraryTasks,
              index: VaultIndex(
                notesByPath: notes,
                backlinksByTarget: {},
                tasks: tasks,
              ),
              calendar: const [],
              dayMarks: (daily: <String>{}, refs: <String>{}),
              progressByPath: const {},
              onOpenPath: (p) => opened = p,
              onOpenDay: (_) {},
              onSetTaskStatus: (t, s) async {
                status = s;
              },
              onSetReadStatus: (_, _) async {},
              onSetRelevance: (_, _) async {},
              onCreateNote: (_) {},
              onCreateEntity: () {},
              onImportMarkdownArticles: () async {},
              onReadPath: (_) {},
              onDeleteArticle: (_) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final (name, count) in [
        ('Overdue', 1),
        ('Next 14 days', 1),
        ('No date', 1),
        ('From journal', 1),
      ]) {
        expect(
          find.byWidgetPredicate(
            (w) => w is AppSectionHeader && w.title == name && w.count == count,
          ),
          findsOneWidget,
        );
      }
      expect(
        tester.getTopLeft(find.text('Task journal')).dy,
        greaterThan(tester.getTopLeft(find.text('Task hidden')).dy),
      );
      expect(find.text('Oct 3'), findsOneWidget);
      expect(find.byKey(const Key('tasks-search')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('tasks-search')), 'hidden');
      await tester.pumpAndSettle();
      expect(find.text('Task journal'), findsNothing);
      await tester.enterText(find.byKey(const Key('tasks-search')), '');
      await tester.pumpAndSettle();
      expect(find.text('Task journal'), findsOneWidget);
      await tester.tap(find.text('Task hidden'));
      expect(opened, 'notes/a.typ');
      await tester.tap(
        find.descendant(
          of: find.widgetWithText(TaskRow, 'Task hidden'),
          matching: find.byTooltip('Task status'),
        ),
      );
      expect(status, 'done');
    },
  );

  testWidgets('a task list follows an index changed in place', (tester) async {
    final tasks = [task('a')];
    Widget page() => MaterialApp(
      home: Scaffold(
        body: TaskList(
          tasks: tasks,
          notes: notes,
          onOpenPath: (_) {},
          onSetStatus: (_, _) async {},
        ),
      ),
    );
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    tasks[0] = task('b');
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    expect(find.text('Task a'), findsNothing);
    expect(find.text('Task b'), findsOneWidget);
  });
}
