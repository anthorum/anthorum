import '../board.dart' show Board, boardColumnLabel;
import '../models.dart';
import '../scanner.dart' show taskColumn;
import '../validation.dart' show isSafeVaultPath;
import 'column_types.dart';
import 'database_view.dart';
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
  // A loop (a under b under a) has no top: its first task loses its parent.
  final place = {for (final (i, task) in tasks.indexed) task: i};
  for (var i = 0; i < tasks.length; i++) {
    final seen = {i};
    for (var at = parents[i]; at != null; at = parents[place[at]!]) {
      if (at == tasks[i]) {
        parents.remove(i);
        break;
      }
      if (!seen.add(place[at]!)) break;
    }
  }
  return parents;
}

/// A board's tasks as levels (milestone, phase, wave, task, to any depth),
/// from [taskParents]. Children keep the order of the list.
class TaskTree {
  factory TaskTree(List<TaskRef> tasks) {
    final parents = taskParents(tasks);
    final children = <TaskRef, List<TaskRef>>{};
    for (final (i, task) in tasks.indexed) {
      final parent = parents[i];
      if (parent != null) (children[parent] ??= []).add(task);
    }
    return TaskTree._(tasks, {
      for (final entry in parents.entries) tasks[entry.key]: entry.value,
    }, children);
  }

  TaskTree._(this.tasks, this._parents, this._children);

  final List<TaskRef> tasks;

  // Keyed by the task object: two notes can hold the same task id.
  final Map<TaskRef, TaskRef> _parents;
  final Map<TaskRef, List<TaskRef>> _children;

  /// False when no task has a parent: the board is a flat list.
  bool get hasLevels => _parents.isNotEmpty;

  TaskRef? parentOf(TaskRef task) => _parents[task];

  List<TaskRef> childrenOf(TaskRef task) => _children[task] ?? const [];

  /// The parents of [task], nearest first.
  List<TaskRef> ancestorsOf(TaskRef task) => [
    for (var at = _parents[task]; at != null; at = _parents[at]) at,
  ];

  /// Everything under [task], at any depth.
  List<TaskRef> descendantsOf(TaskRef task) => [
    for (final child in childrenOf(task)) ...[child, ...descendantsOf(child)],
  ];

  /// How much of the work under [task] is done. Only tasks without children
  /// count, and cancelled ones do not.
  ({int done, int total}) progressOf(TaskRef task) {
    var done = 0, total = 0;
    for (final below in descendantsOf(task)) {
      if (_children.containsKey(below) || below.status == 'cancelled') continue;
      total++;
      if (below.status == 'done') done++;
    }
    return (done: done, total: total);
  }
}

/// The property that keeps a task's pictures.
const taskPicturesField = 'pictures';

/// The pictures of [task]: vault paths under `assets/`, comma-separated in its
/// property, the first one standing for the task. Any other path is left out.
List<String> taskPictures(TaskRef task) => {
  for (final part in '${task.properties[taskPicturesField] ?? ''}'.split(','))
    if (part.trim() case final path
        when path.startsWith('assets/') && isSafeVaultPath(path))
      path,
}.toList();

/// Task properties with a meaning of their own, and the columns every board
/// has: no field may take their names.
const _takenFields = {
  TaskField.text,
  TaskField.status,
  TaskField.parent,
  TaskField.priority,
  TaskField.scheduled,
  TaskField.due,
  TaskField.tags,
  TaskField.assignees,
  taskPicturesField,
  'progress',
  'column',
  'clocked',
  'equipment',
  'loan',
  'borrower',
  'item',
};

final _fieldKey = RegExp(r'^[a-z][a-z0-9_]*$');

/// The fields a board adds to its tasks, from `fields` in the board file. A
/// task keeps its value in the property of the same name.
List<TableColumn> boardFields(Board board) {
  final fields = board.extra['fields'];
  final seen = <String>{};
  return [
    if (fields is List)
      for (final field in fields)
        if (field is Map)
          if (field['key'] case final String key
              when canAddBoardField(key) && seen.add(key))
            TableColumn(
              key,
              ColumnType.values.asNameMap()[field['type']] ?? ColumnType.text,
              label: field['label'] is String ? field['label'] as String : null,
              options: [
                if (field['options'] case final List options)
                  for (final option in options)
                    if (option is String) option,
              ],
            ),
  ];
}

/// Whether a board may have a field with this name.
bool canAddBoardField(String key) =>
    (_fieldKey.hasMatch(key) || key == 'done-when') &&
    !_takenFields.contains(key);

/// [board] with [fields] as its own fields.
Board boardWithFields(Board board, List<TableColumn> fields) => Board.fromJson({
  ...board.toJson(),
  'fields': [
    for (final field in fields)
      {
        'key': field.name,
        'type': field.type.name,
        if (field.label != null) 'label': field.label,
        if (field.options.isNotEmpty) 'options': field.options,
      },
  ],
});

/// The views saved under a name in the board file: a filter, sort and group.
List<DatabaseView> boardViews(Board board) => [
  if (board.extra['views'] case final List views)
    for (final (i, view) in views.indexed)
      ?DatabaseView.fromJson(view, index: i),
];

/// [board] with [views] as its saved views.
Board boardWithViews(Board board, List<DatabaseView> views) => Board.fromJson({
  ...board.toJson(),
  'views': [for (final view in views) view.toJson()],
});

/// The value of a board's [field] in [task], as a table cell.
String taskFieldValue(TaskRef task, TableColumn field) {
  final value = task.properties[field.name];
  return switch (value) {
    null => '',
    final List list => joinMultiSelect([for (final v in list) '$v']),
    _ => '$value',
  };
}

/// The date without its time: table filters and sorting work on whole days.
String _day(String? date) =>
    date == null || date.length <= 10 ? date ?? '' : date.substring(0, 10);

/// A board's [tasks] as a table, one row per task in the same order, so the
/// filters, sorting and grouping of tables ([queryRows], [groupRows]) work on
/// boards too. [columns] are the board's column ids, in board order, and
/// [fields] its own fields ([boardFields]).
TableData taskTable(
  List<TaskRef> tasks, {
  required List<String> columns,
  List<TableColumn> fields = const [],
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
      for (final field in fields)
        if (field.type != ColumnType.select)
          field
        else
          // Values typed in a task join the choices.
          TableColumn(
            field.name,
            field.type,
            label: field.label,
            ordered: true,
            options: {
              ...field.options,
              for (final task in tasks)
                if (taskFieldValue(task, field) case final value
                    when value.isNotEmpty)
                  value,
            }.toList(),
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
          for (final field in fields) taskFieldValue(task, field),
        ],
    ],
    rowPaths: [for (final task in tasks) task.notePath],
    canDeleteRows: false,
    fixedColumns: true,
  );
}
