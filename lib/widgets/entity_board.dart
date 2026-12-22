import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/table.dart';

import '../vault.dart';
import '../github/github_client.dart';
import '../github/send_issue.dart';
import '../controlled_editor.dart';
import 'constants.dart';
import 'app_icons.dart';
import 'snack.dart';
import 'loading.dart';
import 'task_clock.dart';
import 'task_edit_sheet.dart';
import 'task_fields.dart' show setOneTaskField;
import 'task_pictures.dart';
import 'gantt_view.dart';
import 'ds/app_sheet.dart';
import 'note_picker_sheet.dart';
import 'board_filter.dart';
import 'board_levels.dart';
import 'board_table.dart';
import '../table/add_field_dialog.dart';
import '../table/database_controller.dart';

class EntityBoard extends StatefulWidget {
  const EntityBoard({
    super.key,
    required this.entity,
    required this.vault,
    required this.index,
    required this.setStatus,
    required this.mutateNote,
    required this.refreshIndex,
    this.githubClient,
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
  final Future<VaultIndex?> Function() refreshIndex;

  /// Hears every newer index this board shows, so another view of the board
  /// starts from the same tasks (a new task is there at once).
  final ValueChanged<VaultIndex>? onIndex;

  @override
  State<EntityBoard> createState() => _EntityBoardState();
}

class _EntityBoardState extends State<EntityBoard> {
  Widget _draggable({
    required Object data,
    required Widget feedback,
    required Widget childWhenDragging,
    required Widget child,
  }) {
    final desktop = switch (defaultTargetPlatform) {
      TargetPlatform.macOS ||
      TargetPlatform.windows ||
      TargetPlatform.linux => true,
      _ => false,
    };
    if (desktop) {
      return Draggable<Object>(
        data: data,
        feedback: feedback,
        childWhenDragging: childWhenDragging,
        onDragUpdate: _edgeScroll,
        onDragEnd: (_) => _stopEdge(),
        onDraggableCanceled: (_, _) => _stopEdge(),
        onDragCompleted: _stopEdge,
        child: child,
      );
    }
    return LongPressDraggable<Object>(
      data: data,
      feedback: feedback,
      childWhenDragging: childWhenDragging,
      onDragUpdate: _edgeScroll,
      onDragEnd: (_) => _stopEdge(),
      onDraggableCanceled: (_, _) => _stopEdge(),
      onDragCompleted: _stopEdge,
      child: child,
    );
  }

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

  @override
  void initState() {
    super.initState();
    widget.view?.addListener(_viewChanged);
    _load();
  }

  void _viewChanged() => setState(() {});

  final _folds = BoardFolds();

  final _hScroll = ScrollController();
  Timer? _edgeTimer;
  double _edgeDx = 0;

  @override
  void dispose() {
    widget.view?.removeListener(_viewChanged);
    _edgeTimer?.cancel();
    _hScroll.dispose();
    _newPictures.dispose();
    super.dispose();
  }

  /// Scrolls the columns while a card is held near the left or right edge (W67.A2-24).
  void _edgeScroll(DragUpdateDetails d) {
    final w = MediaQuery.sizeOf(context).width;
    final x = d.globalPosition.dx;
    _edgeDx = x < kMinTapTarget
        ? -12
        : x > w - kMinTapTarget
        ? 12
        : 0;
    if (_edgeDx == 0) {
      _stopEdge();
      return;
    }
    _edgeTimer ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!_hScroll.hasClients) return;
      final p = _hScroll.position;
      _hScroll.jumpTo(
        (p.pixels + _edgeDx).clamp(p.minScrollExtent, p.maxScrollExtent),
      );
    });
  }

  void _stopEdge() {
    _edgeTimer?.cancel();
    _edgeTimer = null;
    _edgeDx = 0;
  }

  @override
  void didUpdateWidget(EntityBoard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.view != widget.view) {
      oldWidget.view?.removeListener(_viewChanged);
      widget.view?.addListener(_viewChanged);
    }
    if (!identical(oldWidget.index, widget.index)) index = widget.index;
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
    } catch (e) {
      if (mounted) {
        setState(() {
          loading = false;
          loadFailed = true;
        });
        showSnack(context, 'Could not load board: $e');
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
          await widget.mutateNote(
            task.notePath,
            (s) => setTaskColumn(s, task.id, isCore ? null : column),
          );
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
      } catch (e) {
        if (!mounted) return;
        setState(() {
          if (_moved[key] == column) _moved.remove(key);
          clearSent();
        });
        showSnack(context, 'Could not update board: $e');
      }
    });
    _writes = write;
    await write;
  }

  Future<void> _drop(
    TaskRef task,
    String column,
    int position,
    List<TaskRef> cards,
  ) async {
    if (taskColumn(task) != column) {
      await _moveTask(task, column);
      return;
    }
    if (busy) return;
    setState(() => busy = true);
    try {
      if (task.status != column) {
        final stopped =
            column == 'doing' &&
            task.properties['loan'] != true &&
            index.tasks.any(
              (other) =>
                  (other.id != task.id || other.notePath != task.notePath) &&
                  other.properties['loan'] != true &&
                  other.runningClock != null,
            );
        await widget.setStatus(task, column);
        final updated = await widget.refreshIndex();
        if (!mounted) return;
        if (updated != null) index = updated;
        if (stopped &&
            index.tasks.any(
              (t) =>
                  t.id == task.id &&
                  t.notePath == task.notePath &&
                  t.runningClock != null,
            )) {
          showSnack(context, 'Stopped the other running timer');
        }
      } else {
        if (loadFailed) throw StateError('Board file could not be read');
        final ordered = cards.map((t) => t.id).toList();
        final old = ordered.indexOf(task.id);
        if (old < 0) return;
        ordered.removeAt(old);
        if (old < position) position--;
        ordered.insert(position.clamp(0, ordered.length), task.id);
        final current = await readBoard(widget.vault.storage, id) ?? board;
        final next = Board.fromJson({
          ...current.toJson(),
          'schema': 2,
          'order': {...current.order, column: ordered},
        });
        await writeBoard(widget.vault.storage, next);
        widget.vault.restoreWriteMarkers(
          boardPath(id),
          stale: false,
          pendingSync: true,
        );
        board = next;
      }
    } catch (e) {
      if (mounted) {
        showSnack(context, 'Could not update board: $e');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _dropIssue(IssueRef issue, String column) async {
    if (busy || issue.status == column) return;
    setState(() => busy = true);
    try {
      var target = column;
      String? moveId;
      final repository = _repo(issue);
      if (issue.githubNumber != null) {
        if (repository == null ||
            widget.githubClient == null ||
            !['todo', 'doing', 'done'].contains(column)) {
          throw StateError(
            'GitHub issue requires a connection and a supported column',
          );
        }
        final client = await widget.githubClient!();
        final remote = await client.issue(repository, issue.githubNumber!);
        final current = _remoteColumn(remote);
        if (current != issue.status) {
          target = current;
          await _recordConflict(
            repository,
            issue.githubNumber!,
            current,
            'attempted $column from ${issue.status}',
          );
        } else {
          final labels = (remote['labels'] as List? ?? [])
              .whereType<Map>()
              .map((label) => label['name'])
              .whereType<String>()
              .toList();
          moveId = DateTime.now().toUtc().microsecondsSinceEpoch.toString();
          await _recordRepositoryMove(
            repository,
            issue.githubNumber!,
            moveId,
            'sent',
            column,
            source: 'linked-issue-move',
          );
          var updated = false;
          try {
            await client.updateIssueColumn(
              repository,
              issue.githubNumber!,
              column,
              labels,
              currentColumn: current,
            );
            updated = true;
            final actual = await client.issue(repository, issue.githubNumber!);
            target = _remoteColumn(actual);
            if (target != column) {
              await _recordConflict(
                repository,
                issue.githubNumber!,
                target,
                'attempted $column; status changed during move',
              );
            }
          } catch (error) {
            Map<String, dynamic> actual;
            try {
              actual = await client.issue(repository, issue.githubNumber!);
            } catch (_) {
              try {
                final rows = await client.repositoryIssues(repository);
                actual = rows.firstWhere(
                  (row) => row['number'] == issue.githubNumber,
                );
              } catch (_) {
                await _recordUnknownMove(
                  repository,
                  issue.githubNumber!,
                  column,
                  error,
                );
                return;
              }
            }
            target = _remoteColumn(actual);
            await _recordConflict(
              repository,
              issue.githubNumber!,
              target,
              updated
                  ? 'move to $column could not be verified individually: $error'
                  : 'move to $column failed: $error',
            );
            if (mounted) {
              _showMoveResult(error, repository, issue.githubNumber!, column);
            }
          }
        }
      }
      if (!await widget.mutateNote(
        issue.notePath,
        (source) => setIssueStatus(source, issue, target),
      )) {
        throw StateError('Issue could not be saved');
      }
      if (moveId != null) {
        await _recordRepositoryMove(
          repository!,
          issue.githubNumber!,
          moveId,
          'seen',
          target,
          source: 'linked-issue-move',
        );
      }
      final next = await widget.refreshIndex();
      if (mounted && next != null) index = next;
    } catch (e) {
      if (mounted) {
        showSnack(context, 'Could not update board: $e');
      }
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
    } catch (e) {
      if (mounted) {
        showSnack(context, 'Could not send issue: $e');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// A custom column lives only in the board file; tasks dropped there stay
  /// todo and get the `column` property (W67.A2-34).
  Future<void> _addColumn() async {
    var input = '';
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add column'),
        content: TextFormField(
          onChanged: (value) => input = value,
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
          FilledButton(
            onPressed: () => Navigator.pop(context, input),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    final newId = name?.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '-');
    if (newId == null ||
        newId.isEmpty ||
        newId == 'cancelled' ||
        board.columns.values.contains(newId) ||
        !mounted) {
      return;
    }
    try {
      if (loadFailed) throw StateError('Board file could not be read');
      final current = await readBoard(widget.vault.storage, id) ?? board;
      final json = current.toJson();
      final next = Board.fromJson({
        ...json,
        'schema': 2,
        'columns': {
          ...(json['columns'] as Map<String, Object?>? ?? const {}),
          'values': [...current.columns.values, newId],
        },
      });
      await writeBoard(widget.vault.storage, next);
      widget.vault.restoreWriteMarkers(
        boardPath(id),
        stale: false,
        pendingSync: true,
      );
      if (mounted) setState(() => board = next);
    } catch (e) {
      if (mounted) showSnack(context, 'Could not add column: $e');
    }
  }

  Future<bool> _writeTask(TaskRef t, String Function(String) edit) async {
    _unindexed++;
    var refreshing = false;
    try {
      final ok = await widget.mutateNote(t.notePath, edit);
      if (!mounted) return ok;
      if (!ok) {
        showSnack(context, 'Could not update that task: the vault changed.');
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
    } catch (e) {
      if (mounted) showSnack(context, 'Could not update that task: $e');
      return false;
    } finally {
      if (!refreshing) _written();
    }
  }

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

  Future<void> _setPictures(TaskRef task, List<String> pictures) async {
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
        taskPicturesField,
        pictures.isEmpty ? null : pictures.join(', '),
      ),
    );
    if (!saved && identical(_newPictures.value[key], pictures)) show(before);
  }

  /// Copies pictures from the gallery or the file dialog into the vault and
  /// adds them to [task].
  Future<void> _addPictures(TaskRef task) async {
    try {
      final picked = await FilePicker.pickFiles(type: FileType.image);
      if (picked.isEmpty) return;
      final paths = <String>[];
      for (final file in picked) {
        final path = await storeBoardAsset(
          widget.vault.storage,
          id,
          await file.readAsBytes(),
          file.extension ?? '',
        );
        widget.vault.restoreWriteMarkers(path, stale: false, pendingSync: true);
        paths.add(path);
      }
      if (!mounted) return;
      await _setPictures(
        task,
        {..._picturesOf(_current(task)), ...paths}.toList(),
      );
    } catch (e) {
      if (mounted) showSnack(context, 'Could not add the picture: $e');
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
    Future<void> apply(List<GanttChange> list) async {
      for (final c in list) {
        await _writeTask(
          c.task,
          (s) =>
              setTaskFields(s, c.task.id, scheduled: c.scheduled, due: c.due),
        );
      }
    }

    await apply(changes);
    if (!mounted) return;
    final first = changes.first.task.text;
    showUndoSnack(
      context,
      changes.length == 1
          ? 'Moved $first'
          : 'Moved $first and ${changes.length - 1} more',
      () => apply([
        for (final c in changes)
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

  Future<void> _setOwnField(TaskRef task, String key, String value) =>
      _writeTask(
        task,
        (s) => setTaskProperty(s, task.id, key, value.isEmpty ? null : value),
      );

  /// Writes the fields that [change] makes of the board file's own.
  Future<bool> _saveFields(
    List<TableColumn> Function(List<TableColumn> fields) change,
  ) async {
    try {
      if (loadFailed) throw StateError('Board file could not be read');
      final current = await readBoard(widget.vault.storage, id) ?? board;
      final next = boardWithFields(current, change(boardFields(current)));
      await writeBoard(widget.vault.storage, next);
      widget.vault.restoreWriteMarkers(
        boardPath(id),
        stale: false,
        pendingSync: true,
      );
      if (mounted) setState(() => board = next);
      return true;
    } catch (e) {
      if (mounted) showSnack(context, 'Could not save the fields: $e');
      return false;
    }
  }

  void _addField() => showAddFieldDialog(
    context,
    kind: 'task',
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
    final before = boardFields(board);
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
      () => _saveFields((_) => before),
    );
  }

  Future<void> _setParent(TaskRef task, TaskRef? parent) =>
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

  Future<void> _editTask(TaskRef task, TaskTree tree) => showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (sheet) => ValueListenableBuilder(
      valueListenable: _newPictures,
      builder: (_, _, _) => TaskEditSheet(
        task: task,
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
        onSetStatus: (t, s) => _moveTask(t, s),
        onOpenNote: widget.onOpenPath == null
            ? null
            : () {
                Navigator.of(sheet).pop();
                widget.onOpenPath!(task.notePath);
              },
      ),
    ),
  );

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
            labelText: 'owner/name',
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
      showSnack(context, 'Enter a repository as owner/name');
      return;
    }
    try {
      if (loadFailed) throw StateError('Board file could not be read');
      final current = await readBoard(widget.vault.storage, id) ?? board;
      final next = Board.fromJson({
        ...current.toJson(),
        'github_repo': value.isEmpty ? null : value,
      });
      await writeBoard(widget.vault.storage, next);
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
    } catch (e) {
      if (mounted) {
        showSnack(context, 'Could not save repository: $e');
      }
    }
  }

  String _remoteColumn(Map<String, dynamic> issue) {
    if (issue['state'] == 'closed') return 'done';
    final labels = issue['labels'] as List? ?? [];
    return labels.any((label) => label is Map && label['name'] == 'doing')
        ? 'doing'
        : 'todo';
  }

  Future<void> _dropRemote(Map<String, dynamic> shown, String column) async {
    final repository = repo;
    if (busy ||
        repository == null ||
        widget.githubClient == null ||
        !['todo', 'doing', 'done'].contains(column) ||
        _remoteColumn(shown) == column) {
      return;
    }
    setState(() => busy = true);
    try {
      final client = await widget.githubClient!();
      final number = (shown['number'] as num).toInt();
      final current = await client.issue(repository, number);
      if (_remoteColumn(current) != _remoteColumn(shown)) {
        await _recordConflict(
          repository,
          number,
          _remoteColumn(current),
          'attempted $column from ${_remoteColumn(shown)}',
        );
        if (mounted) {
          showSnack(context, 'Issue changed on GitHub; GitHub version kept');
        }
      } else {
        final labels = (current['labels'] as List? ?? [])
            .whereType<Map>()
            .map((label) => label['name'])
            .whereType<String>()
            .toList();
        final moveId = DateTime.now().toUtc().microsecondsSinceEpoch.toString();
        await _recordRepositoryMove(repository, number, moveId, 'sent', column);
        var updated = false;
        try {
          await client.updateIssueColumn(
            repository,
            number,
            column,
            labels,
            currentColumn: _remoteColumn(current),
          );
          updated = true;
          final actual = await client.issue(repository, number);
          if (mounted && repo == repository) {
            setState(
              () => remoteIssues = [
                for (final row in remoteIssues)
                  if (row['number'] == number) {...row, ...actual} else row,
              ],
            );
          }
          if (_remoteColumn(actual) != column) {
            await _recordConflict(
              repository,
              number,
              _remoteColumn(actual),
              'attempted $column; status changed during move',
            );
          }
          await _recordRepositoryMove(
            repository,
            number,
            moveId,
            'seen',
            _remoteColumn(actual),
          );
        } catch (error) {
          Map<String, dynamic> actual;
          try {
            actual = await client.issue(repository, number);
          } catch (_) {
            try {
              final rows = await client.repositoryIssues(repository);
              actual = rows.firstWhere((row) => row['number'] == number);
              if (mounted && repo == repository) {
                setState(() => remoteIssues = rows);
              }
            } catch (_) {
              await _recordUnknownMove(repository, number, column, error);
              return;
            }
          }
          await _recordConflict(
            repository,
            number,
            _remoteColumn(actual),
            updated
                ? 'move to $column could not be verified individually: $error'
                : 'move to $column failed: $error',
          );
          await _recordRepositoryMove(
            repository,
            number,
            moveId,
            'seen',
            _remoteColumn(actual),
          );
          if (mounted) {
            _showMoveResult(error, repository, number, column);
          }
        }
      }
      final rows = await client.repositoryIssues(repository);
      if (mounted && repo == repository) setState(() => remoteIssues = rows);
    } catch (e) {
      if (mounted) {
        showSnack(context, 'Could not update GitHub issue: $e');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _showMoveResult(
    Object error,
    String repository,
    int number,
    String column,
  ) {
    if (error is! GitHubManualMoveRequired) {
      showSnack(context, 'GitHub move refreshed: $error');
      return;
    }
    final instruction = switch (column) {
      'done' => 'Close the issue',
      'doing' => 'Reopen the issue if closed and add the doing label',
      _ => 'Reopen the issue if closed and remove the doing label',
    };
    showSnack(
      context,
      '$instruction on GitHub, then refresh the board.',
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

  Future<void> _recordUnknownMove(
    String repository,
    int number,
    String column,
    Object error,
  ) async {
    await _recordConflict(
      repository,
      number,
      'unknown',
      'move to $column could not be reconciled: $error; remote status unknown',
    );
    if (mounted) {
      showSnack(context, 'GitHub status unknown; refresh to reconcile');
    }
  }

  Future<void> _recordConflict(
    String repository,
    int number,
    String target,
    String detail,
  ) async {
    await appendDecisions(widget.vault.storage, 'github', [
      Decision(
        at: DateTime.now().toIso8601String(),
        device: 'github',
        item: '$repository#$number',
        source: 'issue',
        action: 'seen',
        target: target,
        context:
            'GitHub conflict: $detail${target == 'unknown' ? '' : '; GitHub won'}',
      ),
    ]);
  }

  Future<void> _recordRepositoryMove(
    String repository,
    int number,
    String id,
    String action,
    String column, {
    String source = 'repository-issue-move',
  }) async {
    await appendDecisions(widget.vault.storage, 'github', [
      Decision(
        at: DateTime.now().toIso8601String(),
        device: 'github',
        item: '$repository#$number',
        source: source,
        action: action,
        target: column,
        context: id,
      ),
    ]);
  }

  Future<void> _reconcileRepositoryMoves(
    String repository,
    List<Map<String, dynamic>> rows,
  ) async {
    const path = '$decisionsDir/github.jsonl';
    if (!await widget.vault.storage.exists(path)) return;
    final decisions = Decision.parseLog(
      await widget.vault.storage.readText(path),
    );
    final pending = <String, Decision>{};
    for (final decision in decisions) {
      if (decision.source != 'repository-issue-move' ||
          !decision.item.startsWith('$repository#') ||
          decision.context == null) {
        continue;
      }
      final key = '${decision.item}:${decision.context}';
      if (decision.action == 'sent') pending[key] = decision;
      if (decision.action == 'seen') pending.remove(key);
    }
    for (final move in pending.values) {
      final number = int.tryParse(move.item.substring(repository.length + 1));
      if (number == null) continue;
      final matches = rows.where((row) => row['number'] == number);
      if (matches.isEmpty) continue;
      final actual = _remoteColumn(matches.first);
      await _recordConflict(
        repository,
        number,
        actual,
        'interrupted move to ${move.target}; reconciled on board refresh',
      );
      await _recordRepositoryMove(
        repository,
        number,
        move.context!,
        'seen',
        actual,
      );
    }
  }

  Future<void> _reconcileLinkedMoves(
    String repository,
    int number,
    String column,
  ) async {
    const path = '$decisionsDir/github.jsonl';
    if (!await widget.vault.storage.exists(path)) return;
    final pending = <String, Decision>{};
    for (final decision in Decision.parseLog(
      await widget.vault.storage.readText(path),
    )) {
      if (decision.source != 'linked-issue-move' ||
          decision.item != '$repository#$number' ||
          decision.context == null) {
        continue;
      }
      if (decision.action == 'sent') pending[decision.context!] = decision;
      if (decision.action == 'seen') pending.remove(decision.context);
    }
    for (final move in pending.values) {
      await _recordConflict(
        repository,
        number,
        column,
        'interrupted move to ${move.target}; reconciled on board refresh',
      );
      await _recordRepositoryMove(
        repository,
        number,
        move.context!,
        'seen',
        column,
        source: 'linked-issue-move',
      );
    }
  }

  Future<void> _sync() async {
    if (busy || widget.githubClient == null) return;
    final issues = issuesForEntity(
      widget.entity.id,
      index,
    ).where((i) => i.githubNumber != null && _repo(i) != null).toList();
    if (issues.isEmpty && repo == null) return;
    setState(() => busy = true);
    try {
      final client = await widget.githubClient!();
      if (repo != null) {
        final rows = await client.repositoryIssues(repo!);
        await _reconcileRepositoryMoves(repo!, rows);
        if (mounted) setState(() => remoteIssues = rows);
      }
      for (final issue in issues) {
        final repo = _repo(issue)!;
        Map<String, dynamic> remote;
        try {
          remote = await client.issue(repo, issue.githubNumber!);
        } catch (_) {
          final rows = await client.repositoryIssues(repo);
          remote = rows.firstWhere(
            (row) => row['number'] == issue.githubNumber,
          );
        }
        final column = _remoteColumn(remote);
        if (column != issue.status) {
          if (!await widget.mutateNote(
            issue.notePath,
            (s) => setIssueStatus(s, issue, column),
          )) {
            throw StateError('Issue could not be saved');
          }
          await _recordConflict(
            repo,
            issue.githubNumber!,
            column,
            'local status ${issue.status}',
          );
        }
        await _reconcileLinkedMoves(repo, issue.githubNumber!, column);
      }
      final next = await widget.refreshIndex();
      if (mounted && next != null) index = next;
    } catch (e) {
      if (mounted) {
        showSnack(context, 'Could not sync GitHub issues: $e');
      }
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
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, field.text),
            child: const Text('Add'),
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
      tasksByEntityPath: from.tasksByEntityPath,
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
      final saved = await widget.mutateNote(widget.entity.path, (source) {
        final separator = source.isEmpty || source.endsWith('\n') ? '' : '\n';
        return '$source$separator${taskSnippet(id: id, text: text.trim())}\n';
      });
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
    } catch (e) {
      if (mounted) {
        if (added != null) {
          setState(() {
            index = withTasks(index, [
              ...index.tasks.where((t) => t.id != added),
            ]);
          });
        }
        showSnack(context, 'Could not add task: $e');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  static List<String> _labels(Map<String, dynamic> issue) => [
    for (final label in issue['labels'] as List? ?? const [])
      if (label is Map && label['name'] is String) label['name'] as String,
  ];

  String _noteTitle(String id) {
    for (final n in index.notes) {
      if (n.id == id) return n.title;
    }
    return id;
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
    final tasks = tasksForEntity(widget.entity.id, index);
    final issues = issuesForEntity(widget.entity.id, index);
    final kids = childrenByParent(index.notes)[widget.entity.id]?.length ?? 0;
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
      (tasksByStatus[taskColumn(task)] ??= []).add(task);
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
        (remoteByStatus[_remoteColumn(remote)] ??= []).add(remote);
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
      if (widget.githubClient != null)
        IconButton(
          tooltip: 'GitHub repository',
          onPressed: busy || loading ? null : _configureRepo,
          icon: const Icon(AppIcons.settings),
        ),
      if (widget.githubClient != null)
        IconButton(
          tooltip: 'Sync with GitHub',
          onPressed: busy || loading ? null : _sync,
          icon: const Icon(AppIcons.sync),
        ),
    ];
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
          : SingleChildScrollView(
              controller: _hScroll,
              scrollDirection: Axis.horizontal,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final column in columns)
                    Builder(
                      builder: (context) {
                        final matching = tasksByStatus[column] ?? <TaskRef>[];
                        final orderedIds = board.orderCards(
                          column,
                          matching.map((t) => t.id),
                        );
                        final byId = <String, TaskRef>{};
                        for (final task in matching) {
                          byId.putIfAbsent(task.id, () => task);
                        }
                        final cards = [for (final id in orderedIds) byId[id]!];
                        // An int is the drop place before that card of the
                        // whole column, a String a group's heading.
                        final entries = shown.columnEntries(cards);
                        // The tasks and issues of one column pass the same
                        // filter.
                        final columnIssues = [
                          for (final issue
                              in issuesByStatus[column] ?? <IssueRef>[])
                            if (shown.keepsIssue(
                              issue.text,
                              column,
                              tags: [_noteTitle(issue.marker)],
                            ))
                              issue,
                        ];
                        final columnRemote = [
                          for (final remote
                              in remoteByStatus[column] ??
                                  <Map<String, dynamic>>[])
                            if (shown.keepsIssue(
                              remote['title'] as String? ?? '',
                              column,
                              tags: _labels(remote),
                            ))
                              remote,
                        ];
                        Widget target(int position, {bool fill = false}) =>
                            DragTarget<Object>(
                              onWillAcceptWithDetails: (d) =>
                                  d.data is TaskRef || !busy,
                              onAcceptWithDetails: (details) {
                                final item = details.data;
                                if (item is TaskRef) {
                                  // Sorted or grouped cards have no order of
                                  // their own to change.
                                  if (shown.ordered ||
                                      taskColumn(item) != column) {
                                    _drop(item, column, position, cards);
                                  }
                                } else if (item is IssueRef) {
                                  _dropIssue(item, column);
                                } else if (item is Map<String, dynamic>) {
                                  _dropRemote(item, column);
                                }
                              },
                              builder: (context, candidates, rejected) =>
                                  Container(
                                    key: ValueKey('board-$column-$position'),
                                    height: fill
                                        ? null
                                        : (candidates.isEmpty ? 16 : 40),
                                    constraints: fill
                                        ? const BoxConstraints(minHeight: 16)
                                        : null,
                                    color: candidates.isEmpty
                                        ? Colors.transparent
                                        : Theme.of(
                                            context,
                                          ).colorScheme.primaryContainer,
                                  ),
                            );
                        return SizedBox(
                          key: ValueKey('board-column-$column'),
                          width: 260,
                          child: Padding(
                            padding: const EdgeInsets.all(kSpace8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SizedBox(
                                  height: 48,
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          boardColumnLabel(column),
                                          style: Theme.of(
                                            context,
                                          ).textTheme.titleMedium,
                                        ),
                                      ),
                                      if (column == 'todo')
                                        IconButton(
                                          key: const Key('board-add-task'),
                                          tooltip: widget.entity.path.isEmpty
                                              ? 'Open or create the page first'
                                              : 'Add task',
                                          onPressed:
                                              busy || widget.entity.path.isEmpty
                                              ? null
                                              : _addTask,
                                          icon: const Icon(Icons.add),
                                        ),
                                    ],
                                  ),
                                ),
                                if (column == 'todo' &&
                                    tasks.isEmpty &&
                                    issues.isEmpty &&
                                    remoteIssues.isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      top: kSpace8,
                                    ),
                                    child: Text(
                                      kids > 0 && widget.entity.path.isEmpty
                                          ? '$kids child page${kids == 1 ? '' : 's'}. Switch to Whiteboard to see them.'
                                          : 'No tasks yet. Tap + or write a task on '
                                                'any page that is part of '
                                                '${widget.entity.title}. Drag cards '
                                                'between columns to change status.',
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                    ),
                                  ),
                                Expanded(
                                  child: CustomScrollView(
                                    slivers: [
                                      SliverList.builder(
                                        itemCount:
                                            entries.length +
                                            columnIssues.length +
                                            columnRemote.length,
                                        itemBuilder: (context, itemIndex) {
                                          if (itemIndex < entries.length) {
                                            final entry = entries[itemIndex];
                                            if (entry is int) {
                                              return target(entry);
                                            }
                                            if (entry is String) {
                                              return BoardGroupHeading(entry);
                                            }
                                            final card = entry as TaskRef;
                                            return _draggable(
                                              data: card,
                                              feedback: Material(
                                                elevation: kBoardDragElevation,
                                                child: SizedBox(
                                                  width: 240,
                                                  child: ListTile(
                                                    title: Text(card.text),
                                                  ),
                                                ),
                                              ),
                                              childWhenDragging: const SizedBox(
                                                height: 48,
                                              ),
                                              child: Card(
                                                child: ListTile(
                                                  onTap: () =>
                                                      _editTask(card, tree),
                                                  leading: _cardPicture(card),
                                                  title: Text(card.text),
                                                  trailing:
                                                      card.runningClock != null
                                                      ? TaskClock(
                                                          showText: false,
                                                          task: card,
                                                          onOpen: () {},
                                                          onStop: (t) =>
                                                              _moveTask(
                                                                t,
                                                                'todo',
                                                              ),
                                                          timeKey: ValueKey(
                                                            'card-time-${card.id}',
                                                          ),
                                                          stopKey: ValueKey(
                                                            'card-stop-${card.id}',
                                                          ),
                                                        )
                                                      : card.clockedTotal >
                                                            Duration.zero
                                                      ? Text(
                                                          trackedTime(
                                                            card.clockedTotal,
                                                          ),
                                                          key: ValueKey(
                                                            'card-time-${card.id}',
                                                          ),
                                                          style: Theme.of(context)
                                                              .textTheme
                                                              .bodySmall
                                                              ?.copyWith(
                                                                color: Theme.of(context)
                                                                    .colorScheme
                                                                    .onSurfaceVariant,
                                                              ),
                                                        )
                                                      : null,
                                                  subtitle: _cardDetails(
                                                    card,
                                                    tree,
                                                  ),
                                                ),
                                              ),
                                            );
                                          }
                                          final issueIndex =
                                              itemIndex - entries.length;
                                          if (issueIndex <
                                              columnIssues.length) {
                                            final issue =
                                                columnIssues[issueIndex];
                                            return _draggable(
                                              data: issue,
                                              feedback: Material(
                                                child: SizedBox(
                                                  width: 240,
                                                  child: ListTile(
                                                    title: Text(
                                                      issuePreview(issue.text),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              childWhenDragging: const SizedBox(
                                                height: 48,
                                              ),
                                              child: Card(
                                                child: ListTile(
                                                  onTap:
                                                      widget.onOpenPath == null
                                                      ? null
                                                      : () =>
                                                            widget.onOpenPath!(
                                                              issue.notePath,
                                                            ),
                                                  title: Text(
                                                    issuePreview(issue.text),
                                                  ),
                                                  trailing:
                                                      issue.githubNumber ==
                                                              null &&
                                                          _repo(issue) !=
                                                              null &&
                                                          widget.githubClient !=
                                                              null
                                                      ? IconButton(
                                                          tooltip:
                                                              'Send to GitHub',
                                                          onPressed: busy
                                                              ? null
                                                              : () => _send(
                                                                  issue,
                                                                ),
                                                          icon: const Icon(
                                                            Icons.upload,
                                                          ),
                                                        )
                                                      : null,
                                                  subtitle: Wrap(
                                                    children: [
                                                      if (issue.githubNumber !=
                                                              null &&
                                                          _repo(issue) != null)
                                                        ActionChip(
                                                          label: Text(
                                                            '#${issue.githubNumber}',
                                                          ),
                                                          onPressed: () => widget
                                                              .onOpenUrl
                                                              ?.call(
                                                                'https://github.com/${_repo(issue)}/issues/${issue.githubNumber}',
                                                              ),
                                                        ),
                                                      Chip(
                                                        avatar: Icon(
                                                          iconForKind(
                                                            issue.marker,
                                                          ),
                                                        ),
                                                        label: Text(
                                                          _noteTitle(
                                                            issue.marker,
                                                          ),
                                                        ),
                                                      ),
                                                      Chip(
                                                        key: ValueKey(
                                                          'issue-source-${issue.notePath}:${issue.line}',
                                                        ),
                                                        label: Text(
                                                          _sourceTitle(
                                                            issue.notePath,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            );
                                          }
                                          final remote =
                                              columnRemote[issueIndex -
                                                  columnIssues.length];
                                          return _draggable(
                                            data: remote,
                                            feedback: Material(
                                              child: SizedBox(
                                                width: 240,
                                                child: ListTile(
                                                  title: Text(
                                                    remote['title']
                                                            as String? ??
                                                        '',
                                                  ),
                                                ),
                                              ),
                                            ),
                                            childWhenDragging: const SizedBox(
                                              height: 48,
                                            ),
                                            child: Card(
                                              child: ListTile(
                                                title: Text(
                                                  remote['title'] as String? ??
                                                      '',
                                                ),
                                                subtitle: Text(
                                                  'GitHub #${remote['number']}',
                                                ),
                                                onTap: () => widget.onOpenUrl?.call(
                                                  'https://github.com/$repo/issues/${remote['number']}',
                                                ),
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                                      SliverFillRemaining(
                                        hasScrollBody: false,
                                        child: target(cards.length, fill: true),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  IconButton(
                    key: const ValueKey('board-add-column'),
                    tooltip: 'Add column',
                    onPressed: busy ? null : _addColumn,
                    icon: const Icon(Icons.add),
                  ),
                ],
              ),
            ),
    );
  }
}
