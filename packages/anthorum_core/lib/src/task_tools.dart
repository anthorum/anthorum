/// The tasks of a vault for agents and the terminal: the filters, sorting and
/// saved views of boards ([taskTable], [queryRows]) and changes to a task with
/// the writers the app uses. Every refusal is a [FormatException] whose
/// message a person or an agent can act on.
library;

import 'board.dart';
import 'models.dart';
import 'scanner.dart';
import 'storage.dart';
import 'table/column_types.dart';
import 'table/database_view.dart';
import 'table/table_data.dart';
import 'table/table_query.dart';
import 'table/task_table.dart';

/// What a task gives for a column besides the columns of [taskTable].
const _plainColumns = {'id', 'note', 'project', 'recurrence', 'dependencies'};

const _tableColumns = {
  TaskField.text,
  TaskField.status,
  TaskField.parent,
  TaskField.priority,
  TaskField.scheduled,
  TaskField.due,
  TaskField.tags,
  TaskField.assignees,
};

String? _leftOf(TaskRef task) =>
    task.status == 'done' || task.status == 'cancelled'
    ? null
    : switch (task.properties[taskLeftField]) {
        null || '' => null,
        // Of an earlier round of the task.
        final value when '$value' == task.properties[taskLeftDoneField] => null,
        final value => '$value',
      };

/// Every board file of the vault; an unreadable one is left out.
Future<List<Board>> readBoards(VaultStorage storage) async {
  if (!await storage.exists('boards')) return const [];
  final boards = <Board>[];
  for (final entry in await storage.list(path: 'boards')) {
    if (entry.isDirectory || !entry.path.endsWith('.board.json')) continue;
    try {
      boards.add(parseBoard(await storage.readText(entry.path)));
    } catch (_) {
      continue;
    }
  }
  return boards..sort((a, b) => a.id.compareTo(b.id));
}

