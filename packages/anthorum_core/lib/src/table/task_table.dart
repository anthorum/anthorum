import '../board.dart' show boardColumnLabel;
import '../models.dart';
import '../scanner.dart' show taskColumn;
import 'column_types.dart';
import 'table_data.dart';

/// Column names of [taskTable]; a board's saved filter refers to them.
abstract final class TaskField {
  static const text = 'text';
  static const status = 'status';
  static const parent = 'parent';
  static const priority = 'priority';
  static const scheduled = 'scheduled';
  static const due = 'due';
  static const tags = 'tags';
  static const assignees = 'assignees';
}

/// The parent of each task that has one, by the child's position in [tasks].
///
/// A task names its parent's id in the property `parent`. Without it, a tag
/// that is the id of another task counts (roadmap tasks carry their goal, such
/// as `g2`, as a tag). A task on the same page wins over one elsewhere.
Map<int, TaskRef> taskParents(List<TaskRef> tasks) {
  final byId = <String, List<TaskRef>>{};
  for (final task in tasks) {
    (byId[task.id] ??= []).add(task);
  }
  TaskRef? find(String id, TaskRef child) {
    if (id == child.id) return null;
    final found = byId[id];
    if (found == null) return null;
    for (final task in found) {
      if (task.notePath == child.notePath) return task;
    }
    return found.first;
  }

  final parents = <int, TaskRef>{};
  for (var i = 0; i < tasks.length; i++) {
    final own = tasks[i].properties['parent'];
    var parent = own is String ? find(own, tasks[i]) : null;
    if (own is! String) {
      for (final tag in tasks[i].tags) {
        parent = find(tag, tasks[i]);
        if (parent != null) break;
      }
    }
    if (parent != null) parents[i] = parent;
  }
  return parents;
}

/// The date without its time: table filters and sorting work on whole days.
String _day(String? date) =>
    date == null || date.length <= 10 ? date ?? '' : date.substring(0, 10);

/// A board's [tasks] as a table, one row per task in the same order, so the
/// filters, sorting and grouping of tables ([queryRows], [groupRows]) work on
/// boards too. [columns] are the board's column ids, in board order.
TableData taskTable(
  List<TaskRef> tasks, {
  required List<String> columns,
  String title = '',
}) {
  final parents = taskParents(tasks);
  final parentOrder = parents.values.toSet();
  List<String> sorted(Iterable<String> values) =>
      values.toSet().toList()..sort();
  return TableData(
    title: title,
    columns: [
      const TableColumn(TaskField.text, ColumnType.text, label: 'Task'),
      TableColumn(
        TaskField.status,
        ColumnType.select,
        label: 'Status',
        ordered: true,
        options: {
          for (final column in columns) boardColumnLabel(column),
          for (final task in tasks) boardColumnLabel(taskColumn(task)),
        }.toList(),
      ),
      TableColumn(
        TaskField.parent,
        ColumnType.select,
        label: 'Parent',
        ordered: true,
        options: {
          for (final task in tasks)
            if (parentOrder.contains(task)) task.text,
        }.toList(),
      ),
      TableColumn(
        TaskField.priority,
        ColumnType.select,
        label: 'Priority',
        ordered: true,
        options: {
          'urgent',
          'high',
          'normal',
          'low',
          for (final task in tasks) task.priority,
        }.toList(),
      ),
      const TableColumn(TaskField.scheduled, ColumnType.date, label: 'Start'),
      const TableColumn(TaskField.due, ColumnType.date, label: 'Due'),
      TableColumn(
        TaskField.tags,
        ColumnType.multiSelect,
        label: 'Tags',
        options: sorted([for (final task in tasks) ...task.tags]),
      ),
      TableColumn(
        TaskField.assignees,
        ColumnType.multiSelect,
        label: 'People',
        options: sorted([for (final task in tasks) ...task.assignees]),
      ),
    ],
    rows: [
      for (final (i, task) in tasks.indexed)
        [
          task.text,
          boardColumnLabel(taskColumn(task)),
          parents[i]?.text ?? '',
          task.priority,
          _day(task.scheduled),
          _day(task.due),
          joinMultiSelect(task.tags),
          joinMultiSelect(task.assignees),
        ],
    ],
    rowPaths: [for (final task in tasks) task.notePath],
    canDeleteRows: false,
    fixedColumns: true,
  );
}
