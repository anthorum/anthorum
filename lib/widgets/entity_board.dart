// Surface: entityBoard
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/table.dart';

import '../index_views.dart';
import '../vault.dart';
import 'package:anthorum_ui/github_client.dart';
import '../github/issue_board_sync.dart';
import '../github/send_issue.dart';
import '../controlled_editor.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'whiteboard_names.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'task_clock.dart';
import 'task_edit_sheet.dart';
import 'task_fields.dart' show setOneTaskField;
import 'task_pictures.dart';
import 'gantt_view.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/kanban.dart';
import 'package:anthorum_ui/ds/page_header.dart' show BarTitle;
import 'package:anthorum_ui/ds/note_picker_sheet.dart';
import 'package:anthorum_ui/table/board_filter.dart';
import 'board_change.dart';
import 'board_levels.dart';
import 'board_table.dart';
import 'package:anthorum_ui/table/add_field_dialog.dart';
import 'package:anthorum_ui/table/database_controller.dart';

// Frame: kanban_board, kanban_board_empty
class EntityBoard extends StatefulWidget {
  const EntityBoard({
    super.key,
    required this.entity,
    required this.vault,
    required this.index,
    required this.setStatus,
    required this.mutateNote,
    this.addToNote,
    required this.refreshIndex,
    this.githubClient,
    this.githubTools = true,
    this.onOpenUrl,
    this.onOpenPath,
    this.onOpenRepoFiles,
    this.onTaskAdded,
    this.boardId,
    this.embedded = false,
    this.gantt = false,
    this.table = false,
    this.folds,
    this.view,
    this.onIndex,
  });

  /// The board's filter, sort and group, shared by the Kanban and Gantt views;
  /// its source is a [BoardTaskSource]. Null shows every task.
  final DatabaseController? view;

  final String? boardId;
  final bool embedded;

  /// Shows the board's tasks as a Gantt timeline instead of columns.
  final bool gantt;

  /// Shows them as a table instead.
  final bool table;

  /// The open parents, shared by the Gantt and Table views.
  final BoardFolds? folds;
  final Future<GitHubClient> Function()? githubClient;

  /// Whether the GitHub buttons show on a board that has no GitHub issue or
  /// repository yet: the Developer extension.
  final bool githubTools;
  final void Function(String)? onOpenUrl;
  final ValueChanged<String>? onOpenPath;

  /// Opens a repository's map on files a task of [NoteRef] names.
  final void Function(GitHubRepoRef, List<RepoFileMention>, NoteRef)?
  onOpenRepoFiles;

  /// Called after a "+" task is saved, to log it on today's page (W66.N24).
  final void Function(NoteRef entity, String text)? onTaskAdded;
  final NoteRef entity;
  final Vault vault;
  final VaultIndex index;
  final Future<void> Function(TaskRef, String) setStatus;
  final Future<bool> Function(String, String Function(String)) mutateNote;

  /// `WorkspaceController.addToNote`: true also when the added text stands in
  /// the open page and its save is still to come.
  final Future<bool> Function(String, String, String Function(String))?
  addToNote;
  final Future<VaultIndex?> Function() refreshIndex;

  /// Hears every newer index this board shows, so another view of the board
  /// starts from the same tasks (a new task is there at once).
  final ValueChanged<VaultIndex>? onIndex;

  @override
  State<EntityBoard> createState() => _EntityBoardState();
}

class _EntityBoardState extends State<EntityBoard> {
  late final String id =
      widget.boardId ??
      base64Url.encode(utf8.encode(widget.entity.id)).replaceAll('=', '');
  late Board board = Board(
    id: id,
    title: widget.entity.title,
    scopeEntity: widget.entity.id,
  );
  late VaultIndex _index = widget.index;
  VaultIndex get index => _index;
  set index(VaultIndex value) {
    _index = value;
    widget.onIndex?.call(value);
  }

  bool loading = true;
  bool busy = false;
  // Optimistic column per task key while its status write is pending.
  final _moved = <String, String>{};
  Future<void> _writes = Future.value();
  bool loadFailed = false;
  List<Map<String, dynamic>> remoteIssues = [];

  String? get repo => board.extra['github_repo'] as String?;

  void _failed(String doing, Object error, StackTrace stack) {
    if (!mounted) return;
    showError(ScaffoldMessenger.of(context), doing, error, stack: stack);
  }

  /// Whether the board shows its GitHub buttons: with Developer on, or when it
  /// already works with GitHub.
  bool _showsGithub(List<IssueRef> issues) =>
      widget.githubClient != null &&
      (widget.githubTools ||
          repo != null ||
          issues.any((i) => i.githubNumber != null));

  @override
  void initState() {
    super.initState();
    widget.view?.addListener(_viewChanged);
    widget.index.viewsChanges.addListener(_indexChanged);
    _load();
  }

  /// A sync or a scan changed the index in place. A copy with a task that is
  /// being added stays until that task is written.
  void _indexChanged() => setState(() {
    if (!busy && !identical(index, widget.index)) index = widget.index;
  });

  void _viewChanged() => setState(() {});

  final _folds = BoardFolds();

  @override
  void dispose() {
    widget.view?.removeListener(_viewChanged);
    widget.index.viewsChanges.removeListener(_indexChanged);
    _newPictures.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(EntityBoard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.view != widget.view) {
      oldWidget.view?.removeListener(_viewChanged);
      widget.view?.addListener(_viewChanged);
    }
    if (!identical(oldWidget.index, widget.index)) {
      oldWidget.index.viewsChanges.removeListener(_indexChanged);
      widget.index.viewsChanges.addListener(_indexChanged);
      index = widget.index;
    }
  }

