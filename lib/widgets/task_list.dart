// Surface: libraryTasks
import 'dart:async';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart'
    show VaultStorage, boardColumnLabel, taskPictures, taskStatuses;
import 'package:anthorum_core/table.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/table/content_list.dart';
import 'package:anthorum_ui/table/content_picture.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/date_format.dart';
import '../task_agenda.dart';
import 'task_fields.dart' show taskPriorities;
import 'task_row.dart';

/// Library > Tasks.
class TaskList extends StatefulWidget {
  const TaskList({
    super.key,
    required this.tasks,
    required this.notes,
    this.revision,
    required this.onOpenPath,
    required this.onSetStatus,
    this.onSetField,
    this.onNewTask,
    this.imageResolver,
    this.indexing = false,
    this.storage,
    this.prefs = const {},
    this.onPrefsChanged,
    this.searchOpen = false,
  });

  final List<TaskRef> tasks;
  final Map<String, NoteRef> notes;

  /// Another value when [tasks] or [notes] changed. Without it they are
  /// compared on each build.
  final Object? revision;
  final ValueChanged<String> onOpenPath;
  final Future<void> Function(TaskRef task, String status) onSetStatus;
  final Future<void> Function(TaskRef, String, String)? onSetField;

  /// Offered by the empty screen.
  final VoidCallback? onNewTask;
  final Future<Uint8List?> Function(String)? imageResolver;
  final bool indexing;
  final VaultStorage? storage;
  final Map<String, String> prefs;
  final ValueChanged<Map<String, String>>? onPrefsChanged;
  final bool searchOpen;

  @override
  State<TaskList> createState() => _TaskListState();
}

class _TaskListState extends State<TaskList> {
  Timer? _dayTimer;
  Object? _readFor;
  Object? _cells;
  List<TaskRef> _ordered = const [];
  var _statuses = const <String>[];
  var _priorities = const <String>[];
  var _projects = const <String>[];
  var _tags = const <String>[];
  var _people = const <String>[];

  /// Reads all tasks once for each change of the index.
  void _read(String today) {
    final revision = widget.revision;
    final key = (revision, today);
    if (revision != null && _readFor == key) return;
    _readFor = key;
    final cells = Object.hashAll([
      today,
      for (final task in widget.tasks) ...[task, widget.notes[task.notePath]],
    ]);
    if (_cells == cells) return;
    _cells = cells;
    // A copy: the workspace updates its index in place.
    _ordered = tasksInAgendaOrder(widget.tasks, widget.notes);
    _statuses = {
      for (final status in taskStatuses) boardColumnLabel(status),
      for (final task in _ordered) boardColumnLabel(task.status),
    }.toList();
    _priorities = {
      ...taskPriorities,
      for (final task in _ordered) task.priority,
    }.toList();
    _projects = _choices([for (final t in _ordered) t.project ?? '']);
    _tags = _choices([for (final t in _ordered) ...t.tags]);
    _people = _choices([for (final t in _ordered) ...t.assignees]);
  }

  @override
  void initState() {
    super.initState();
    _scheduleDay();
  }

  void _scheduleDay() {
    final now = DateTime.now();
    _dayTimer = Timer(
      DateTime(now.year, now.month, now.day + 1).difference(now),
      () {
        if (!mounted) return;
        setState(() {});
        _scheduleDay();
      },
    );
  }

  @override
  void dispose() {
    _dayTimer?.cancel();
    super.dispose();
  }

  static String _day(String? date) => date?.split('T').first ?? '';

  static String _sorted(Iterable<String> values) =>
      joinMultiSelect(values.toList());

  static List<String> _choices(Iterable<String> values) =>
      values.where((v) => v.isNotEmpty).toSet().toList()..sort();

  String _page(TaskRef task) =>
      widget.notes[task.notePath]?.title ?? task.notePath;

  Future<void> Function(TaskRef, String)? _field(String name) {
    final write = widget.onSetField;
    if (write == null) return null;
    return (task, value) => write(task, name, value);
  }

  /// A date keeps the time written after it; no date clears it.
  Future<void> Function(TaskRef, String)? _date(
    String name,
    String? Function(TaskRef task) of,
  ) {
    final write = _field(name);
    if (write == null) return null;
    return (task, value) {
      final old = of(task);
      final time = old != null && old.length > 10 ? old.substring(10) : '';
      return write(task, value.isEmpty ? 'none' : '$value$time');
    };
  }

