import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/controlled_editor.dart';

/// A Mac whose question "may Anthorum notify you?" is still open.
class _Unanswered implements FlutterLocalNotificationsPlugin {
  final answer = Completer<bool?>();

  @override
  Future<bool?> initialize({
    required InitializationSettings settings,
    DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
    DidReceiveBackgroundNotificationResponseCallback?
    onDidReceiveBackgroundNotificationResponse,
  }) => answer.future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Holds planned and shown notifications, and says which were taken away.
class _Held implements FlutterLocalNotificationsPlugin {
  _Held(this.planned, this.shown);
  final List<int> planned, shown;
  final cancelled = <int>[];

  @override
  Future<bool?> initialize({
    required InitializationSettings settings,
    DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
    DidReceiveBackgroundNotificationResponseCallback?
    onDidReceiveBackgroundNotificationResponse,
  }) async => true;

  @override
  Future<List<PendingNotificationRequest>>
  pendingNotificationRequests() async => [
    for (final id in planned) PendingNotificationRequest(id, '', '', ''),
  ];

  @override
  Future<List<ActiveNotification>> getActiveNotifications() async => [
    for (final id in shown) ActiveNotification(id: id),
  ];

  @override
  Future<void> cancel({required int id, String? tag}) async =>
      cancelled.add(id);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _HeldScheduler extends TaskScheduler {
  _HeldScheduler(this.held);
  final _Held held;
  @override
  FlutterLocalNotificationsPlugin get plugin => held;
}

class _AskingScheduler extends TaskScheduler {
  final asking = _Unanswered();

  @override
  FlutterLocalNotificationsPlugin get plugin => asking;
}

void main() {
  test('the app opens while the notification question is open', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final scheduler = _AskingScheduler();
    await scheduler.initialize((_) {}).timeout(const Duration(seconds: 10));
    expect(scheduler.ready, isFalse);

    scheduler.asking.answer.complete(true);
    await pumpEventQueue();
    expect(scheduler.ready, !Platform.isWindows);
  });

  test('reminders leave the notices of others alone', () async {
    TaskRef task(String id, String status) =>
        TaskRef(id: id, notePath: 'notes/a.typ', text: id, status: status);
    final open = stableTaskNotificationId('open');
    final done = stableTaskNotificationId('done');
    final held = _Held([1, 2], [open, done, 7300]);
    await _HeldScheduler(
      held,
    ).takeBack([task('open', 'todo'), task('done', 'done')]);
    expect(held.cancelled, [1, 2, done]);
  });

  test('task reminders handle one-off and recurring tasks', () {
    final now = DateTime.utc(2026, 7, 4, 8);
    const oneOff = TaskRef(
      id: 'one',
      notePath: 'notes/a.typ',
      text: 'One',
      remind: '2026-07-04T09:00:00Z',
    );
    const recurring = TaskRef(
      id: 'repeat',
      notePath: 'notes/a.typ',
      text: 'Repeat',
      remind: '2026-07-01T09:00:00Z',
      recurrence: 'RRULE:FREQ=DAILY',
    );
    expect(nextTaskReminder(oneOff, now), DateTime.utc(2026, 7, 4, 9));
    expect(
      nextTaskReminder(recurring, now)?.toUtc(),
      DateTime.utc(2026, 7, 4, 9),
    );
  });

  test('a repeating reminder keeps its hour when the clock changes', () {
    tz_data.initializeTimeZones();
    final lisbon = tz.getLocation('Europe/Lisbon');
    const task = TaskRef(
      id: 'daily',
      notePath: 'notes/a.typ',
      text: 'Daily',
      // 09:00 in Lisbon in summer.
      remind: '2026-10-01T08:00:00Z',
      recurrence: 'RRULE:FREQ=DAILY',
    );
    DateTime? after(DateTime now) =>
        nextTaskReminder(task, now, zone: lisbon)?.toUtc();
    expect(after(DateTime.utc(2026, 10, 24, 7)), DateTime.utc(2026, 10, 24, 8));
    // Winter time starts on 25 October 2026.
    expect(after(DateTime.utc(2026, 10, 26, 7)), DateTime.utc(2026, 10, 26, 9));
    expect(after(DateTime.utc(2026, 10, 26, 8)), DateTime.utc(2026, 10, 26, 9));
  });