  Future<void> _load() async {
    try {
      final saved = await readBoard(widget.vault.storage, id);
      if (mounted) {
        setState(() {
          board = saved ?? board;
          loading = false;
        });
        await _sync();
      }
    } catch (e, stack) {
      if (mounted) {
        setState(() {
          loading = false;
          loadFailed = true;
        });
        _failed('load the board', e, stack);
      }
    }
  }

  /// Shows the card in its new column at once; writes run one after another
  /// and never block further drops or wait on the reindex UI-side.
  Future<void> _moveTask(TaskRef task, String column) async {
    final key = '${task.notePath}#${task.id}';
    final stopped =
        column == 'doing' &&
        task.properties['loan'] != true &&
        index.tasks.any(
          (other) =>
              (other.id != task.id || other.notePath != task.notePath) &&
              other.properties['loan'] != true &&
              other.runningClock != null,
        );
    // One running timer: the write sends any other Doing card back to Todo,
    // so show that at once too (W66.G1b).
    final sent = <String>[];
    if (column == 'doing' && task.properties['loan'] != true) {
      for (final other in index.tasks) {
        final k = '${other.notePath}#${other.id}';
        if (k == key || other.properties['loan'] == true) continue;
        final shown = _moved[k];
        if (shown == 'doing' ||
            (shown == null &&
                other.status == 'doing' &&
                other.runningClock != null)) {
          sent.add(k);
        }
      }
    }
    void clearSent() {
      for (final k in sent) {
        if (_moved[k] == 'todo') _moved.remove(k);
      }
    }

    // Backlog, Review and custom columns are the `column` property on a todo task.
    final isCore = const [
      'todo',
      'doing',
      'done',
      'cancelled',
    ].contains(column);
    final targetStatus = isCore ? column : 'todo';
    setState(() {
      _moved[key] = column;
      for (final k in sent) {
        _moved[k] = 'todo';
      }
    });
    final write = _writes.then((_) async {
      try {
        if (task.status != targetStatus) {
          await widget.setStatus(task, targetStatus);
        }
        if (!isCore || task.properties['column'] != null) {
          final written = await widget.mutateNote(
            task.notePath,
            (s) => setTaskColumn(s, task.id, isCore ? null : column),
          );
          if (!written && mounted) _notWritten();
        }
        final updated = await widget.refreshIndex();
        if (!mounted) return;
        setState(() {
          // A later drop may have moved this card again; keep that column.
          if (_moved[key] == column) _moved.remove(key);
          clearSent();
          if (updated != null) index = updated;
        });
        if (stopped &&
            index.tasks.any(
              (t) =>
                  t.id == task.id &&
                  t.notePath == task.notePath &&
                  t.runningClock != null,
            )) {
          showSnack(context, 'Stopped the other running timer');
        }
      } catch (e, stack) {
        if (!mounted) return;
        setState(() {
          if (_moved[key] == column) _moved.remove(key);
          clearSent();
        });
        _failed('move the card', e, stack);
      }
    });
    _writes = write;
    await write;
  }

  /// [cards] by their key in the board's saved order: the task's id, and with
  /// the note's path for another task of the same id (two notes may use one).
  static Map<String, TaskRef> _cardsByKey(Iterable<TaskRef> cards) {
    final byKey = <String, TaskRef>{};
    for (final task in cards) {
      var key = task.id;
      if (byKey.containsKey(key)) key = '${task.notePath}#$key';
      while (byKey.containsKey(key)) {
        key = '$key+';
      }
      byKey[key] = task;
    }
    return byKey;
  }

  /// The column [task] stands in here: Todo for a column that only another
  /// page's board has.
  String _drawnIn(TaskRef task) {
    final own = taskColumn(task);
    final here = board.columns.values;
    if (own == 'cancelled' || here.contains(own)) return own;
    return here.contains('todo') ? 'todo' : here.first;
  }

  Future<void> _drop(
    TaskRef task,
    String column,
    int position,
    List<TaskRef> cards,
    List<String> keys,
  ) async {
    if (_drawnIn(task) != column) {
      await _moveTask(task, column);
      return;
    }
    // Not `busy`: a sync with GitHub may run, and the writes have their turns.
    try {
      if (loadFailed) throw StateError('Board file could not be read');
      final ordered = List.of(keys);
      // Not the same object when the index was read again during the drag.
      final same = cards.indexOf(task);
      final old = same >= 0
          ? same
          : cards.indexWhere(
              (t) => t.id == task.id && t.notePath == task.notePath,
            );
      if (old < 0) return;
      final key = ordered.removeAt(old);
      if (old < position) position--;
      ordered.insert(position.clamp(0, ordered.length), key);
      final next = await _change(
        (current) => Board.fromJson({
          ...current.toJson(),
          'schema': 2,
          'order': {...current.order, column: ordered},
        }),
      );
      widget.vault.restoreWriteMarkers(
        boardPath(id),
        stale: false,
        pendingSync: true,
      );
      if (mounted) setState(() => board = next);
    } catch (e, stack) {
      _failed('move the card', e, stack);
    }
  }

  IssueBoardSync get _github => IssueBoardSync(
    storage: widget.vault.storage,
    connect: widget.githubClient,
    mutateNote: widget.mutateNote,
  );

