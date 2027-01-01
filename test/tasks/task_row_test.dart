import 'package:anthorum_ui/surfaces.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_core/anthorum_core.dart' show boardColumnLabel;
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/knowledge_screen.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/saved_searches.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/calendar_tab.dart';
import 'package:anthorum/widgets/journal_feed.dart';
import 'package:anthorum/widgets/task_row.dart';
import 'package:anthorum/widgets/work_surface.dart';
import 'package:anthorum_core/search_index.dart';

void main() {
  testWidgets('Search and the Journal show a tick in the index they have', (
    tester,
  ) async {
    TaskRef task(String status) => TaskRef(
      id: 't',
      notePath: 'daily/2026-08-11.typ',
      text: 'Paint the fence',
      status: status,
    );
    const day = NoteRef(
      id: 'day',
      path: 'daily/2026-08-11.typ',
      title: '2026-08-11',
      kind: 'daily',
      date: '2026-08-11',
      outgoingLinks: [],
    );
    // A scan fills the same index again.
    final index = VaultIndex(
      notesByPath: {day.path: day},
      backlinksByTarget: {},
      tasks: [task('todo')],
    );
    final hits = [
      for (final (id, kind) in [('day', 'daily'), ('t', 'task')])
        PkmsSearchResult(
          id: id,
          path: day.path,
          title: id,
          kind: kind,
          tags: const [],
          score: 1,
        ),
    ];
    final vault = Vault.withStorage(
      _JournalStorage('#tylog.task(id: "t", text: "Paint the fence")'),
    );
    for (final search in [true, false]) {
      index.tasks.first = task('todo');
      Future<String> shown(int revision) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: search
                  ? KnowledgeScreen(
                      index: index,
                      indexRevision: revision,
                      problems: const [],
                      onOpenNote: (_) {},
                      recentPaths: [day.path],
                      search: (_, _, _) async => hits,
                    )
                  : CustomScrollView(
                      slivers: [
                        JournalFeed(
                          vault: vault,
                          index: index,
                          indexRevision: revision,
                          onOpenPath: (_) {},
                        ),
                      ],
                    ),
            ),
          ),
        );
        if (!search && revision == 1) {
          await tester.tap(find.byIcon(Icons.expand_more));
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
        }
        await tester.pumpAndSettle();
        return tester.widget<TaskRow>(find.byType(TaskRow)).task.status;
      }

      expect(await shown(1), 'todo');
      index.tasks.first = task('done');
      expect(await shown(2), 'done', reason: search ? 'Search' : 'Journal');
      // The recent day stays the day, and its task keeps its own row.
      if (search) expect(find.textContaining('Recent · '), findsOneWidget);
    }
  });

  testWidgets('the status box is named after its task for screen readers', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    for (final (status, checked) in [('todo', false), ('done', true)]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TaskRow(
              task: TaskRef(
                id: 't',
                notePath: 't.typ',
                text: 'Essay on Bauhaus',
                status: status,
              ),
              onOpenPath: (_) {},
              onSetStatus: (_, _) async {},
            ),
          ),
        ),
      );
      expect(
        tester.getSemantics(find.byType(IconButton).first),
        matchesSemantics(
          label: 'Essay on Bauhaus',
          hasCheckedState: true,
          isChecked: checked,
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          isFocusable: true,
          hasTapAction: true,
          hasLongPressAction: true,
          tooltip: 'Task status',
          hasFocusAction: true,
        ),
      );
    }
    handle.dispose();
  });

  Future<void> openDock(WidgetTester t, String name) async {
    await t.tap(find.byKey(ValueKey('today-dock-$name')));
    await t.pumpAndSettle();
  }

  testWidgets('open loan shows coarse time, overdue due date, and Returned', (
    tester,
  ) async {
    final start = DateTime.now().subtract(const Duration(minutes: 38));
    final due = DateTime.now().subtract(const Duration(days: 2));
    String? status;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TaskRow(
            task: TaskRef(
              id: 'loan',
              notePath: 'loan.typ',
              text: 'Equipment',
              status: 'doing',
              due: due.toIso8601String().split('T').first,
              properties: const {'loan': true},
              clocked: [ClockEntry(start: start.toIso8601String())],
            ),
            onOpenPath: (_) {},
            onSetStatus: (_, value) async {
              status = value;
            },
          ),
        ),
      ),
    );
    expect(find.text('out 38 min'), findsOneWidget);
    expect(find.textContaining('due '), findsOneWidget);
    final dueText = tester.widget<Text>(find.textContaining('due '));
    expect(
      dueText.style!.color,
      Theme.of(tester.element(find.text('Equipment'))).colorScheme.error,
    );
    await tester.tap(find.byTooltip('Returned'));
    await tester.pump();
    expect(status, 'done');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('360dp task chips stay on one run in every state', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final filled in [false, true]) {
      for (final running in [false, true]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: TaskRow(
                task: TaskRef(
                  id: 't',
                  notePath: 't.typ',
                  text: 'Task',
                  priority: filled ? 'urgent' : 'normal',
                  due: filled ? '2020-10-08' : null,
                  scheduled: filled
                      ? DateTime.now()
                            .add(const Duration(days: 1))
                            .toIso8601String()
                      : null,
                  recurrence: filled ? 'RRULE:FREQ=DAILY' : null,
                  status: running ? 'doing' : 'todo',
                  clocked: running
                      ? [ClockEntry(start: DateTime.now().toIso8601String())]
                      : [],
                ),
                onOpenPath: (_) {},
                onSetField: (_, _, _) async {},
              ),
            ),
          ),
        );
        await tester.pump();
        final rects = [
          for (final field
              in filled
                  ? ['priority', 'due', 'scheduled', 'repeat']
                  : ['fields'])
            tester.getRect(find.byKey(Key('task-chip-t-$field'))),
        ];
        expect(rects.map((r) => r.top).toSet(), hasLength(1));
        for (final rect in rects) {
          expect(rect.width, greaterThanOrEqualTo(48));
          expect(rect.height, greaterThanOrEqualTo(48));
        }
        if (filled) {
          for (final (icon, label) in [
            (AppIcons.calendarDate, 'Due'),
            (AppIcons.schedule, 'Scheduled'),
          ]) {
            expect(tester.widget<Icon>(find.byIcon(icon)).size, 16);
            expect(
              find.byWidgetPredicate(
                (w) => w is Tooltip && (w.message?.startsWith(label) ?? false),
              ),
              findsOneWidget,
            );
          }
        }
        if (filled) {
          expect(
            tester.widget<Icon>(find.byIcon(AppIcons.calendarDate)).color,
            Theme.of(
              tester.element(find.byIcon(AppIcons.calendarDate)),
            ).colorScheme.error,
          );
        } else {
          // Unset fields show no icon, only the one "more" chip (N-012).
          expect(find.byIcon(Icons.flag_outlined), findsNothing);
          expect(find.byTooltip('Due'), findsNothing);
          expect(find.byTooltip('Task options'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      }
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a day picked in the calendar reaches the task', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final set = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TaskRow(
            task: const TaskRef(id: 't', notePath: 't.typ', text: 'Task'),
            onOpenPath: (_) {},
            onSetField: (_, field, value) async => set.add('$field $value'),
          ),
        ),
      ),
    );
    await openTaskField(tester, 't', 'due');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Calendar'));
    await tester.pumpAndSettle();
    // The popup must not lie on the days.
    expect(find.byKey(const Key('task-field-popup')), findsNothing);
    await tester.tap(find.text('20'));
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    expect(set.single, matches(RegExp(r'^due \d{4}-\d\d-20$')));
  });

  testWidgets(
    'list date hint aligns with none and Back closes each popup first',
    (tester) async {
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: nav,
          home: const Scaffold(body: Text('Home')),
        ),
      );
      nav.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: TaskRow(
              task: const TaskRef(id: 't', notePath: 't.typ', text: 'Task'),
              onOpenPath: (_) {},
              onSetField: (_, _, _) async {},
              onSetStatus: (_, _) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final field in [
        'due',
        'scheduled',
        'priority',
        'repeat',
        'status',
      ]) {
        if (field == 'status') {
          await tester.longPress(find.byTooltip('Task status'));
        } else {
          await openTaskField(tester, 't', field);
        }
        await tester.pumpAndSettle();
        if (field == 'due' || field == 'scheduled') {
          expect(
            tester.getTopLeft(find.text('today / tomorrow / +3d')).dx,
            tester.getTopLeft(find.text('None')).dx,
          );
        }
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('task-field-popup')), findsNothing);
        expect(find.text('Task'), findsOneWidget);
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
    },
  );

  testWidgets(
    'TaskRow glyphs, toggle, status menu, source and shared field chips',
    (tester) async {
      tester.view.physicalSize = const Size(480, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final changes = <String>[];
      String? opened;
      for (final (status, glyph) in const [
        ('todo', Icons.check_box_outline_blank),
        ('doing', Icons.timelapse),
        ('done', Icons.check_box),
        ('cancelled', Icons.disabled_by_default_outlined),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: TaskRow(
                task: TaskRef(
                  id: 't',
                  notePath: 'notes/t.typ',
                  text: 'Call bank',
                  status: status,
                  priority: 'high',
                  due: '2026-10-08',
                  scheduled: '2026-10-09',
                  recurrence: 'RRULE:FREQ=DAILY',
                  clocked: const [
                    ClockEntry(
                      start: '2026-10-08T09:00:00Z',
                      end: '2026-10-08T09:05:00Z',
                    ),
                  ],
                ),
                onOpenPath: (path) => opened = path,
                onSetStatus: (_, next) async => changes.add(next),
                onSetField: (_, field, value) async =>
                    changes.add('$field:$value'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byIcon(glyph), findsOneWidget);
        await tester.tap(find.byTooltip('Task status'));
        expect(changes.last, status == 'done' ? 'todo' : 'done');
        await tester.longPress(find.byTooltip('Task status'));
        await tester.pumpAndSettle();
        for (final state in ['todo', 'doing', 'done', 'cancelled']) {
          expect(find.text(boardColumnLabel(state)), findsOneWidget);
        }
        await tester.tap(find.text(boardColumnLabel('cancelled')));
        await tester.pumpAndSettle();
        expect(changes.last, 'cancelled');
        for (final field in [
          'priority',
          'due',
          'scheduled',
          'repeat',
          'time',
        ]) {
          expect(find.byKey(Key('task-chip-t-$field')), findsOneWidget);
        }
        expect(find.byTooltip('Start timer'), findsNothing);
        expect(find.byTooltip('Stop timer'), findsNothing);
        expect(find.text('05:00'), findsOneWidget);
        await tester.tap(find.text('Call bank'));
        expect(opened, 'notes/t.typ');
        expect(tester.takeException(), isNull);
      }
      tester.view.physicalSize = const Size(320, 800);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const Key('task-chip-t-priority')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Urgent'));
      await tester.pumpAndSettle();
      expect(changes.last, 'priority:urgent');
      for (final field in ['due', 'scheduled']) {
        await tester.tap(find.byKey(Key('task-chip-t-$field')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('task-date-input')),
          'tomorrow',
        );
        await tester.pumpAndSettle();
        final tomorrow = DateTime.now()
            .add(const Duration(days: 1))
            .toIso8601String()
            .split('T')
            .first;
        await tester.tap(find.text(tomorrow));
        await tester.pumpAndSettle();
        expect(changes.last, '$field:$tomorrow');
      }
      await tester.tap(find.byKey(const Key('task-chip-t-repeat')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Weekly'));
      await tester.pumpAndSettle();
      expect(changes.last, 'repeat:RRULE:FREQ=WEEKLY');
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final field in ['priority', 'due', 'scheduled', 'repeat']) {
    testWidgets(
      '$field popup fits its rows above bottom navigation and keyboard',
      (tester) async {
        tester.view.physicalSize = const Size(405, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetViewInsets);
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              bottomNavigationBar: const SizedBox(
                key: Key('bottom-bar'),
                height: 80,
              ),
              body: Align(
                alignment: Alignment.bottomCenter,
                child: SizedBox(
                  height: 140,
                  child: TaskRow(
                    task: TaskRef(
                      id: 't',
                      notePath: 'notes/t.typ',
                      text: 'Bottom task',
                    ),
                    onOpenPath: (_) {},
                    onSetField: (_, _, _) async {},
                  ),
                ),
              ),
            ),
          ),
        );
        await openTaskField(tester, 't', field);
        await tester.pumpAndSettle();
        final popup = find
            .ancestor(
              of: find.text(
                field == 'priority'
                    ? 'Urgent'
                    : field == 'repeat'
                    ? 'Daily'
                    : 'None',
              ),
              matching: find.byType(Material),
            )
            .first;
        final rect = tester.getRect(popup);
        expect(
          rect.bottom,
          lessThanOrEqualTo(
            tester.getTopLeft(find.byKey(const Key('bottom-bar'))).dy,
          ),
        );
        expect(
          rect.bottom,
          lessThanOrEqualTo(
            tester.getTopLeft(find.byKey(const Key('task-chip-t-fields'))).dy,
          ),
        );
        expect(
          rect.height,
          closeTo(
            field == 'priority'
                ? 192
                : field == 'repeat'
                ? 240
                : 104,
            1,
          ),
        );
        if (field == 'due' || field == 'scheduled') {
          tester.view.viewInsets = const FakeViewPadding(bottom: 350);
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const Key('task-date-input')),
            'tomorrow',
          );
          await tester.pumpAndSettle();
          expect(tester.getRect(popup).bottom, lessThanOrEqualTo(550));
          expect(
            find.text(
              DateTime.now()
                  .add(const Duration(days: 1))
                  .toIso8601String()
                  .split('T')
                  .first,
            ),
            findsOneWidget,
          );
          await tester.enterText(
            find.byKey(const Key('task-date-input')),
            'tomorrow 13:30',
          );
          await tester.pumpAndSettle();
          expect(find.text('13:30'), findsOneWidget);
          expect(
            tester.getRect(popup).bottom,
            closeTo(
              tester
                  .getRect(
                    find
                        .ancestor(
                          of: find.text('None'),
                          matching: find.byType(ListTile),
                        )
                        .first,
                  )
                  .bottom,
              1,
            ),
          );
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final surface in [
    'Today',
    'Overdue',
    'Tasks',
    'Journal',
    'Calendar',
    'Search',
    'Saved query',
  ]) {
    testWidgets('$surface renders TaskRow and forwards status and fields', (
      tester,
    ) async {
      final day = DateTime.now().toIso8601String().split('T').first;
      final task = TaskRef(
        id: 't',
        notePath:
            'daily/${day.substring(0, 4)}/${day.substring(5, 7)}/$day.typ',
        text: 'Surface task',
        due: surface == 'Overdue' ? '2000-01-01' : day,
      );
      final index = VaultIndex(
        notesByPath: {
          task.notePath: NoteRef(
            id: 'daily',
            path: task.notePath,
            title: day,
            kind: 'daily',
            date: day,
            outgoingLinks: const [],
          ),
        },
        backlinksByTarget: {},
        tasks: [task],
      );
      String? changed;
      Future<void> status(TaskRef t, String value) async {
        expect(t.id, 't');
        changed = value;
      }

      Future<void> field(TaskRef t, String name, String value) async {
        expect(t.id, 't');
        changed = '$name:$value';
      }

      Widget content;
      switch (surface) {
        case 'Today':
        case 'Overdue':
          content = TodayPage(
            tasks: [task],
            recent: const [],
            editor: const SizedBox(),
            notes: index.notesByPath,
            onOpenPath: (_) {},
            onSetStatus: status,
            onSetField: field,
          );
        case 'Tasks':
          content = LibraryView(
            initialTab: Surface.libraryTasks,
            index: index,
            calendar: index.calendar,
            dayMarks: index.calendarDayMarks,
            progressByPath: const {},
            onOpenPath: (_) {},
            onOpenDay: (_) {},
            onSetTaskStatus: status,
            onSetTaskField: field,
            onSetReadStatus: (_, _) async {},
            onSetRelevance: (_, _) async {},
            onCreateNote: (_) {},
            onCreateEntity: () {},
            onImportMarkdownArticles: () async {},
            onReadPath: (_) {},
            onDeleteArticle: (_) async {},
          );
        case 'Calendar':
          content = CalendarTab(
            index: index,
            calendar: index.calendar,
            dayMarks: index.calendarDayMarks,
            onOpenPath: (_) {},
            onOpenDay: (_) {},
            onSetStatus: status,
            onSetField: field,
          );
        case 'Journal':
          final vault = Vault.withStorage(
            _JournalStorage('#tylog.task(id: "t", text: "Surface task")'),
          );
          content = CustomScrollView(
            slivers: [
              JournalFeed(
                vault: vault,
                index: index,
                onOpenPath: (_) {},
                onSetStatus: status,
                onSetField: field,
              ),
            ],
          );
        default:
          content = KnowledgeScreen(
            index: index,
            problems: const [],
            onOpenNote: (_) {},
            onSetTaskStatus: status,
            onSetTaskField: field,
            savedSearches: surface == 'Saved query'
                ? const [SavedSearch(name: 'My tasks', query: 'Surface')]
                : const [],
            search: (_, _, _) async => [
              PkmsSearchResult(
                id: 't',
                path: task.notePath,
                title: task.text,
                kind: 'task',
                tags: const [],
                score: 1,
              ),
            ],
          );
      }
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: content)));
      if (surface == 'Journal') {
        // The day opens in place with its arrow.
        await tester.tap(find.byIcon(Icons.expand_more));
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      await tester.pumpAndSettle();
      if (surface == 'Today' || surface == 'Overdue') {
        await openDock(tester, 'agenda');
        if (surface == 'Overdue') {
          await tester.tap(find.text('Overdue · 1'));
          await tester.pumpAndSettle();
        }
      }
      if (surface == 'Saved query') {
        await tester.tap(find.text('My tasks'));
        await tester.pumpAndSettle();
      }
      if (surface == 'Calendar') {
        await tester.scrollUntilVisible(
          find.byType(TaskRow),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
      }
      expect(find.byType(TaskRow), findsOneWidget);
      await tester.ensureVisible(find.byTooltip('Task status'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Task status'));
      expect(changed, 'done');
      await tester.longPress(find.byTooltip('Task status'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(boardColumnLabel('doing')));
      await tester.pumpAndSettle();
      expect(changed, 'doing');
      if (surface == 'Journal') {
        // Compact journal row: no empty field chips.
        expect(find.byKey(const Key('task-chip-t-priority')), findsNothing);
        expect(tester.takeException(), isNull);
        return;
      }
      // Unset fields show no icon (N-012); the row's menu sets them.
      expect(find.byKey(const Key('task-chip-t-priority')), findsNothing);
      await tester.ensureVisible(find.byKey(const Key('task-chip-t-fields')));
      await openTaskField(tester, 't', 'priority');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Urgent'));
      await tester.pumpAndSettle();
      expect(changed, 'priority:urgent');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}

class _JournalStorage implements VaultStorage {
  @override
  Object get syncIdentity => this;

  _JournalStorage(this.source);
  final String source;
  @override
  Future<String> readText(String path) async => source;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Opens [field]'s popup: its chip when set, else through the strip's
/// "more" chip (unset fields show no icon, persona night N-012).
Future<void> openTaskField(WidgetTester tester, String id, String field) async {
  final chip = find.byKey(Key('task-chip-$id-$field'));
  if (chip.evaluate().isNotEmpty) {
    await tester.tap(chip);
    return;
  }
  await tester.tap(find.byKey(Key('task-chip-$id-fields')));
  await tester.pumpAndSettle();
  await tester.tap(
    find.text(
      const {
        'due': 'Due date',
        'scheduled': 'Scheduled',
        'priority': 'Priority',
        'repeat': 'Repeat',
      }[field]!,
    ),
  );
}