  test('a time without an offset counts in the zone of the task', () {
    tz_data.initializeTimeZones();
    const task = TaskRef(
      id: 'tokyo',
      notePath: 'notes/a.typ',
      text: 'Tokyo',
      remind: '2026-07-04T09:00',
      timezone: 'Asia/Tokyo',
    );
    const daily = TaskRef(
      id: 'daily',
      notePath: 'notes/a.typ',
      text: 'Daily',
      due: '2026-07-01T09:00',
      timezone: 'Asia/Tokyo',
      recurrence: 'RRULE:FREQ=DAILY',
    );
    final now = DateTime.utc(2026, 7, 3);
    expect(
      nextTaskReminder(task, now)?.toUtc(),
      DateTime.utc(2026, 7, 4),
    );
    expect(nextTaskReminder(daily, now)?.toUtc(), DateTime.utc(2026, 7, 4));
  });

  test('a day that does not exist reminds of nothing', () {
    const task = TaskRef(
      id: 'wrong',
      notePath: 'notes/a.typ',
      text: 'Wrong',
      due: '2026-02-30',
    );
    expect(nextTaskReminder(task, DateTime.utc(2026)), isNull);
    expect(task.dueDate, isNull);
    expect(ganttDay(task.due), isNull);
    expect(planGanttMove(task, 1, const [task]), isEmpty);
  });

  test('unknown variables get a deterministic source-mode fix', () {
    expect(
      deterministicTypstFix('unknown variable: текст', '#текст'),
      contains('#tylog.tag("текст")'),
    );
  });

  test(
    'a malformed recurrence disables the reminder but is not fully silent',
    () {
      final now = DateTime.utc(2026, 7, 4, 8);
      const task = TaskRef(
        id: 'bad-rrule',
        notePath: 'notes/a.typ',
        text: 'Broken',
        remind: '2026-07-01T09:00:00Z',
        recurrence: 'not a valid rrule',
      );

      final messages = <String>[];
      final previous = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) messages.add(message);
      };
      addTearDown(() => debugPrint = previous);

      expect(nextTaskReminder(task, now), isNull);
      expect(
        messages,
        anyElement(
          allOf(contains('Invalid recurrence'), contains('bad-rrule')),
        ),
      );
    },
  );

  group('validateTaskRecurrences', () {
    test('flags a task with an unparseable recurrence', () {
      const task = TaskRef(
        id: 't1',
        notePath: 'notes/a.typ',
        text: 'Broken',
        recurrence: 'not a valid rrule',
      );

      final problems = validateTaskRecurrences([task]);

      expect(problems, hasLength(1));
      expect(problems.single.code, 'invalid-recurrence');
      expect(problems.single.severity, PkmsSeverity.warning);
      expect(problems.single.subject, 'notes/a.typ');
      expect(problems.single.message, contains('t1'));
    });

    test('does not flag a valid recurrence or an absent one', () {
      const withValid = TaskRef(
        id: 't2',
        notePath: 'notes/a.typ',
        text: 'Fine',
        recurrence: 'RRULE:FREQ=DAILY',
      );
      const withoutRecurrence = TaskRef(
        id: 't3',
        notePath: 'notes/a.typ',
        text: 'No recurrence',
      );

      expect(validateTaskRecurrences([withValid, withoutRecurrence]), isEmpty);
    });
  });

  group('stableTaskNotificationId', () {
    test('is stable across calls for the same id', () {
      expect(
        stableTaskNotificationId('task-1'),
        stableTaskNotificationId('task-1'),
      );
    });

    test('differs for different ids and stays a positive 31-bit int', () {
      final a = stableTaskNotificationId('task-1');
      final b = stableTaskNotificationId('task-2');
      expect(a, isNot(b));
      expect(a, greaterThanOrEqualTo(0));
      expect(a, lessThanOrEqualTo(0x7fffffff));
      expect(b, greaterThanOrEqualTo(0));
      expect(b, lessThanOrEqualTo(0x7fffffff));
    });
  });

  test(
    'an uninitialized scheduler skips reconcile instead of throwing (AU.11)',
    () async {
      // Windows has no notification settings, so the plugin is never
      // initialized there; every index scan used to log "Flutter Local
      // Notifications must be initialized before use".
      final scheduler = TaskScheduler();
      expect(scheduler.ready, isFalse);
      const task = TaskRef(
        id: 'due',
        notePath: 'notes/a.typ',
        text: 'Due',
        remind: '2999-01-01T09:00:00Z',
      );
      await scheduler.reconcile(const [task]);
      expect(await scheduler.requestPermission(), isFalse);
    },
  );

  test('reminders are only called enabled where they are', () async {
    if (!TaskScheduler.canRemind) {
      expect(
        await TaskScheduler().enableReminders(const []),
        contains('not on this device'),
      );
    }
    expect(
      TaskScheduler.remindersText(supported: true, allowed: false),
      contains('may not show notifications'),
    );
    expect(
      TaskScheduler.remindersText(supported: true, allowed: true),
      'Task reminders enabled',
    );
  });
}