  Future<void> _dropIssue(IssueRef issue, String column) async {
    if (busy || issue.status == column) return;
    setState(() => busy = true);
    try {
      final repository = _repo(issue);
      final move = await _github.moveLinked(issue, repository, column);
      if (move != null) {
        _showMoveResult(move, repository!, issue.githubNumber!, column);
        if (move.column == null) return;
      }
      final next = await widget.refreshIndex();
      if (mounted && next != null) index = next;
    } catch (e, stack) {
      _failed('move the card', e, stack);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String? _repo(IssueRef issue) => issueGithubRepo(issue, index);

  Future<void> _send(IssueRef issue) async {
    final repo = _repo(issue);
    if (repo == null || widget.githubClient == null || busy) return;
    setState(() => busy = true);
    try {
      await sendIssueToGithub(
        issue: issue,
        repo: repo,
        vault: widget.vault,
        githubClient: widget.githubClient!,
        mutateNote: widget.mutateNote,
      );
      final next = await widget.refreshIndex();
      if (mounted && next != null) index = next;
    } catch (e, stack) {
      _failed('send the issue', e, stack);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// A custom column lives only in the board file; tasks dropped there stay
  /// todo and get the `column` property (W67.A2-34).
  Future<void> _addColumn() async {
    final input = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add column'),
        content: TextField(
          controller: input,
          decoration: const InputDecoration(
            border: kFieldBorder,
            labelText: 'Name',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          ValueListenableBuilder(
            valueListenable: input,
            builder: (context, value, _) => FilledButton(
              onPressed: value.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(context, value.text),
              child: const Text('Add'),
            ),
          ),
        ],
      ),
    );
    final newId = name?.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '-');
    if (newId == null || newId.isEmpty || !mounted) {
      return;
    }
    if (newId == 'cancelled' || board.columns.values.contains(newId)) {
      showSnack(context, 'There is already a column with this name.');
      return;
    }
    try {
      if (loadFailed) throw StateError('Board file could not be read');
      final next = await _change((current) {
        final json = current.toJson();
        return Board.fromJson({
          ...json,
          'schema': 2,
          'columns': {
            ...(json['columns'] as Map<String, Object?>? ?? const {}),
            'values': [...current.columns.values, newId],
          },
        });
      });
      widget.vault.restoreWriteMarkers(
        boardPath(id),
        stale: false,
        pendingSync: true,
      );
      if (mounted) setState(() => board = next);
    } catch (e, stack) {
      _failed('add the column', e, stack);
    }
  }

  Future<bool> _writeTask(TaskRef t, String Function(String) edit) async {
    _unindexed++;
    var refreshing = false;
    try {
      final ok = await widget.mutateNote(t.notePath, edit);
      if (!mounted) return ok;
      if (!ok) {
        _notWritten();
        return false;
      }
      refreshing = true;
      unawaited(
        widget
            .refreshIndex()
            .then((n) {
              if (mounted && n != null) setState(() => index = n);
            })
            .whenComplete(_written),
      );
      return true;
    } catch (e, stack) {
      _failed('change the task', e, stack);
      return false;
    } finally {
      if (!refreshing) _written();
    }
  }

  void _notWritten() =>
      showSnack(context, 'Could not update that task: the vault changed.');

  /// Task writes the index has not caught up with.
  var _unindexed = 0;

  /// With the last write in the index, its pictures are the ones to show.
  void _written() {
    if (--_unindexed > 0 || !mounted || _newPictures.value.isEmpty) return;
    setState(() => _newPictures.value = const {});
  }

  /// Pictures written here that the index does not have yet, by task.
  final _newPictures = ValueNotifier(const <String, List<String>>{});

  static String _taskKey(TaskRef task) => '${task.notePath}#${task.id}';

  List<String> _picturesOf(TaskRef task) =>
      _newPictures.value[_taskKey(task)] ?? taskPictures(task);

  /// [task] as the index has it now: an opened task outlives index updates.
  TaskRef _current(TaskRef task) => index.tasks.firstWhere(
    (t) => t.id == task.id && t.notePath == task.notePath,
    orElse: () => task,
  );

  Future<Uint8List?> _readPicture(String path) async {
    try {
      return await widget.vault.storage.readBytesNow(path);
    } catch (_) {
      return null;
    }
  }

  Future<bool> _setPictures(TaskRef task, List<String> pictures) async {
    final key = _taskKey(task);
    void show(List<String>? shown) {
      if (!mounted) return;
      setState(
        () => _newPictures.value = {
          for (final e in _newPictures.value.entries)
            if (e.key != key) e.key: e.value,
          key: ?shown,
        },
      );
    }

    final before = _newPictures.value[key];
    show(pictures);
    final saved = await _writeTask(
      task,
      (s) => setTaskProperty(
        s,
        task.id,
        picturesField,
        pictures.isEmpty ? null : pictures.join(', '),
      ),
    );
    if (!saved && identical(_newPictures.value[key], pictures)) show(before);
    return saved;
  }

  /// Copies pictures from the gallery or the file dialog into the vault and
  /// adds them to [task].
  Future<void> _addPictures(TaskRef task) async {
    try {
      final paths = await pickPictures(widget.vault, 'assets/boards/$id');
      if (paths.isEmpty || !mounted) return;
      await _setPictures(
        task,
        {..._picturesOf(_current(task)), ...paths}.toList(),
      );
    } catch (e, stack) {
      _failed('add the picture', e, stack);
    }
  }

  void _openPictures(TaskRef task, [int start = 0]) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => TaskPicturesPage(
            title: task.text,
            pictures: _picturesOf(_current(task)),
            start: start,
            read: _readPicture,
            onChanged: (pictures) => _setPictures(task, pictures),
          ),
        ),
      );

