import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/date_format.dart';

bool isTaskInTodayAgenda(TaskRef task, String today) {
  if (task.status == 'done' || task.status == 'cancelled') return false;
  final due = task.dueDate?.split('T').first;
  final scheduled = task.scheduledDate?.split('T').first;
  return (due != null && due.compareTo(today) <= 0) ||
      (scheduled != null && scheduled.compareTo(today) <= 0);
}

bool isTaskOverdue(TaskRef task, String today) {
  if (task.status == 'done' || task.status == 'cancelled') return false;
  final due = task.dueDate?.split('T').first;
  return due != null && due.compareTo(today) < 0;
}

final _journalPath = RegExp(r'^daily/\d{4}/\d{2}/(\d{4}-\d{2}-\d{2})\.typ$');

bool isJournalTask(TaskRef task, Map<String, NoteRef> notes) =>
    notes[task.notePath]?.kind == 'daily' ||
    _journalPath.hasMatch(task.notePath);

DateTime? journalTaskDay(TaskRef task, Map<String, NoteRef> notes) {
  final note = notes[task.notePath];
  final day =
      (note == null ? null : dailyDayOf(note)) ??
      _journalPath.firstMatch(task.notePath)?.group(1);
  return day == null ? null : DateTime.tryParse(day);
}

/// The values of a task's When, in the order lists show them.
const taskWhens = [
  'Overdue',
  'Today',
  'Next 14 days',
  'Later',
  'No date',
  'From journal',
  'Done',
  'Cancelled',
];

/// Where [task] stands on the day [today], one of [taskWhens].
String taskWhen(TaskRef task, Map<String, NoteRef> notes, String today) {
  if (task.status == 'cancelled') return 'Cancelled';
  if (task.status == 'done') return 'Done';
  if (isTaskOverdue(task, today)) return 'Overdue';
  if (isTaskInTodayAgenda(task, today)) return 'Today';
  final day = (task.dueDate ?? task.scheduledDate)?.split('T').first;
  if (day == null) {
    // Only without a date does the page a task stands on decide.
    final note = notes[task.notePath];
    // A task can be written before the scan adds its daily page.
    final date = note == null
        ? _journalPath.firstMatch(task.notePath)?.group(1)
        : note.kind == 'daily'
        ? dailyDayOf(note)
        : null;
    if (date == today) return 'Today';
    return isJournalTask(task, notes) ? 'From journal' : 'No date';
  }
  final date = DateTime.parse(today);
  final horizon = isoDay(DateTime(date.year, date.month, date.day + 14));
  return day.compareTo(horizon) <= 0 ? 'Next 14 days' : 'Later';
}

/// The nearest date first; undated journal tasks from the newest day.
List<TaskRef> tasksInAgendaOrder(
  List<TaskRef> tasks,
  Map<String, NoteRef> notes,
) => tasks.toList()
  ..sort((a, b) {
    var order = (a.dueDate ?? a.scheduledDate ?? '9999').compareTo(
      b.dueDate ?? b.scheduledDate ?? '9999',
    );
    if (order == 0 && a.dueDate == null && a.scheduledDate == null) {
      order = (journalTaskDay(b, notes)?.toIso8601String() ?? '').compareTo(
        journalTaskDay(a, notes)?.toIso8601String() ?? '',
      );
    }
    return order != 0 ? order : a.id.compareTo(b.id);
  });
