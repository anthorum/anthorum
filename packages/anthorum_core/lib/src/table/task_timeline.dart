import '../models.dart';
import 'task_table.dart';

/// One task's new dates, written by the caller of [planGanttMove].
typedef GanttChange = ({TaskRef task, String? scheduled, String? due});

enum GanttEdge { both, start, end }

/// The calendar day of a task date (`2026-12-20` or `2026-12-20T09:00`).
DateTime? ganttDay(String? value) {
  if (value == null || value.length < 10) return null;
  final day = tryParseRealDate(value.substring(0, 10));
  return day == null ? null : DateTime.utc(day.year, day.month, day.day);
}

/// [day] as a task date, `2026-12-20`.
String ganttDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// Finished or given up: the timeline leaves it where it is.
bool isTaskClosed(TaskRef t) => t.status == 'done' || t.status == 'cancelled';

/// A task's bar: start and end day (inclusive). A task with only a due date
/// is a milestone (start == end, [milestone] true); only a start date is one
/// day long. With a [tree], a parent takes each date it lacks from what is
/// below it: the first start, the last end. Dates in [moved] replace the
/// task's own. Null when there are no dates.
({DateTime start, DateTime end, bool milestone})? ganttSpan(
  TaskRef t, {
  TaskTree? tree,
  Map<TaskRef, GanttChange> moved = const {},
}) {
  final now = moved[t];
  var start = ganttDay(now == null ? t.scheduled : now.scheduled);
  var due = ganttDay(now == null ? t.due : now.due);
  if ((start == null || due == null) &&
      tree != null &&
      tree.childrenOf(t).isNotEmpty) {
    final below = ganttBelow(t, tree, moved);
    if (below != null) {
      start ??= due != null && due.isBefore(below.start) ? due : below.start;
      due ??= below.end.isBefore(start) ? start : below.end;
      return (start: start, end: due, milestone: false);
    }
  }
  if (start == null && due == null) return null;
  if (start == null) return (start: due!, end: due, milestone: true);
  if (due == null || due.isBefore(start)) {
    return (start: start, end: start, milestone: false);
  }
  return (start: start, end: due, milestone: false);
}

/// First start and last end of the tasks under [t]; cancelled ones do not
/// count.
({DateTime start, DateTime end})? ganttBelow(
  TaskRef t,
  TaskTree tree, [
  Map<TaskRef, GanttChange> moved = const {},
]) {
  DateTime? first, last;
  for (final task in tree.descendantsOf(t)) {
    if (task.status == 'cancelled') continue;
    final span = ganttSpan(task, moved: moved);
    if (span == null) continue;
    if (first == null || span.start.isBefore(first)) first = span.start;
    if (last == null || span.end.isAfter(last)) last = span.end;
  }
  return first == null ? null : (start: first, end: last!);
}

/// The date changes of moving [task] by [days] (or only its start or end,
/// with [edge]). Moving a parent moves everything below it. Followers (tasks
/// that list it, directly or through others, in `dependencies`) are pushed
/// forward when the move makes them start before their predecessor ends,
/// keeping their length; done tasks never move.
List<GanttChange> planGanttMove(
  TaskRef task,
  int days,
  List<TaskRef> all, {
  GanttEdge edge = GanttEdge.both,
  TaskTree? tree,
}) {
  final levels = tree ?? TaskTree(all);
  final span = ganttSpan(task, tree: levels);
  if (days == 0 || span == null) return const [];
  final changes = <TaskRef, GanttChange>{};
  final queue = <TaskRef>[];

  /// Moves [top] and the open tasks below it, and queues whatever now ends
  /// at another day, so that its followers are looked at.
  void move(TaskRef top, int by) {
    final parents = levels.ancestorsOf(top);
    final ends = [
      for (final parent in parents)
        ganttSpan(parent, tree: levels, moved: changes)?.end,
    ];
    final push = Duration(days: by);
    for (final t in [top, ...levels.descendantsOf(top)]) {
      if (t != top && isTaskClosed(t)) continue;
      queue.add(t);
      final own = ganttSpan(t, moved: changes);
      if (own == null) continue;
      changes[t] = _datesFor(t, own.start.add(push), own.end.add(push));
    }
    for (final (i, parent) in parents.indexed) {
      final end = ganttSpan(parent, tree: levels, moved: changes)?.end;
      if (end != null && end != ends[i]) queue.add(parent);
    }
  }

  if (span.milestone || edge == GanttEdge.both) {
    move(task, days);
  } else {
    final shift = Duration(days: days);
    final start = edge == GanttEdge.start ? span.start.add(shift) : span.start;
    final end = edge == GanttEdge.end ? span.end.add(shift) : span.end;
    if (end.isBefore(start)) return const [];
    changes[task] = _datesFor(task, start, end);
    queue.addAll([task, ...levels.ancestorsOf(task)]);
  }
  final fixed = {
    task,
    if (edge == GanttEdge.both) ...levels.descendantsOf(task),
  };
  // Tasks that wait for each other would push for ever.
  for (var i = 0; i < queue.length && i < all.length * 8; i++) {
    final before = queue[i];
    final end = ganttSpan(before, tree: levels, moved: changes)?.end;
    if (end == null) continue;
    for (final follower in all) {
      if (!follower.dependencies.contains(before.id)) continue;
      if (fixed.contains(follower) || isTaskClosed(follower)) continue;
      if (levels.ancestorsOf(follower).contains(before) ||
          levels.ancestorsOf(before).contains(follower)) {
        continue;
      }
      final start = ganttSpan(follower, tree: levels, moved: changes)?.start;
      if (start == null || start.isAfter(end)) continue;
      move(follower, end.difference(start).inDays + 1);
    }
  }
  return changes.values.toList();
}

/// [task]'s dates for a bar from [start] to [end]; a time after a date is
/// kept, a due-only task (milestone) keeps only its due date.
GanttChange _datesFor(TaskRef task, DateTime start, DateTime end) {
  String write(String? old, DateTime day) =>
      '${ganttDate(day)}${old != null && old.length > 10 ? old.substring(10) : ''}';
  // A date of a day that does not exist stays as written: it is not moved.
  bool wrong(String? date) => date != null && tryParseRealDate(date) == null;
  if (task.scheduled == null || wrong(task.scheduled)) {
    return (task: task, scheduled: task.scheduled, due: write(task.due, end));
  }
  if (wrong(task.due)) {
    return (task: task, scheduled: write(task.scheduled, start), due: task.due);
  }
  final hasDue = ganttDay(task.due) != null;
  return (
    task: task,
    scheduled: write(task.scheduled, start),
    due: hasDue || end != start
        ? write(hasDue ? task.due : null, end)
        : task.due,
  );
}