/// The tasks that [args] ask for, in order, as JSON maps. All of them are
/// optional:
///
/// - `query`: words that all have to be in the task's row
/// - `status`: a status, or a board column such as `backlog`
/// - `parent`: the id or text of the task they are directly under
/// - `filter`: conditions `{field, op, value}`, all of which hold, or a
///   filter as a board file saves it (`{any, items}`)
/// - `sort`: columns, comma-separated, `-due` for last first
/// - `board`: id or title of a board or its page: only its tasks
/// - `view`: name of a view saved on a board, on [board] when given
/// - `columns`: what to return; without it whole tasks
List<Map<String, Object?>> listTasks(
  VaultIndex index,
  List<Board> boards,
  Map<Object?, Object?> args, {
  DateTime? today,
}) {
  String? word(String name) => switch (args[name]) {
    null => null,
    final String value when value.trim().isNotEmpty => value.trim(),
    _ => throw FormatException('$name must be text'),
  };
  final viewName = word('view'), boardName = word('board');
  Board? board = boardName == null
      ? null
      : _findBoard(boardName, index, boards);
  DatabaseView? view;
  if (viewName != null) {
    final found = [
      for (final b in board == null ? boards : [board])
        for (final v in boardViews(b))
          if (_same(v.name, viewName)) (b, v),
    ];
    if (found.length > 1 && board == null) {
      throw FormatException(
        'More than one board has the view "$viewName"; give board: '
        '${found.map((f) => f.$1.id).join(', ')}',
      );
    }
    if (found.isEmpty) {
      final names = [
        for (final b in board == null ? boards : [board])
          for (final v in boardViews(b)) v.name,
      ];
      throw FormatException(
        'No saved view "$viewName". '
        '${names.isEmpty ? 'None is saved' : 'Views: ${names.join(', ')}'}',
      );
    }
    (board, view) = found.first;
  }

  final tasks = board == null
      ? index.tasks
      : tasksForEntity(board.scopeEntity ?? board.id, index);
  final fields = <String, TableColumn>{
    for (final b in board == null ? boards : [board])
      for (final field in boardFields(b)) field.name: field,
  };
  final leftIsOwn = fields.containsKey(taskLeftField);
  // A property no board declares is a column too, with the type its values
  // look like.
  final undeclared = <String, List<String>>{};
  for (final task in tasks) {
    for (final key in task.properties.keys) {
      if (!fields.containsKey(key) &&
          key != taskLeftDoneField &&
          canAddBoardField(key)) {
        (undeclared[key] ??= []).add(
          taskFieldValue(task, TableColumn(key, ColumnType.text)),
        );
      }
    }
  }
  for (final MapEntry(:key, :value) in undeclared.entries) {
    fields[key] = TableColumn(key, detectColumnType(value));
  }
  fields[taskLeftField] ??= const TableColumn(taskLeftField, ColumnType.text);
  void known(String name, {bool plain = false}) {
    if (_tableColumns.contains(name) ||
        fields.containsKey(name) ||
        plain && _plainColumns.contains(name)) {
      return;
    }
    throw FormatException(
      'Unknown column "$name". Columns: '
      '${[if (plain) ..._plainColumns, ..._tableColumns, ...fields.keys].join(', ')}',
    );
  }

  final filters = [
    ?view?.filter,
    if (args['filter'] != null) _readFilter(args['filter'], tasks, known),
  ];
  final sortText = word('sort');
  final sort = sortText == null
      ? view?.sort ?? const <SortKey>[]
      : [
          for (final part in sortText.split(',').map((p) => p.trim()))
            if (part.isNotEmpty)
              SortKey(
                part.startsWith('-') ? part.substring(1) : part,
                ascending: !part.startsWith('-'),
              ),
        ];
  if (sortText != null) {
    for (final key in sort) {
      known(key.field);
    }
  }
  final columns = switch (args['columns']) {
    null => null,
    final List list when list.isNotEmpty && list.every((c) => c is String) =>
      list.cast<String>(),
    _ => throw const FormatException('columns must be a list of names'),
  };
  for (final column in columns ?? const <String>[]) {
    known(column, plain: true);
  }

  final parents = taskParents(tasks);
  final parent = word('parent'), status = word('status');
  if (parent != null &&
      !tasks.any((t) => t.id == parent || _same(t.text, parent))) {
    throw FormatException('No task "$parent" here to be a parent');
  }
  final data = taskTable(
    tasks,
    columns: board?.columns.values ?? const BoardColumns().values,
    fields: fields.values.toList(),
  );
  if (!leftIsOwn) {
    // As in the answer: nothing is left of a task that ended.
    final at = data.columns.indexWhere((c) => c.name == taskLeftField);
    for (final (i, task) in tasks.indexed) {
      if (_leftOf(task) == null) data.rows[i][at] = '';
    }
  }
  return [
    for (final i in queryRows(
      data,
      search: word('query') ?? '',
      filter: FilterGroup(filters),
      sort: sort,
      today: today,
    ))
      if ((status == null ||
              tasks[i].status == status ||
              taskColumn(tasks[i]) == status) &&
          (parent == null ||
              parents[i]?.id == parent ||
              _same(parents[i]?.text, parent)))
        if (columns == null)
          {
            ...tasks[i].toJson(),
            taskLeftField: _leftOf(tasks[i]),
            'properties': {...tasks[i].properties}
              ..remove(taskLeftField)
              ..remove(taskLeftDoneField),
          }
        else
          {
            'id': tasks[i].id,
            taskLeftField: ?_leftOf(tasks[i]),
            for (final column in columns)
              column: switch (column) {
                'id' => tasks[i].id,
                'note' => tasks[i].notePath,
                TaskField.status => taskColumn(tasks[i]),
                TaskField.parent => parents[i]?.id,
                taskLeftField => _leftOf(tasks[i]),
                _ when fields.containsKey(column) => _orNull(
                  taskFieldValue(tasks[i], fields[column]!),
                ),
                _ => tasks[i].toJson()[column],
              },
          },
  ];
}

String? _orNull(String value) => value.isEmpty ? null : value;

bool _same(String? a, String? b) => a?.toLowerCase() == b?.toLowerCase();

Board _findBoard(String name, VaultIndex index, List<Board> boards) {
  for (final board in boards) {
    if (board.id == name) return board;
  }
  final titled = boards.where((b) => _same(b.title, name)).toList();
  if (titled.length == 1) return titled.single;
  // A page has a board as soon as it has tasks, without a board file.
  final notes = index.notes.where((n) => n.id == name).toList();
  if (notes.isEmpty) {
    notes.addAll(index.notes.where((n) => _same(n.title, name)));
  }
  if (titled.isEmpty && notes.length == 1) {
    final id = notes.single.id;
    return boards.where((b) => b.id == id).firstOrNull ??
        Board(id: id, title: notes.single.title, scopeEntity: id);
  }
  throw FormatException(
    titled.isEmpty && notes.isEmpty
        ? 'No board "$name"'
        : 'More than one board "$name"; give its id',
  );
}

