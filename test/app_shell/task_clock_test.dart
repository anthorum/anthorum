import 'dart:async';
// ignore_for_file: depend_on_referenced_packages

import 'package:material_ui/material_ui.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:anthorum_core/anthorum_core.dart' show boardColumnLabel;
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/main.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/scanner.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/task_clock.dart';
import 'package:anthorum/widgets/task_row.dart';
import '../support/notifications.dart';
import 'support/home.dart';

void main() {
  FlutterLocalNotificationsPlatform.instance = NoNotifications();

  testWidgets('Tasks shows indexing during a gated refresh', (tester) async {
    final storage = GatedScanStorage();
    await tester.runAsync(() => Vault.withStorage(storage).ensureCreated());
    await storage.writeText('notes/a.typ', 'Existing note');
    final (_, home) = await mountTaskTimers(tester, existing: storage);
    home.workspace.index = null;
    final release = Completer<void>();
    storage.listGate = release.future;
    storage.gateNextList = true;
    final Future<void> refresh = home.workspace.refreshIndex(always: true);
    home.workspace.notifyListeners();
    await tester.pump();
    try {
      expect(home.workspace.rebuilding, isFalse);
      expect(find.text('Indexing…'), findsOneWidget);
      expect(find.text('No matching tasks'), findsNothing);
    } finally {
      release.complete();
      await tester.pumpAndSettle();
      await refresh;
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets(
    'Doing in the editor stops a running task in another vault note',
    (tester) async {
      final (storage, home) = await mountTaskTimers(tester);
      await storage.writeText(
        'notes/b.typ',
        applyTaskStatus(
          await storage.readText('notes/b.typ'),
          'b',
          'doing',
          DateTime.now().toUtc(),
        ),
      );
      home.workspace.index = await tester.runAsync(
        () => scanVaultStorage(storage),
      );
      home.workspace.notifyListeners();
      await tester.pumpAndSettle();
      unawaited(
        home.richController.setTaskStatus(
              home.richController.document.blocks.first.id,
              'doing',
            )
            as Future<void>,
      );
      await tester.pumpAndSettle();
      final a = home.richController.document.toSource() as String;
      final b = await storage.readText('notes/b.typ');
      expect(taskField(a, 'status'), 'doing');
      expect(taskClocked(a, 'a').single.isRunning, isTrue);
      expect(taskField(b, 'status'), 'todo');
      expect(taskClocked(b, 'b').single.isRunning, isFalse);
      expect(b, contains('other: "Кириллица"'));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'list checkbox uses repeat completion and stops the Doing clock',
    (tester) async {
      final (storage, home) = await mountTaskTimers(
        tester,
        clocked: [ClockEntry(start: DateTime.now().toUtc().toIso8601String())],
      );
      final row = find
          .ancestor(of: find.text('Task a'), matching: find.byType(ListTile))
          .first;
      await tester.tap(
        find.descendant(of: row, matching: find.byTooltip('Task status')),
      );
      await tester.pumpAndSettle();
      final source = await storage.readText('notes/a.typ');
      expect(taskField(source, 'status'), 'todo');
      expect(taskClocked(source, 'a').single.isRunning, isFalse);
      expect(
        source,
        matches(RegExp(r'completed: \("2026-10-01T09:00:00Z",\s*"[^"]+",\)')),
      );
      expect(home.richController.document.toSource(), source);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'task clock start writes an open UTC session and shows the floating pill',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final (storage, home) = await mountTaskTimers(tester);
      home.workspace.edit('${home.workspace.source}Unsaved Кириллица\n');
      await tester.pumpAndSettle();
      await _tapTaskTimer(tester, 'a', 'Start timer');
      final source = await storage.readText('notes/a.typ');
      final entry = taskClocked(source, 'a').single;
      expect(entry.isRunning, isTrue);
      expect(entry.start, matches(r'^\d{4}-\d{2}-\d{2}T.*Z$'));
      expect(source, contains('Unsaved Кириллица'));
      expect(
        source,
        contains(
          'recurrence: "RRULE:FREQ=WEEKLY;COUNT=1", completed: ("2026-10-01T09:00:00Z",)',
        ),
      );
      expect(source, contains('other: "Кириллица"'));
      expect(find.byKey(const ValueKey('task-clock-pill')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'task clock stop closes the session and the row shows its total',
    (tester) async {
      final (storage, _) = await mountTaskTimers(
        tester,
        clocked: [
          ClockEntry(
            start: DateTime.now()
                .toUtc()
                .subtract(const Duration(minutes: 80))
                .toIso8601String(),
          ),
        ],
        wide: true,
      );
      await _tapTaskTimer(tester, 'a', 'Stop timer');
      final entry = taskClocked(
        await storage.readText('notes/a.typ'),
        'a',
      ).single;
      expect(entry.end, endsWith('Z'));
      expect(find.byKey(const ValueKey('task-clock-pill')), findsNothing);
      // A slow machine may need a second or more for the tap.
      expect(find.textContaining(RegExp(r'^1:20:\d\d$')), findsOneWidget);
      expect(
        taskField(await storage.readText('notes/a.typ'), 'status'),
        'todo',
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'task clock starting B closes only the newest legacy A at the same instant',
    (tester) async {
      final now = DateTime.now().toUtc();
      final recent = now.subtract(const Duration(minutes: 2)).toIso8601String();
      final old = now.subtract(const Duration(minutes: 10)).toIso8601String();
      final (storage, _) = await mountTaskTimers(
        tester,
        clocked: [
          ClockEntry(start: recent),
          ClockEntry(start: old),
        ],
      );
      await _tapTaskTimer(tester, 'b', 'Start timer');
      final a = taskClocked(await storage.readText('notes/a.typ'), 'a');
      final b = taskClocked(await storage.readText('notes/b.typ'), 'b').single;
      expect(a.first.end, isNotNull);
      expect(
        taskField(await storage.readText('notes/a.typ'), 'status'),
        'todo',
      );
      expect(a.last, ClockEntry(start: old));
      expect(b.isRunning, isTrue);
      final pill = find.byKey(const ValueKey('task-clock-pill'));
      expect(
        find.descendant(of: pill, matching: find.text('Task b')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'task clock starting C closes the most recent task across the vault',
    (tester) async {
      final now = DateTime.now().toUtc();
      final (storage, home) = await mountTaskTimers(
        tester,
        clocked: [
          ClockEntry(
            start: now.subtract(const Duration(minutes: 10)).toIso8601String(),
          ),
        ],
      );
      final a = await storage.readText('notes/a.typ');
      final b = startTaskClock(
        await storage.readText('notes/b.typ'),
        'b',
        now.subtract(const Duration(minutes: 2)).toIso8601String(),
      );
      await storage.writeText('notes/b.typ', b);
      home.workspace.index = await tester.runAsync(
        () => scanVaultStorage(storage),
      );
      home.workspace.notifyListeners();
      await tester.pumpAndSettle();
      await _tapTaskTimer(tester, 'c', 'Start timer');
      expect(await storage.readText('notes/a.typ'), isNot(a));
      final closed = taskClocked(
        await storage.readText('notes/b.typ'),
        'b',
      ).single;
      expect(
        taskClocked(
          await storage.readText('notes/c.typ'),
          'c',
        ).single.isRunning,
        isTrue,
      );
      expect(closed.end, isNotNull);
      final pill = find.byKey(const ValueKey('task-clock-pill'));
      expect(
        find.descendant(of: pill, matching: find.text('Task c')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'task clock switch in the same note preserves calls and refreshes both rows',
    (tester) async {
      final (storage, home) = await mountTaskTimers(
        tester,
        clocked: [
          ClockEntry(
            start: DateTime.now()
                .toUtc()
                .subtract(const Duration(minutes: 2))
                .toIso8601String(),
          ),
        ],
      );
      final before =
          '${await storage.readText('notes/a.typ')}${await storage.readText('notes/b.typ')}';
      await storage.writeText('notes/a.typ', before);
      await storage.delete('notes/b.typ');
      home.workspace.replaceNote('notes/a.typ', before);
      home.sourceController.text = before;
      home.richController.loadSource(before);
      home.workspace.index = await tester.runAsync(
        () => scanVaultStorage(storage),
      );
      home.workspace.notifyListeners();
      await tester.pumpAndSettle();
      await _tapTaskTimer(tester, 'b', 'Start timer');
      final source = await storage.readText('notes/a.typ');
      final b = taskClocked(source, 'b').single;
      expect(
        source,
        applyTaskStatus(before, 'b', 'doing', DateTime.parse(b.start)),
      );
      expect(taskClocked(source, 'a').single.end, b.start);
      final rows = tester.widgetList<TaskRow>(find.byType(TaskRow));
      expect(
        rows.where((w) => w.task.id == 'a').single.task.runningClock,
        isNull,
      );
      expect(rows.where((w) => w.task.id == 'b').single.task.runningClock, b);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('task clock rebuild from persisted index restores the pill', (
    tester,
  ) async {
    final (storage, _) = await mountTaskTimers(tester);
    await _tapTaskTimer(tester, 'a', 'Start timer');
    final entry = taskClocked(
      await storage.readText('notes/a.typ'),
      'a',
    ).single;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await mountTaskTimers(tester, existing: storage);
    expect(find.byKey(const ValueKey('task-clock-pill')), findsOneWidget);
    expect(
      taskClocked(await storage.readText('notes/a.typ'), 'a').single,
      entry,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'task clock misfire stop removes the session and Undo restores it without losing edits',
    (tester) async {
      final (storage, home) = await mountTaskTimers(tester);
      await _tapTaskTimer(tester, 'a', 'Start timer');
      await _tapTaskTimer(tester, 'a', 'Stop timer');
      expect(taskClocked(await storage.readText('notes/a.typ'), 'a'), isEmpty);
      expect(find.text('Short timer session removed'), findsOneWidget);
      home.workspace.edit('${home.workspace.source}Later edit\n');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      final source = await storage.readText('notes/a.typ');
      expect(taskClocked(source, 'a').single.isRunning, isFalse);
      expect(source, contains('Later edit'));
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final choice in ['Stop and keep', 'Discard']) {
    testWidgets('task clock runaway stop asks once: $choice', (tester) async {
      final (storage, _) = await mountTaskTimers(
        tester,
        clocked: [
          ClockEntry(
            start: DateTime.now()
                .toUtc()
                .subtract(const Duration(hours: 25))
                .toIso8601String(),
          ),
        ],
      );
      await _tapTaskTimer(tester, 'a', 'Stop timer');
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.textContaining('This timer ran for 25h'), findsOneWidget);
      expect(
        taskClocked(
          await storage.readText('notes/a.typ'),
          'a',
        ).single.isRunning,
        isTrue,
      );
      await tester.tap(find.text(choice));
      await tester.pumpAndSettle();
      final entries = taskClocked(await storage.readText('notes/a.typ'), 'a');
      if (choice == 'Discard') {
        expect(entries, isEmpty);
      } else {
        expect(entries.single.isRunning, isFalse);
        expect(entries.single.isCountable, isFalse);
      }
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byKey(const ValueKey('task-clock-pill')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'task clock ticker only rebuilds its widget and pauses in the background',
    (tester) async {
      var parentBuilds = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              parentBuilds++;
              return Scaffold(
                body: TaskClock(
                  task: TaskRef(
                    id: 'a',
                    notePath: 'a.typ',
                    text: 'Task a',
                    clocked: [
                      ClockEntry(
                        start: DateTime.now().toUtc().toIso8601String(),
                      ),
                    ],
                  ),
                  onOpen: () {},
                ),
              );
            },
          ),
        ),
      );
      Text timeWidget() => tester
          .widgetList<Text>(
            find.descendant(
              of: find.byType(TaskClock),
              matching: find.byType(Text),
            ),
          )
          .last;
      final firstTime = timeWidget();
      final builds = parentBuilds;
      await tester.pump(const Duration(seconds: 2));
      expect(parentBuilds, builds);
      expect(identical(timeWidget(), firstTime), isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      final pausedTime = timeWidget();
      await tester.pump(const Duration(seconds: 5));
      expect(timeWidget(), same(pausedTime));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(identical(timeWidget(), pausedTime), isFalse);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test(
    'task clock formats minutes and hours without adding running time to totals',
    () {
      expect(timerTime(const Duration(seconds: -1)), '00:00');
      expect(timerTime(const Duration(seconds: 3599)), '59:59');
      expect(timerTime(const Duration(seconds: 3601)), '1:00:01');
      expect(trackedTime(const Duration(seconds: 30)), '30s');
      expect(trackedTime(const Duration(minutes: 12)), '12m');
      expect(trackedTime(const Duration(minutes: 80)), '1h 20m');
    },
  );

  testWidgets('task clock pill title opens the source note', (tester) async {
    final (_, home) = await mountTaskTimers(
      tester,
      clocked: [ClockEntry(start: DateTime.now().toUtc().toIso8601String())],
    );
    home.workspace.replaceNote(
      'notes/b.typ',
      '#tylog.task(id: "b", text: "Task b")',
    );
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    final pill = find.byKey(const ValueKey('task-clock-pill'));
    await tester.tap(find.descendant(of: pill, matching: find.text('Task a')));
    await tester.pumpAndSettle();
    expect(home.workspace.note, 'notes/a.typ');
    await tester.pumpWidget(const SizedBox());
  });

  test('humanDate formats the day and hides the current year', () {
    expect(
      humanDate(DateTime(2026, 7, 6), now: DateTime(2026, 7, 13)),
      'Mon, July 6',
    );
    expect(
      humanDate(DateTime(2025, 12, 31), now: DateTime(2026, 7, 13)),
      'Wed, December 31, 2025',
    );
  });
}

Future<void> _tapTaskTimer(
  WidgetTester tester,
  String id,
  String tooltip,
) async {
  await tester.pumpAndSettle();
  if (tooltip == 'Stop timer') {
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('task-clock-pill')),
        matching: find.byTooltip('Stop timer'),
      ),
    );
  } else {
    if (find.text('Task $id').evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        find.text('Task $id'),
        80,
        scrollable: find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
    }
    final row = find.ancestor(
      of: find.text('Task $id').first,
      matching: find.byType(TaskRow),
    );
    await tester.ensureVisible(
      find.descendant(of: row, matching: find.byTooltip('Task status')),
    );
    await tester.pumpAndSettle();
    await tester.longPress(
      find.descendant(of: row, matching: find.byTooltip('Task status')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(boardColumnLabel('doing')));
  }
  await tester.pumpAndSettle();
}
