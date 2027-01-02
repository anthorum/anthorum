import 'scanner.dart';
import 'values.dart' show typstLineString;

/// A repeating task as a habit: every day it was done, from its `completed`
/// list. Nothing else is stored, so a tick anywhere in the app counts.
class Habit {
  const Habit({
    required this.id,
    required this.text,
    required this.recurrence,
    required this.days,
  });

  final String id, text, recurrence;

  /// Calendar days in this device's time, as UTC midnights.
  final Set<DateTime> days;
}

/// The calendar day of [time] where this device is, as a UTC midnight: day
/// steps on it are never 23 or 25 hours long.
DateTime habitDay(DateTime time) {
  final local = time.toLocal();
  return DateTime.utc(local.year, local.month, local.day);
}

/// The day a `completed` entry stands for. A bare date is that date anywhere.
DateTime? completedDay(String entry) {
  final time = DateTime.tryParse(entry.trim());
  if (time == null) return null;
  return entry.trim().length == 10
      ? DateTime.utc(time.year, time.month, time.day)
      : habitDay(time);
}

/// The habit of one `anthorum.task(...)` call, or null when the task does not
/// repeat, is cancelled, or has no id or text.
Habit? habitOf(String callSource) {
  final id = taskField(callSource, 'id');
  final text = taskField(callSource, 'text');
  final recurrence = taskField(callSource, 'recurrence') ?? '';
  if (id == null ||
      text == null ||
      recurrence.isEmpty ||
      taskField(callSource, 'status') == 'cancelled') {
    return null;
  }
  return Habit(
    id: id,
    text: text,
    recurrence: recurrence,
    days: {for (final entry in taskCompleted(callSource)) ?completedDay(entry)},
  );
}

/// The habits of a note, in the order they are written.
List<Habit> habitsIn(String source) => [
  for (final call in locateTypstCalls(source, names: const {'tylog.task'}))
    ?habitOf(call.source),
];

/// The task calls of [source] by the id of the task.
Map<String?, String> taskCallsIn(String source) => {
  for (final call in locateTypstCalls(source, names: const {'tylog.task'}))
    taskField(call.source, 'id'): call.source,
};

/// [text] with its tasks as they are in [calls], or just the one with the id
/// [only]. What is around a call stays, as the `- ` of a list.
String withTaskCalls(String text, Map<String?, String> calls, {String? only}) {
  var out = text;
  for (final MapEntry(key: id, value: call) in taskCallsIn(text).entries) {
    if (only != null && id != only) continue;
    out = out.replaceFirst(call, calls[id] ?? call);
  }
  return out;
}

/// Ticks or unticks habit [id] on [day] (a UTC midnight). Unticking takes every
/// completion of that day out. Today is ticked as the task's own box does; an
/// earlier day is stored as its noon, so it stays that day in most time zones.
String toggleHabitDay(String source, String id, DateTime day, DateTime now) {
  final call = locateTypstCalls(
    source,
    names: const {'tylog.task'},
  ).firstWhere((call) => taskField(call.source, 'id') == id);
  final entries = taskCompleted(call.source);
  final kept = [
    for (final entry in entries)
      if (completedDay(entry) != day) entry,
  ];
  if (kept.length < entries.length) return setTaskCompleted(source, id, kept);
  final today = habitDay(now);
  if (day.isAfter(today)) return source;
  if (day == today) return applyTaskStatus(source, id, 'done', now);
  final noon = DateTime(day.year, day.month, day.day, 12);
  return setTaskCompleted(source, id, [
    ...entries,
    noon.toUtc().toIso8601String(),
  ]);
}

const _byDay = {'MO': 1, 'TU': 2, 'WE': 3, 'TH': 4, 'FR': 5, 'SA': 6, 'SU': 7};