/// [json] as a filter. [RowFilter.fromJson] drops what it can't read and a
/// condition with a bad value holds for every row, which would hand an agent
/// all tasks as the answer: here both are refused.
RowFilter _readFilter(
  Object? json,
  List<TaskRef> tasks,
  void Function(String name) known,
) {
  if (json is List) {
    return FilterGroup([
      for (final item in json) _readFilter(item, tasks, known),
    ]);
  }
  if (json is Map && json.containsKey('items')) {
    final items = json['items'], any = json['any'] ?? false;
    if (items is! List || any is! bool) {
      throw const FormatException(
        'A filter group is {any: bool, items: [...]}',
      );
    }
    return FilterGroup([
      for (final item in items) _readFilter(item, tasks, known),
    ], any: any);
  }
  if (json is! Map || json['field'] is! String || json['op'] is! String) {
    throw const FormatException('A condition is {field, op, value}');
  }
  final field = json['field'] as String;
  known(field);
  final op = FilterOp.values.asNameMap()[json['op']];
  if (op == null) {
    throw FormatException(
      'Unknown op "${json['op']}". '
      'Ops: ${FilterOp.values.map((o) => o.name).join(', ')}',
    );
  }
  Never bad(String wanted) =>
      throw FormatException('$field ${op.name} needs $wanted');
  // Cells show the names of columns and parents; agents know their ids.
  String cell(Object? value) {
    if (value is! String && value is! num && value is! bool) bad('a value');
    final text = '$value';
    return switch (field) {
      TaskField.status => boardColumnLabel(text),
      TaskField.parent =>
        tasks.where((t) => t.id == text).firstOrNull?.text ?? text,
      _ => text,
    };
  }

  final value = json['value'];
  return FilterCondition(field, op, switch (op) {
    FilterOp.isEmpty ||
    FilterOp.isNotEmpty ||
    FilterOp.isTrue ||
    FilterOp.isFalse => null,
    FilterOp.anyOf => switch (value is List ? value : [value]) {
      [] => bad('a list of values'),
      final list => [for (final v in list) cell(v)],
    },
    FilterOp.gt ||
    FilterOp.gte ||
    FilterOp.lt ||
    FilterOp.lte => num.tryParse('$value') ?? bad('a number'),
    FilterOp.withinDays =>
      int.tryParse('$value') ?? bad('a number of days, negative for the past'),
    FilterOp.before || FilterOp.after || FilterOp.on =>
      value is String && _isDay(value) ? value : bad('a day, YYYY-MM-DD'),
    FilterOp.contains => value is String ? value : bad('text'),
    FilterOp.equals || FilterOp.linksTo => cell(value),
  });
}

bool _isDay(String value) =>
    RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) &&
    parseTableDate(value) != null;

final _time = RegExp(r'^T([01]\d|2[0-3]):[0-5]\d(:[0-5]\d)?$');

const _priorities = {'urgent', 'high', 'normal', 'low'};

/// A checked change to one task.
class TaskChange {
  TaskChange._(this._args, this._people, this._running);

  /// Reads the change in [args]: `status` (or a board column), `clock` (true
  /// starts the task's clock with status `doing`), `priority`,
  /// `scheduled` and `due` (null or '' clears), `parent` ('' for none),
  /// `left` (what remains of a built task, '' for nothing),
  /// `people` (ids of person notes, replacing the old ones) and `fields`
  /// (own fields, null or '' removes one). [task] is the task it is for, null
  /// for a new one.
  factory TaskChange.read(
    Map<Object?, Object?> args,
    VaultIndex index,
    List<Board> boards, {
    TaskRef? task,
  }) {
    final status = args['status'];
    if (args.containsKey('status')) {
      final columns = {
        ...taskStatuses,
        ...const BoardColumns().values,
        for (final board in boards) ...board.columns.values,
      };
      if (!columns.contains(status)) {
        throw FormatException(
          'Unknown status "$status". Use: ${columns.join(', ')}',
        );
      }
    }
    final clock = args['clock'];
    if (clock != null && clock is! bool || clock == true && status != 'doing') {
      throw const FormatException('clock: true goes with status doing');
    }
    if (args.containsKey('priority') &&
        !_priorities.contains(args['priority'])) {
      throw FormatException('priority is one of ${_priorities.join(', ')}');
    }
    for (final name in const ['scheduled', 'due']) {
      final value = args[name];
      if (value == null || value == '') continue;
      if (value is! String ||
          value.length < 10 ||
          !_isDay(value.substring(0, 10)) ||
          value.length > 10 && !_time.hasMatch(value.substring(10))) {
        throw FormatException('$name is a day, YYYY-MM-DD, or empty');
      }
    }
    final parent = args['parent'];
    if (args.containsKey('parent')) {
      if (parent is! String) {
        throw const FormatException('parent is a task id, or empty for none');
      }
      if (parent.isNotEmpty) {
        if (!index.tasks.any((t) => t.id == parent)) {
          throw FormatException('No task "$parent" to be the parent');
        }
        if (task != null &&
            (parent == task.id ||
                TaskTree(
                  index.tasks,
                ).descendantsOf(task).any((t) => t.id == parent))) {
          throw FormatException('"$parent" is this task or below it');
        }
      }
    }
    final left = args[taskLeftField];
    if (left != null &&
        (left is! String || left.contains(RegExp(r'[\x00-\x1f\x7f]')))) {
      throw const FormatException('left is one line of text, or empty');
    }
    List<String>? people;
    if (args.containsKey('people')) {
      final value = args['people'];
      if (value is! List) {
        throw const FormatException('people is a list of person note ids');
      }
      people = [];
      for (final id in value) {
        // A name already on the task may stay, whatever it is.
        if (id is! String ||
            !(task?.assignees.contains(id) ?? false) &&
                !index.notes.any((n) => n.id == id && n.kind == 'person')) {
          throw FormatException('No person note with the id "$id"');
        }
        if (!people.contains(id)) people.add(id);
      }
    }
    final fields = args['fields'];
    if (args.containsKey('fields')) {
      if (fields is! Map) {
        throw const FormatException('fields is an object of name: value');
      }
      for (final MapEntry(:key, :value) in fields.entries) {
        if (key is! String || !canAddBoardField(key)) {
          throw FormatException('"$key" can\'t be an own field');
        }
        if (value != null &&
                value is! String &&
                value is! num &&
                value is! bool ||
            '$value'.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
          throw FormatException('$key needs one line of text, or a number');
        }
      }
    }
    return TaskChange._(args, people, task?.runningClock != null);
  }