  /// Writes Gantt date changes into their notes, with one Undo for all.
  Future<void> _setDates(List<GanttChange> changes) async {
    /// The changes that are in their notes; it stops at the first that is not.
    Future<List<GanttChange>> apply(List<GanttChange> list) async {
      for (final (i, c) in list.indexed) {
        final written = await _writeTask(
          c.task,
          (s) =>
              setTaskFields(s, c.task.id, scheduled: c.scheduled, due: c.due),
        );
        if (!written) return list.sublist(0, i);
      }
      return list;
    }

    final moved = await apply(changes);
    // With none written, the reason is already on screen.
    if (!mounted || moved.isEmpty) return;
    final first = moved.first.task.text;
    showUndoSnack(
      context,
      moved.length < changes.length
          ? 'Moved ${moved.length} of ${changes.length} tasks. The others '
                'could not be saved.'
          : moved.length == 1
          ? 'Moved $first'
          : 'Moved $first and ${moved.length - 1} more',
      () => apply([
        for (final c in moved)
          (task: c.task, scheduled: c.task.scheduled, due: c.task.due),
      ]),
    );
  }

  /// Asks for the task that [task] goes under: any task of the board except
  /// itself and what is below it.
  Future<TaskRef?> _pickParent(TaskRef task, TaskTree tree) async {
    final below = {task, ...tree.descendantsOf(task)};
    final others = [
      for (final other in tree.tasks)
        if (!below.contains(other) && other.id != task.id) other,
    ];
    final chosen = await showAppSheet<Object>(
      context,
      isScrollControlled: true,
      builder: (sheet) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
        child: NotePickerSheet(
          heading: 'Parent',
          searchHint: 'Filter tasks',
          showDismissHint: false,
          notes: [
            for (final (i, other) in others.indexed)
              NoteRef(
                id: '$i',
                path: other.notePath,
                title: other.text,
                outgoingLinks: const [],
              ),
          ],
          subtitleFor: (note) =>
              tree.parentOf(others[int.parse(note.id)])?.text ?? '',
        ),
      ),
    );
    return chosen is NoteRef ? others[int.parse(chosen.id)] : null;
  }

  Future<bool> _setOwnField(TaskRef task, String key, String value) =>
      _writeTask(
        task,
        (s) => setTaskProperty(s, task.id, key, value.isEmpty ? null : value),
      );

  /// Writes what [change] makes of the board file, or of [board] without one.
  Future<Board> _change(Board Function(Board current) change) async =>
      (await changeBoard(
        widget.vault.storage,
        id,
        (current) => change(current ?? board),
      ))!;

  /// Writes the fields that [change] makes of the board file's own.
  Future<bool> _saveFields(
    List<TableColumn> Function(List<TableColumn> fields) change,
  ) async {
    try {
      if (loadFailed) throw StateError('Board file could not be read');
      final next = await _change(
        (current) => boardWithFields(current, change(boardFields(current))),
      );
      widget.vault.restoreWriteMarkers(
        boardPath(id),
        stale: false,
        pendingSync: true,
      );
      if (mounted) setState(() => board = next);
      return true;
    } catch (e, stack) {
      _failed('save the fields', e, stack);
      return false;
    }
  }

  void _addField() => showAddFieldDialog(
    context,
    types: const {
      ColumnType.text,
      ColumnType.number,
      ColumnType.date,
      ColumnType.checkbox,
      ColumnType.select,
    },
    onAdd:
        ({
          required key,
          required type,
          label,
          options = const [],
          multiple = false,
          range,
        }) async {
          if (!RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(key)) {
            return AddFieldStatus.invalidKey;
          }
          // The dialog writes `_` for a space or a hyphen.
          final name = key == 'done_when' ? 'done-when' : key;
          if (!canAddBoardField(name) ||
              boardFields(board).any((field) => field.name == name)) {
            return AddFieldStatus.exists;
          }
          final field = TableColumn(
            name,
            switch (type) {
              'number' => ColumnType.number,
              'date' => ColumnType.date,
              'boolean' => ColumnType.checkbox,
              _ => options.isEmpty ? ColumnType.text : ColumnType.select,
            },
            label: label,
            options: options,
          );
          return await _saveFields((fields) => [...fields, field])
              ? AddFieldStatus.added
              : AddFieldStatus.failed;
        },
  );

  /// Takes [field] off the board; its values stay in the tasks, so Undo (or
  /// adding it again) brings everything back.
  Future<void> _removeField(TableColumn field) async {
    final remove = await showAppSheet<bool>(
      context,
      builder: (sheet) => AppSheet(
        title: field.title,
        children: [
          ListTile(
            leading: const Icon(AppIcons.close),
            title: const Text('Remove field'),
            subtitle: const Text('Its values stay in the tasks'),
            onTap: () => Navigator.pop(sheet, true),
          ),
        ],
      ),
    );
    if (remove != true || !mounted) return;
    final at = boardFields(board).indexWhere((f) => f.name == field.name);
    final saved = await _saveFields(
      (fields) => [
        for (final f in fields)
          if (f.name != field.name) f,
      ],
    );
    if (!saved || !mounted) return;
    showUndoSnack(
      context,
      'Removed field ${field.title}',
      // Back in its place, beside what was changed since.
      () => _saveFields(
        (fields) => fields.any((f) => f.name == field.name)
            ? fields
            : ([...fields]..insert(at.clamp(0, fields.length), field)),
      ),
    );
  }

  Future<bool> _setParent(TaskRef task, TaskRef? parent) =>
      _writeTask(task, (s) => setTaskParent(s, task.id, parent?.id ?? ''));

  /// Opens a file the task names, as a file mention in its note opens.
  ValueChanged<TaskFile>? _taskFileOpener(TaskRef task) {
    final open = widget.onOpenRepoFiles;
    if (open == null || parseTaskFiles(task.properties['files']).isEmpty) {
      return null;
    }
    final repo = repoOfTask(task, widget.index);
    final note = widget.index.notesByPath[task.notePath];
    if (repo == null || note == null) return null;
    return (file) => open(repo, [RepoFileMention(repo.slug, file.path)], note);
  }

  Future<void> _editTask(TaskRef task, TaskTree tree) {
    final wide = MediaQuery.sizeOf(context).width >= 840;
    Widget buildForm(BuildContext sheet) => Padding(
      // The lower fields and Save of the sheet stay above the keyboard.
      padding: EdgeInsets.only(
        bottom: wide ? 0 : MediaQuery.viewInsetsOf(sheet).bottom,
      ),
      child: ValueListenableBuilder(
        valueListenable: _newPictures,
        builder: (_, _, _) => TaskEditSheet(
          task: task,
          columns: board.columns.values,
          dialog: wide,
          pictures: _picturesOf(_current(task)),
          readPicture: _readPicture,
          onAddPictures: () => _addPictures(task),
          onOpenPicture: (i) => _openPictures(task, i),
          onOpenFile: _taskFileOpener(task),
          parent: tree.parentOf(task),
          onPickParent: () => _pickParent(task, tree),
          onSetParent: _setParent,
          fields: boardFields(board),
          onSetOwnField: _setOwnField,
          onSetText: (t, text) =>
              _writeTask(t, (s) => replaceTaskText(s, t.id, text)),
          onSetField: (t, f, v) =>
              _writeTask(t, (s) => setOneTaskField(s, t.id, f, v)),
          onSetStatus: (t, s) => _moveTask(_current(t), s),
          onOpenNote: widget.onOpenPath == null
              ? null
              : () {
                  Navigator.of(sheet).pop();
                  widget.onOpenPath!(task.notePath);
                },
        ),
      ),
    );
    if (wide) return showDialog<void>(context: context, builder: buildForm);
    return showAppSheet<void>(
      context,
      isScrollControlled: true,
      builder: buildForm,
    );
  }

  Future<void> _configureRepo() async {
    var input = repo ?? '';
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('GitHub repository'),
        content: TextFormField(
          initialValue: input,
          onChanged: (value) => input = value,
          decoration: const InputDecoration(
            border: kFieldBorder,
            labelText: 'GitHub address',
            helperText: 'For example name/project',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, input.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (value == null || !mounted) return;
    if (value.isNotEmpty &&
        !RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$').hasMatch(value)) {
      showSnack(context, 'Write the GitHub address as name/project');
      return;
    }
    try {
      if (loadFailed) throw StateError('Board file could not be read');
      final next = await _change(
        (current) => Board.fromJson({
          ...current.toJson(),
          'github_repo': value.isEmpty ? null : value,
        }),
      );
      widget.vault.restoreWriteMarkers(
        boardPath(id),
        stale: false,
        pendingSync: true,
      );
      if (!mounted) return;
      setState(() {
        board = next;
        remoteIssues = [];
      });
      await _sync();
    } catch (e, stack) {
      _failed('save the repository', e, stack);
    }
  }

  Future<void> _dropRemote(Map<String, dynamic> shown, String column) async {
    final repository = repo;
    final connect = widget.githubClient;
    if (busy ||
        repository == null ||
        connect == null ||
        !githubIssueColumns.contains(column) ||
        githubIssueColumn(shown) == column) {
      return;
    }
    setState(() => busy = true);
    try {
      final number = (shown['number'] as num).toInt();
      final move = await _github.moveRemote(repository, shown, column);
      if (!mounted) return;
      if (move.changedBefore) {
        showSnack(context, 'Issue changed on GitHub; GitHub version kept');
      }
      _showMoveResult(move, repository, number, column);
      if (move.column == null) return;
      void show(List<Map<String, dynamic>> rows) {
        if (mounted && repo == repository) setState(() => remoteIssues = rows);
      }

      show(
        move.rows ??
            [
              for (final row in remoteIssues)
                if (row['number'] == number) {...row, ...?move.issue} else row,
            ],
      );
      final client = await connect();
      show(await client.repositoryIssues(repository));
    } catch (e, stack) {
      _failed('move the GitHub issue', e, stack);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Says what the user has to do when a move did not simply go through.
  void _showMoveResult(
    IssueMove move,
    String repository,
    int number,
    String column,
  ) {
    if (!mounted || move.error == null) return;
    if (move.column == null) {
      showSnack(
        context,
        'GitHub did not answer, so the move is not certain. '
        'Press Sync with GitHub.',
      );
      return;
    }
    if (move.error is! GitHubManualMoveRequired) {
      showSnack(
        context,
        'GitHub did not keep the move. The card shows its place on GitHub.',
      );
      return;
    }
    final instruction = switch (column) {
      'done' => 'Close the issue',
      'doing' => 'Reopen the issue if closed and add the doing label',
      _ => 'Reopen the issue if closed and remove the doing label',
    };
    showSnack(
      context,
      '$instruction on GitHub, then press Sync with GitHub.',
      duration: const Duration(seconds: 10),
      action: widget.onOpenUrl == null
          ? null
          : SnackBarAction(
              label: 'Open GitHub',
              onPressed: () => widget.onOpenUrl!(
                'https://github.com/$repository/issues/$number',
              ),
            ),
    );
  }

  Future<void> _sync({bool asked = false}) async {
    if (busy || widget.githubClient == null) return;
    final linked = [
      for (final issue in issuesForEntity(widget.entity.id, index))
        if (issue.githubNumber != null)
          if (_repo(issue) case final repo?) (issue, repo),
    ];
    if (linked.isEmpty && repo == null) {
      if (asked) {
        showSnack(
          context,
          'Not synced: no GitHub repository chosen. Tap the gear to choose one.',
        );
      }
      return;
    }
    setState(() => busy = true);
    try {
      final unread = await _github.sync(
        repo: repo,
        linked: linked,
        onRows: (rows) {
          if (mounted) setState(() => remoteIssues = rows);
        },
      );
      final next = await widget.refreshIndex();
      if (mounted && next != null) index = next;
      if (unread != null) {
        final numbers = [for (final number in unread.numbers) '#$number'];
        _failed(
          'read ${numbers.join(', ')} on GitHub',
          unread.error,
          unread.stack,
        );
      }
    } catch (e, stack) {
      _failed('sync with GitHub', e, stack);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Writes a new to-do task line at the end of the entity's own page.
  Future<void> _addTask() async {
    final field = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('New task in ${widget.entity.title}'),
        content: TextField(
          key: const Key('board-new-task-text'),
          controller: field,
          autofocus: true,
          decoration: const InputDecoration(
            border: kFieldBorder,
            labelText: 'Task',
          ),
          // Without a word the box stays open.
          onEditingComplete: () {},
          onSubmitted: (value) {
            if (value.trim().isNotEmpty) Navigator.pop(context, value);
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          ValueListenableBuilder(
            valueListenable: field,
            builder: (context, value, _) => FilledButton(
              onPressed: value.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(context, value.text),
              child: const Text('Add'),
            ),
          ),
        ],
      ),
    );
    // Not disposed here: the dialog still reads it while animating closed.
    if (text == null || text.trim().isEmpty || !mounted) return;
    setState(() => busy = true);
    String? added;
    VaultIndex withTasks(VaultIndex from, List<TaskRef> tasks) => VaultIndex(
      version: from.version,
      queryVersion: from.queryVersion,
      notesByPath: from.notesByPath,
      backlinksByTarget: from.backlinksByTarget,
      attachmentBacklinksByPath: from.attachmentBacklinksByPath,
      problems: from.problems,
      tasks: tasks,
      issues: from.issues,
      issueLines: from.issueLines,
    );
    try {
      final id = await widget.vault.nextTaskId(
        text.trim(),
        knownIds: index.tasks.map((t) => t.id).toSet(),
      );
      // Show the card before the slow SAF write; the catch below rolls it back.
      added = id;
      if (mounted) {
        setState(() {
          index = withTasks(index, [
            ...index.tasks,
            TaskRef(id: id, notePath: widget.entity.path, text: text.trim()),
          ]);
        });
      }
      String add(String source) {
        final separator = source.isEmpty || source.endsWith('\n') ? '' : '\n';
        return '$source$separator${taskSnippet(id: id, text: text.trim())}\n';
      }

      final path = widget.entity.path;
      final saved =
          await (widget.addToNote?.call(path, id, add) ??
              widget.mutateNote(path, add));
      if (!saved) throw StateError('Task could not be saved');
      widget.onTaskAdded?.call(widget.entity, text.trim());
      unawaited(
        widget.refreshIndex().then((next) {
          if (!mounted || next == null) return;
          // A refresh that began before the write lacks the new task: keep it.
          final task = TaskRef(
            id: id,
            notePath: widget.entity.path,
            text: text.trim(),
          );
          setState(
            () => index = next.tasks.any((t) => t.id == id)
                ? next
                : withTasks(next, [...next.tasks, task]),
          );
        }),
      );
    } catch (e, stack) {
      if (mounted) {
        if (added != null) {
          setState(() {
            index = withTasks(index, [
              ...index.tasks.where((t) => t.id != added),
            ]);
          });
        }
        _failed('add task', e, stack);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String _noteTitle(String id) => BoardNames.of(index)?.note(id)?.title ?? id;

  (VaultIndex, int)? _readIndex;
  late List<TaskRef> _tasks;
  late List<IssueRef> _issues;
  late int _kids;

  /// What the index says of this board, read once for each index: a rebuild
  /// for a filter or a drag needs it again and again.
  void _readBoardData() {
    // The workspace changes its index in place: the object alone says nothing.
    final read = (index, index.viewsRevision);
    if (_readIndex == read) return;
    _readIndex = read;
    _tasks = tasksForEntity(widget.entity.id, index);
    _issues = issuesForEntity(widget.entity.id, index);
    _kids = childrenByParent(index.notes)[widget.entity.id]?.length ?? 0;
  }

  String _sourceTitle(String path) {
    final n = index.notesByPath[path];
    if (n != null) return n.title;
    final file = path.split('/').last;
    return file.endsWith('.typ') ? file.substring(0, file.length - 4) : file;
  }

  Widget? _cardPicture(TaskRef card) {
    final pictures = _picturesOf(card);
    return pictures.isEmpty
        ? null
        : TaskPictureThumb(
            path: pictures.first,
            more: pictures.length - 1,
            read: _readPicture,
            onTap: () => _openPictures(card),
          );
  }

  /// A Kanban card: picture first, the text, the clock at the end. With a
  /// picture and a clock both beside the text, a phone column left the text
  /// about 55 dp, so the clock then goes under the text instead.
  Widget _cardTile(TaskRef card, TaskTree tree) {
    final picture = _cardPicture(card);
    final Widget? clock = card.runningClock != null
        ? TaskClock(
            showText: false,
            task: card,
            onOpen: () {},
            onStop: (t) => _moveTask(t, 'todo'),
            timeKey: ValueKey('card-time-${card.id}'),
            stopKey: ValueKey('card-stop-${card.id}'),
          )
        : card.clockedTotal > Duration.zero
        ? Text(
            trackedTime(card.clockedTotal),
            key: ValueKey('card-time-${card.id}'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          )
        : null;
    final details = _cardDetails(card, tree);
    final clockBelow = picture != null && clock != null;
    return ListTile(
      onTap: () => _editTask(card, tree),
      leading: picture,
      title: Text(card.text),
      trailing: clockBelow ? null : clock,
      subtitle: clockBelow
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [?details, clock],
            )
          : details,
    );
  }

  /// Under a card's text: its parent, how much of what is below it is done,
  /// its priority and its due date.
  Widget? _cardDetails(TaskRef card, TaskTree tree) {
    final parent = tree.parentOf(card);
    final (:done, :total) = tree.progressOf(card);
    final details = [
      if (total > 0) '$done/$total',
      if (card.priority != 'normal') card.priority,
      ?card.due,
    ].join(' · ');
    // The heading above a card grouped by parent already names it.
    final name = widget.view?.view.group == TaskField.parent
        ? null
        : parent?.text;
    if (name == null) return details.isEmpty ? null : Text(details);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
        if (details.isNotEmpty) Text(details),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    _readBoardData();
    final (tasks, issues) = (_tasks, _issues);
    final tasksByStatus = <String, List<TaskRef>>{};
    final current = <TaskRef>[];
    for (var task in tasks) {
      final moved = _moved['${task.notePath}#${task.id}'];
      if (moved != null && moved != taskColumn(task)) {
        final core = const [
          'todo',
          'doing',
          'done',
          'cancelled',
        ].contains(moved);
        task = TaskRef.fromJson({
          ...task.toJson(),
          'status': core ? moved : 'todo',
          'properties': {
            for (final e in task.properties.entries)
              if (e.key != 'column') e.key: e.value,
            if (!core) 'column': moved,
          },
        });
      }
      (tasksByStatus[_drawnIn(task)] ??= []).add(task);
      current.add(task);
    }
    final issuesByStatus = <String, List<IssueRef>>{};
    final linkedNumbers = <Object?>{};
    for (final issue in issues) {
      final columnValues = board.columns.values;
      final status =
          columnValues.contains(issue.status) || issue.status == 'cancelled'
          ? issue.status
          : columnValues.first;
      (issuesByStatus[status] ??= []).add(issue);
      if (_repo(issue)?.toLowerCase() == repo?.toLowerCase()) {
        linkedNumbers.add(issue.githubNumber);
      }
    }
    final remoteByStatus = <String, List<Map<String, dynamic>>>{};
    for (final remote in remoteIssues) {
      if (!linkedNumbers.contains(remote['number'])) {
        (remoteByStatus[githubIssueColumn(remote)] ??= []).add(remote);
      }
    }
    final columns = [
      ...board.columns.values,
      if (board.columns.showCancelled &&
          !board.columns.values.contains('cancelled'))
        'cancelled',
    ];
    final fields = boardFields(board);
    final shown = BoardFilterResult.of(
      widget.view,
      current,
      columns,
      fields: fields,
    );
    final chips = boardFilterChips(widget.view, shown);
    final tree = TaskTree(current);
    if (widget.table) {
      return loading
          ? const Center(child: LoadingIndicator())
          : BoardTable(
              tree: tree,
              columns: columns,
              shown: shown,
              chips: chips,
              folds: widget.folds ?? _folds,
              onOpen: (task) => _editTask(task, tree),
              onMove: _moveTask,
              onPickParent: (task) async {
                final parent = await _pickParent(task, tree);
                if (parent != null) await _setParent(task, parent);
              },
              fields: fields,
              onAddField: _addField,
              onRemoveField: _removeField,
              picturesOf: _picturesOf,
              readPicture: _readPicture,
              onPictures: (task) => _picturesOf(task).isEmpty
                  ? _addPictures(task)
                  : _openPictures(task),
              onSetField: (t, f, v) => fields.any((field) => field.name == f)
                  ? _setOwnField(t, f, v)
                  : _writeTask(t, (s) => setOneTaskField(s, t.id, f, v)),
            );
    }
    if (widget.gantt) {
      return loading
          ? const Center(child: LoadingIndicator())
          : GanttView(
              tasks: current,
              shown: shown.active ? shown.tasks : null,
              groups: shown.grouped ? shown.groups : null,
              sorted: shown.sorted,
              chips: chips,
              folds: widget.folds,
              columns: columns,
              onOpen: (task) => _editTask(task, tree),
              onSetDates: _setDates,
            );
    }
    final actions = [
      if (_showsGithub(issues)) ...[
        IconButton(
          tooltip: 'GitHub repository',
          onPressed: busy || loading ? null : _configureRepo,
          icon: const Icon(AppIcons.settings),
        ),
        IconButton(
          tooltip: 'Sync with GitHub',
          onPressed: busy || loading ? null : () => _sync(asked: true),
          icon: const Icon(AppIcons.sync),
        ),
      ],
    ];
    final empty = tasks.isEmpty && issues.isEmpty && remoteIssues.isEmpty;
    // A level without a page has nowhere to write a task.
    final openPageFirst = _kids > 0 && widget.entity.path.isEmpty;
    return Scaffold(
      // Embedded, the board screen has the title and the back arrow. The
      // filter chips share the one row with the GitHub buttons, and without
      // either there is no row.
      appBar: widget.embedded
          ? chips.isEmpty && actions.isEmpty
                ? null
                : PreferredSize(
                    preferredSize: const Size.fromHeight(kMinTapTarget),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: kSpace16),
                      child: Row(
                        children: [
                          Expanded(child: BoardChipRow(chips: chips)),
                          ...actions,
                        ],
                      ),
                    ),
                  )
          : AppBar(
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (repo == null)
                    BarTitle('${widget.entity.title} Board')
                  else
                    Text(
                      '${widget.entity.title} Board',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  if (repo != null)
                    Text(
                      repo!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                ],
              ),
              actions: actions,
            ),
      body: loading
          ? const Center(child: LoadingIndicator())
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (empty && !openPageFirst) _emptyHint(),
                Expanded(
                  child: KanbanBoard(
                    columns: [
                      for (final column in columns)
                        _column(
                          column,
                          tasksByStatus[column] ?? const [],
                          [
                            for (final issue
                                in issuesByStatus[column] ?? const <IssueRef>[])
                              if (shown.keepsIssue(
                                issue.text,
                                column,
                                tags: [_noteTitle(issue.marker)],
                              ))
                                issue,
                          ],
                          [
                            for (final remote
                                in remoteByStatus[column] ??
                                    const <Map<String, dynamic>>[])
                              if (shown.keepsIssue(
                                remote['title'] as String? ?? '',
                                column,
                                tags: githubIssueLabels(remote),
                              ))
                                remote,
                          ],
                          shown: shown,
                          tree: tree,
                          empty: empty,
                        ),
                    ],
                    trailing: IconButton(
                      key: const ValueKey('board-add-column'),
                      tooltip: 'Add column',
                      onPressed: busy ? null : _addColumn,
                      icon: const Icon(Icons.add),
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  /// Above a board without a task: what to do, and the button that does it.
  Widget _emptyHint() => Padding(
    padding: const EdgeInsets.all(kSpace16),
    child: Wrap(
      spacing: kSpace16,
      runSpacing: kSpace8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          'No tasks yet. Add one here, or write a task on any page that is '
          'part of ${widget.entity.title}.',
        ),
        FilledButton(
          key: const Key('board-empty-add-task'),
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, kMinTapTarget),
            visualDensity: VisualDensity.standard,
          ),
          onPressed: busy || widget.entity.path.isEmpty ? null : _addTask,
          child: const Text('Add task'),
        ),
      ],
    ),
  );

  /// A column with its tasks in the board's order, then the issues of the
  /// notes, then the ones that are only on GitHub.
  KanbanColumn _column(
    String column,
    List<TaskRef> tasks,
    List<IssueRef> issues,
    List<Map<String, dynamic>> remote, {
    required BoardFilterResult shown,
    required TaskTree tree,
    required bool empty,
  }) {
    final byKey = _cardsByKey(tasks);
    // A key belongs to its card in the order of the notes, not in the board's.
    final keys = board.orderCards(column, byKey.keys);
    final cards = [for (final key in keys) byKey[key]!];
    // An int is the drop place before that card of the whole column, a String
    // a group's heading.
    final entries = shown.columnEntries(cards);
    final isTodo = column == 'todo';
    return KanbanColumn(
      id: column,
      title: boardColumnLabel(column),
      count:
          entries.whereType<TaskRef>().length + issues.length + remote.length,
      actions: [
        if (isTodo)
          IconButton(
            key: const Key('board-add-task'),
            tooltip: widget.entity.path.isEmpty
                ? 'Open or create the page first'
                : 'Add task',
            onPressed: busy || widget.entity.path.isEmpty ? null : _addTask,
            icon: const Icon(Icons.add),
          ),
      ],
      hint: isTodo && empty && _kids > 0 && widget.entity.path.isEmpty
          ? Text(
              '$_kids child page${_kids == 1 ? '' : 's'}. Switch to Whiteboard to see them.',
              style: Theme.of(context).textTheme.bodySmall,
            )
          : null,
      endPosition: cards.length,
      canDrop: (data) =>
          data is TaskRef ||
          !busy &&
              (githubIssueColumns.contains(column) ||
                  column == 'cancelled' &&
                      data is IssueRef &&
                      data.githubNumber == null),
      onDrop: (data, position) {
        switch (data) {
          case final TaskRef task:
            // Sorted or grouped cards have no order of their own to change.
            if (shown.ordered || _drawnIn(task) != column) {
              _drop(task, column, position ?? cards.length, cards, keys);
            }
          case final IssueRef issue:
            _dropIssue(issue, column);
          case final Map<String, dynamic> remote:
            _dropRemote(remote, column);
        }
      },
      itemCount: entries.length + issues.length + remote.length,
      item: (_, i) {
        if (i < entries.length) {
          return switch (entries[i]) {
            final int position => KanbanPlace(position),
            final String heading => KanbanLine(BoardGroupHeading(heading)),
            final task => KanbanCard(
              data: task,
              child: _cardTile(task as TaskRef, tree),
            ),
          };
        }
        i -= entries.length;
        return i < issues.length
            ? KanbanCard(data: issues[i], child: _issueTile(issues[i]))
            : KanbanCard(
                data: remote[i - issues.length],
                child: _remoteTile(remote[i - issues.length]),
              );
      },
    );
  }

  Widget _issueTile(IssueRef issue) {
    final number = issue.githubNumber, repo = _repo(issue);
    return ListTile(
      onTap: widget.onOpenPath == null
          ? null
          : () => widget.onOpenPath!(issue.notePath),
      title: Text(issuePreview(issue.text)),
      trailing: number == null && repo != null && widget.githubClient != null
          ? IconButton(
              tooltip: 'Send to GitHub',
              onPressed: busy ? null : () => _send(issue),
              icon: const Icon(Icons.upload),
            )
          : null,
      subtitle: Wrap(
        children: [
          if (number != null && repo != null)
            ActionChip(
              label: Text('#$number'),
              onPressed: () => widget.onOpenUrl?.call(
                'https://github.com/$repo/issues/$number',
              ),
            ),
          Chip(
            avatar: Icon(iconForKind(issue.marker)),
            label: Text(_noteTitle(issue.marker)),
          ),
          Chip(
            key: ValueKey('issue-source-${issue.notePath}:${issue.line}'),
            label: Text(_sourceTitle(issue.notePath)),
          ),
        ],
      ),
    );
  }

  Widget _remoteTile(Map<String, dynamic> remote) => ListTile(
    title: Text(remote['title'] as String? ?? ''),
    subtitle: Text('GitHub #${remote['number']}'),
    onTap: () => widget.onOpenUrl?.call(
      'https://github.com/$repo/issues/${remote['number']}',
    ),
  );
}