/// Weekdays (1 = Monday) [recurrence] asks for, or null when a missed day
/// can't be told from the rule (every two days, once a week or month).
Set<int>? _scheduledDays(String recurrence) {
  final parts = {
    for (final part in recurrence.replaceFirst('RRULE:', '').split(';'))
      if (part.split('=') case [final key, final value]) key: value,
  };
  if ((parts['INTERVAL'] ?? '1') != '1') return null;
  final named = parts['BYDAY']?.split(',').map((d) => _byDay[d]).toList();
  if (named != null && named.contains(null)) return null;
  return switch (parts['FREQ']) {
    'DAILY' => named?.nonNulls.toSet() ?? _byDay.values.toSet(),
    'WEEKLY' => named?.nonNulls.toSet(),
    _ => null,
  };
}

/// Scheduled days done in a row up to [today]. Today still open breaks
/// nothing; days the rule leaves out are passed over. Null when the rule has
/// no fixed days.
int? habitStreak(Habit habit, DateTime today) {
  final scheduled = _scheduledDays(habit.recurrence);
  if (scheduled == null || scheduled.isEmpty) return null;
  var streak = 0;
  var left = habit.days.length;
  for (var day = today; left > 0; day = day.subtract(const Duration(days: 1))) {
    if (habit.days.contains(day)) {
      left--;
      if (scheduled.contains(day.weekday)) streak++;
    } else if (day != today && scheduled.contains(day.weekday)) {
      break;
    }
  }
  return streak;
}

/// Weeks a year chart shows, the current one last.
const habitWeeks = 53;

/// The Monday a year chart ending on [today] starts with.
DateTime habitYearStart(DateTime today) =>
    today.subtract(Duration(days: today.weekday - 1 + 7 * (habitWeeks - 1)));

/// `12 days in a row · 214 in the last year`.
String habitSummary(Habit habit, DateTime today) {
  final start = habitYearStart(today);
  final count = habit.days
      .where((d) => !d.isBefore(start) && !d.isAfter(today))
      .length;
  final streak = habitStreak(habit, today) ?? 0;
  final total = '$count ${count == 1 ? 'day' : 'days'} in the last year';
  return streak < 2 ? total : '$streak days in a row · $count in the last year';
}

final habitsFence = RegExp(
  r'^```habits[ \t]*\r?\n(?:[ \t]*\r?\n)*```[ \t]*$',
  multiLine: true,
);

/// [source] with each empty ```habits fence drawn as year charts of the note's
/// habits, for the preview and the PDF. The stored note keeps its text.
String withHabitCharts(String source, {DateTime? today}) {
  if (!habitsFence.hasMatch(source)) return source;
  final day = habitDay(today ?? DateTime.now());
  final habits = habitsIn(source);
  if (habits.isEmpty) return source;
  final drawn = habits.map((h) => _habitTypst(h, day)).join('\n');
  return source.replaceAllMapped(habitsFence, (_) => drawn);
}

String _habitTypst(Habit habit, DateTime today) {
  final start = habitYearStart(today);
  final marks = StringBuffer();
  for (
    var day = start;
    !day.isAfter(today);
    day = day.add(const Duration(days: 1))
  ) {
    marks.write(habit.days.contains(day) ? '1' : '0');
  }
  return '#block(width: 100%, breakable: false, above: 1em, below: 1em, {\n'
      '  strong(${typstLineString(habit.text)})\n'
      '  h(1fr)\n'
      '  text(size: 0.8em, ${typstLineString(habitSummary(habit, today))})\n'
      '  layout(size => {\n'
      '    let step = calc.min(size.width / $habitWeeks, 12pt)\n'
      '    block(width: 100%, height: 7 * step, above: 0.5em, {\n'
      '      for (i, mark) in "$marks".clusters().enumerate() {\n'
      '        place(dx: calc.quo(i, 7) * step, dy: calc.rem(i, 7) * step, '
      'rect(width: step * 0.82, height: step * 0.82, radius: step * 0.15, stroke: none, '
      'fill: if mark == "1" { rgb("#2f7d5b") } else { luma(225) }))\n'
      '      }\n'
      '    })\n'
      '  })\n'
      '})\n';
}
