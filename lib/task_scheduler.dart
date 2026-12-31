import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:rrule/rrule.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import 'package:anthorum_core/models.dart';
import 'sync_notices.dart';

/// The next time [task] reminds after [now]. A repeat keeps its hour on the
/// clock of [zone] (this device's own without one) through summer and winter.
/// A time written without an offset counts in the task's own `timezone`.
DateTime? nextTaskReminder(TaskRef task, DateTime now, {tz.Location? zone}) {
  final written = tryParseRealDate(task.remind ?? task.due);
  if (written == null || task.status == 'done' || task.status == 'cancelled') {
    return null;
  }
  // A name the database does not know leaves the time on this device's clock.
  final own = written.isUtc
      ? null
      : tz.timeZoneDatabase.locations[task.timezone];
  final initial = own == null
      ? written
      : tz.TZDateTime(
          own,
          written.year,
          written.month,
          written.day,
          written.hour,
          written.minute,
          written.second,
        );
  zone = own ?? zone;
  if (task.recurrence == null || task.recurrence!.isEmpty) {
    return initial.isAfter(now) ? initial : null;
  }
  try {
    final rule = RecurrenceRule.fromString(task.recurrence!);
    // The rrule package takes wall clock times marked as UTC.
    DateTime wall(DateTime time) =>
        (zone == null ? time.toLocal() : tz.TZDateTime.from(time, zone))
            .copyWith(isUtc: true);
    final next = rule
        .getInstances(start: wall(initial), after: wall(now))
        .firstOrNull;
    if (next == null || zone == null) return next?.copyWith(isUtc: false);
    return tz.TZDateTime(
      zone,
      next.year,
      next.month,
      next.day,
      next.hour,
      next.minute,
      next.second,
    );
  } catch (error) {
    debugPrint('Invalid recurrence for task ${task.id}: $error');
    return null;
  }
}

/// Checks each task's non-empty `recurrence` field for a valid RRULE.
///
/// This mirrors the `PkmsProblem` construction pattern used by
/// `validatePkmsStorage` in `anthorum_core`, but lives in the app layer: the
/// `rrule` package that can parse/validate recurrence strings is an app
/// dependency only, and `anthorum_core` must not gain a new dependency just for
/// this check.
List<PkmsProblem> validateTaskRecurrences(Iterable<TaskRef> tasks) {
  final problems = <PkmsProblem>[];
  for (final task in tasks) {
    final recurrence = task.recurrence;
    if (recurrence == null || recurrence.isEmpty) continue;
    try {
      RecurrenceRule.fromString(recurrence);
    } catch (_) {
      problems.add(
        PkmsProblem(
          code: 'invalid-recurrence',
          severity: PkmsSeverity.warning,
          subject: task.notePath,
          message: 'Task "${task.id}" has an unparseable recurrence rule',
          fix:
              'Fix the recurrence field of task "${task.id}" so it is a valid RRULE.',
        ),
      );
    }
  }
  return problems;
}