  Future<void> _status(TaskRef task, String label) async {
    for (final status in taskStatuses) {
      if (boardColumnLabel(status) == label) {
        return widget.onSetStatus(task, status);
      }
    }
  }

  List<ContentField<TaskRef>> _fields(String today) {
    final editable = widget.onSetField != null;
    return [
      ContentField(
        const TableColumn('task', ColumnType.text, label: 'Task'),
        (task) => task.text,
      ),
      ContentField(
        const TableColumn(
          'when',
          ColumnType.select,
          label: 'When',
          options: taskWhens,
          ordered: true,
          readOnly: true,
        ),
        (task) => taskWhen(task, widget.notes, today),
      ),
      ContentField(
        TableColumn(
          'status',
          ColumnType.select,
          label: 'Status',
          ordered: true,
          options: _statuses,
        ),
        (task) => boardColumnLabel(task.status),
        write: _status,
      ),
      ContentField(
        TableColumn(
          'priority',
          ColumnType.select,
          label: 'Priority',
          ordered: true,
          readOnly: !editable,
          options: _priorities,
        ),
        (task) => task.priority,
        write: _field('priority'),
      ),
      ContentField(
        TableColumn(
          'scheduled',
          ColumnType.date,
          label: 'Start',
          readOnly: !editable,
        ),
        (task) => _day(task.scheduled),
        write: _date('scheduled', (task) => task.scheduled),
      ),
      ContentField(
        TableColumn('due', ColumnType.date, label: 'Due', readOnly: !editable),
        (task) => _day(task.due),
        write: _date('due', (task) => task.due),
      ),
      ContentField(
        TableColumn(
          'project',
          ColumnType.select,
          label: 'Project',
          readOnly: true,
          options: _projects,
        ),
        (task) => task.project ?? '',
      ),
      ContentField(
        const TableColumn(
          'page',
          ColumnType.text,
          label: 'Page',
          readOnly: true,
        ),
        _page,
      ),
      ContentField(
        TableColumn(
          'tags',
          ColumnType.multiSelect,
          label: 'Tags',
          readOnly: true,
          options: _tags,
        ),
        (task) => _sorted(task.tags),
      ),
      ContentField(
        TableColumn(
          'assignees',
          ColumnType.multiSelect,
          label: 'People',
          readOnly: true,
          options: _people,
        ),
        (task) => _sorted(task.assignees),
      ),
    ];
  }

  Widget _card(BuildContext context, TaskRef task) {
    final journal = task.due == null && task.scheduled == null
        ? journalTaskDay(task, widget.notes)
        : null;
    return TaskRow(
      task: task,
      onSetStatus: widget.onSetStatus,
      onSetField: widget.onSetField,
      onOpenPath: widget.onOpenPath,
      subtitle: journal != null && isJournalTask(task, widget.notes)
          ? monthDay(journal)
          : task.project,
    );
  }

  @override
  Widget build(BuildContext context) {
    final today = isoDay(DateTime.now());
    _read(today);
    return ContentList<TaskRef>(
      name: 'tasks',
      title: 'Tasks',
      icon: Icons.checklist,
      items: _ordered,
      revision: _cells,
      fields: _fields(today),
      pathOf: (task) => task.notePath,
      onOpen: (task) => widget.onOpenPath(task.notePath),
      chipFields: const ['when'],
      home: const DatabaseView(
        id: 'all',
        name: 'All',
        group: 'when',
        sort: [SortKey('due')],
      ),
      cardOf: _card,
      pictureOf: (task) => ContentPicture(
        path: taskPictures(task).firstOrNull,
        icon: taskStatusIcon(task.status),
        imageResolver: widget.imageResolver,
        size: kSpace24,
      ),
      actionsOf: (task) => [
        ListAction(
          'Open page',
          AppIcons.read,
          () => widget.onOpenPath(task.notePath),
        ),
        for (final status in taskStatuses)
          ListAction(
            boardColumnLabel(status),
            taskStatusIcon(status),
            () => unawaited(widget.onSetStatus(task, status)),
            selected: task.status == status,
          ),
      ],
      emptyTitle: 'No tasks yet',
      emptyHint: 'A task is something to do that you can tick off.',
      emptyActions: [
        if (widget.onNewTask case final add?)
          ListAction('New task', Icons.add, add),
      ],
      loading: widget.indexing,
      storage: widget.storage,
      prefs: widget.prefs,
      onPrefsChanged: widget.onPrefsChanged,
      searchOpen: widget.searchOpen,
    );
  }
}