  static const names = {
    'status',
    'priority',
    'scheduled',
    'due',
    'parent',
    taskLeftField,
    'people',
    'fields',
  };

  final Map<Object?, Object?> _args;
  final List<String>? _people;

  String? get _left => switch (_args[taskLeftField]) {
    final String text when text.trim().isNotEmpty => text.trim(),
    _ => null,
  };

  final bool _running;

  bool get isEmpty =>
      !_args.keys.any(names.contains) ||
      _args.keys.where(names.contains).every((k) => k == 'fields') &&
          (_args['fields'] as Map).isEmpty;

  /// Only on request: the clock is the user's time log, and starting one stops
  /// the one that runs.
  bool get startsClock => _args['clock'] == true && !_running;

  /// [source] with the change made to the task [id].
  String apply(String source, String id, DateTime now) {
    var next = source;
    if (_args['status'] case final String status) {
      next = startsClock
          ? setTaskColumn(applyTaskStatus(next, id, status, now), id, null)
          : moveTaskToColumn(next, id, status, now, clock: false);
    }
    if (_args['priority'] case final String priority) {
      next = setTaskFields(next, id, priority: priority);
    }
    String? date(String name) =>
        _args[name] == '' ? null : _args[name] as String?;
    if (_args.containsKey('scheduled')) {
      next = setTaskFields(next, id, scheduled: date('scheduled'));
    }
    if (_args.containsKey('due')) {
      next = setTaskFields(next, id, due: date('due'));
    }
    if (_args['parent'] case final String parent) {
      next = setTaskParent(next, id, parent);
    }
    if (_args.containsKey(taskLeftField)) {
      next = setTaskProperty(next, id, taskLeftField, _left);
      next = setTaskProperty(next, id, taskLeftDoneField, null);
    }
    if (_people case final people?) {
      next = setTaskAssignees(next, id, people);
    }
    for (final MapEntry(:key, :value)
        in (_args['fields'] as Map? ?? const {}).entries) {
      next = setTaskProperty(
        next,
        id,
        key as String,
        value == null || value == '' ? null : '$value',
      );
    }
    _check(source, next, id);
    return next;
  }

  /// The writers work on the text of the call: read the result back, so that
  /// a call written in an unusual way is refused instead of broken.
  void _check(String before, String after, String id) {
    final old = locateTypstCalls(before, names: const {'tylog.task'});
    final now = locateTypstCalls(after, names: const {'tylog.task'});
    final call = now.where((c) => taskField(c.source, 'id') == id).firstOrNull;
    if (call == null || old.length != now.length) {
      throw const FormatException('The change would break the task');
    }
    for (final name in const ['scheduled', 'due', 'priority']) {
      if (!_args.containsKey(name)) continue;
      final wanted = _args[name] == '' ? null : _args[name];
      if (taskField(call.source, name) != wanted) {
        throw FormatException('Could not write $name');
      }
    }
    final properties = taskProperties(call.source);
    for (final MapEntry(:key, :value) in {
      if (_args.containsKey('parent')) 'parent': _args['parent'],
      ...?_args['fields'] as Map?,
    }.entries) {
      final empty = value == null || value == '' && key != 'parent';
      if (properties[key] != (empty ? null : '$value')) {
        throw FormatException('Could not write $key');
      }
    }
  }
}