/// Deterministic 31-bit positive notification id for [id].
///
/// Dart's `String.hashCode` is explicitly *not* guaranteed to be stable
/// across runs/isolates/platforms, so using it for a notification id (which
/// must stay the same across app restarts so reconciling replaces rather
/// than duplicates a pending notification) risks silent collisions and
/// orphaned notifications. FNV-1a is a small, well-known, stable hash.
int stableTaskNotificationId(String id) {
  var hash = 0x811c9dc5;
  for (final unit in id.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return hash & 0x7fffffff;
}

class TaskScheduler {
  final plugin = FlutterLocalNotificationsPlugin();

  /// True once the notifications plugin initialized on this platform.
  ///
  /// Windows has no initialization settings here, so the plugin stays
  /// uninitialized there and every call on it would throw
  /// "Flutter Local Notifications must be initialized before use" (AU.11).
  /// Until this is true, [reconcile] and [requestPermission] do nothing.
  bool get ready => _ready;
  bool _ready = false;

  /// Platforms that have initialization settings in [initialize].
  static bool get platformSupported =>
      !kIsWeb && (Platform.isAndroid || Platform.isMacOS || Platform.isLinux);

  /// Windows initializes the plugin for sync notices ([SyncNotices]) only:
  /// task reminders there still wait for a device check of scheduled toasts.
  static bool get _initializes => platformSupported || Platform.isWindows;

  Future<void> initialize(void Function(String path) onOpen) async {
    if (kIsWeb || !_initializes) return;
    tz_data.initializeTimeZones();
    try {
      final local = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(local.identifier));
    } catch (_) {
      // UTC remains a safe fallback when the OS timezone is unavailable.
    }
    final starting = plugin
        .initialize(
          settings: const InitializationSettings(
            android: AndroidInitializationSettings(
              '@drawable/ic_stat_anthorum',
            ),
            macOS: DarwinInitializationSettings(),
            linux: LinuxInitializationSettings(defaultActionName: 'Open'),
            windows: WindowsInitializationSettings(
              appName: 'Anthorum',
              appUserModelId: 'Anthorum.Anthorum.Desktop',
              guid: '8bdd8938-8cb6-4283-8939-ceb19c8220a3',
            ),
          ),
          onDidReceiveNotificationResponse: (response) {
            final path = response.payload;
            if (path != null && path.isNotEmpty) onOpen(path);
          },
        )
        .then((ok) {
          _ready = ok ?? false;
          if (_ready) SyncNotices.instance.plugin = plugin;
          // Reminders stay off on Windows (see [_initializes]).
          if (Platform.isWindows) _ready = false;
        });
    // On its first start a Mac asks whether Anthorum may notify, and the plugin
    // answers only when the person does. The app opens without waiting for that.
    await starting.timeout(const Duration(seconds: 2), onTimeout: () {});
  }

  /// True when Anthorum may notify on this device.
  Future<bool> requestPermission() async {
    if (!_ready) return false;
    bool? allowed = true;
    if (Platform.isAndroid) {
      allowed = await plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission();
    } else if (Platform.isMacOS) {
      allowed = await plugin
          .resolvePlatformSpecificImplementation<
            MacOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, badge: false, sound: true);
    }
    return allowed ?? false;
  }

  /// Task reminders work here: on Linux the plugin can't schedule one.
  static bool get canRemind => platformSupported && !Platform.isLinux;

  /// Asks for the permission, plans the reminders of [tasks] and says in words
  /// what came of it.
  Future<String> enableReminders(Iterable<TaskRef> tasks) async {
    if (!canRemind) return remindersText(supported: false, allowed: false);
    final allowed = await requestPermission();
    if (allowed) await reconcile(tasks);
    return remindersText(supported: true, allowed: allowed);
  }

  @visibleForTesting
  static String remindersText({
    required bool supported,
    required bool allowed,
  }) => !supported
      ? 'Task reminders work on Android and on the Mac, not on this device.'
      : allowed
      ? 'Task reminders enabled'
      : 'Anthorum may not show notifications. Allow them in the settings of '
            'this device, then tap Task reminders again.';

  /// Takes back this app's planned reminders, and the shown ones whose task is
  /// done or gone. A shown reminder of an open task stays until it is read, and
  /// notices of the sync are not this class's to take away.
  @visibleForTesting
  Future<void> takeBack(Iterable<TaskRef> tasks) async {
    for (final request in await plugin.pendingNotificationRequests()) {
      await plugin.cancel(id: request.id);
    }
    final open = {
      for (final task in tasks)
        if (task.status != 'done' && task.status != 'cancelled')
          stableTaskNotificationId(task.id),
    };
    for (final shown in await plugin.getActiveNotifications()) {
      final id = shown.id;
      if (id != null && !open.contains(id) && !SyncNotices.owns(id)) {
        await plugin.cancel(id: id);
      }
    }
  }

  Future<void> reconcile(Iterable<TaskRef> tasks) async {
    // On Linux the plugin can't schedule a reminder: it throws.
    if (!_ready || !canRemind) return;
    await takeBack(tasks);
    final now = DateTime.now();
    for (final task in tasks) {
      final next = nextTaskReminder(task, now);
      if (next == null) continue;
      await plugin.zonedSchedule(
        id: stableTaskNotificationId(task.id),
        title: task.project ?? 'Anthorum task',
        body: task.text,
        payload: task.notePath,
        scheduledDate: tz.TZDateTime.from(next, tz.local),
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'tylog_tasks',
            'Task reminders',
            channelDescription: 'Due and recurring Anthorum tasks',
          ),
          macOS: DarwinNotificationDetails(),
          linux: LinuxNotificationDetails(),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }
  }
}
