import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/table.dart' show TableColumn, taskFieldValue;

import '../controlled_editor.dart' show localTime;
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/date_format.dart' show isoDay;
import 'package:anthorum_ui/ds/library_toolbar.dart';
import 'package:anthorum_ui/ds/property_field.dart';
import 'task_fields.dart';
import 'task_pictures.dart';

// Frame: task_edit_sheet, task_edit_dialog
/// Edit sheet for one task: text, status, priority, due date, Open note (W67.A2-18).
class TaskEditSheet extends StatefulWidget {
  const TaskEditSheet({
    super.key,
    required this.task,
    this.columns = const ['backlog', 'todo', 'doing', 'review', 'done'],
    this.dialog = false,
    required this.onSetText,
    required this.onSetStatus,
    required this.onSetField,
    this.onOpenNote,
    this.parent,
    this.onPickParent,
    this.onSetParent,
    this.fields = const [],
    this.onSetOwnField,
    this.onOpenFile,
    this.pictures = const [],
    this.readPicture,
    this.onAddPictures,
    this.onOpenPicture,
  });
  final TaskRef task;
  final List<String> columns;
  final bool dialog;

  /// These answer false when nothing was written: the form then stays open.
  final Future<Object?> Function(TaskRef task, String text) onSetText;
  final Future<void> Function(TaskRef task, String status) onSetStatus;
  final Future<Object?> Function(TaskRef task, String field, String value)
  onSetField;
  final VoidCallback? onOpenNote;

  /// The task this one is under.
  final TaskRef? parent;

  /// Asks for another parent; null when nothing was chosen. Without it the
  /// sheet has no Parent field.
  final Future<TaskRef?> Function()? onPickParent;
  final Future<Object?> Function(TaskRef task, TaskRef? parent)? onSetParent;

  /// The board's own fields, saved with the rest of the form.
  final List<TableColumn> fields;
  final Future<Object?> Function(TaskRef task, String key, String value)?
  onSetOwnField;

  /// Opens a file of the task's `files`; without it they are only listed.
  final ValueChanged<TaskFile>? onOpenFile;

  /// The task's pictures; without [readPicture] the sheet has none.
  final List<String> pictures;
  final PictureReader? readPicture;
  final VoidCallback? onAddPictures;
  final ValueChanged<int>? onOpenPicture;

  @override
  State<TaskEditSheet> createState() => _TaskEditSheetState();
}

class _TaskEditSheetState extends State<TaskEditSheet> {
  late final TextEditingController _text;
  late final TextEditingController _due;
  late TaskRef? _parent = widget.parent;
  final _draft = <String, String>{};
  bool _saving = false;
  String? _dueError;
  bool _editFiles = false;
  late String _column = taskColumn(widget.task);
  late String _priority = widget.task.priority;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(text: widget.task.text);
    _due = TextEditingController(text: widget.task.due ?? '');
  }

  @override
  void dispose() {
    _text.dispose();
    _due.dispose();
    super.dispose();
  }

  /// The typed due date as the note keeps it: '' for none, null when it is no
  /// date. Takes the words the task popup takes ("tomorrow", "+3d").
  String? _typedDue() {
    final typed = _due.text.trim();
    if (typed.isEmpty || typed == (widget.task.due ?? '')) return typed;
    if (typed.toLowerCase() == 'none') return '';
    final date = parseDateWords(
      typed.replaceFirstMapped(
        RegExp(r'^(\d{4}-\d{2}-\d{2})T(\d{2}:\d{2})$'),
        (match) => '${match[1]} ${match[2]}',
      ),
      DateTime.now(),
    ).firstOrNull;
    if (date == null) return null;
    return date.hour == 0 && date.minute == 0
        ? isoDay(date)
        : '${isoDay(date)}T${localTime(date)}';
  }

  Future<void> _save() async {
    if (_saving) return;
    final due = _typedDue();
    if (due == null) {
      setState(() => _dueError = 'Not a date. Try 2027-01-31 or tomorrow.');
      return;
    }
    _saving = true;
    // PropertyField commits its text on focus loss, including a tap on Save.
    FocusManager.instance.primaryFocus?.unfocus();
    await Future<void>.value();
    if (!mounted) return;
    final navigator = Navigator.of(context);
    final form = widget;
    final task = form.task;
    final text = _text.text.trim();
    final priority = _priority;
    final parent = _parent;
    final changes = {
      for (final field in form.fields)
        if (_draft[field.name] case final value?)
          if (value != taskFieldValue(task, field)) field.name: value,
    };
    // One after the other: all of them write the same page.
    final writes = <Future<Object?>? Function()>[
      if (priority != task.priority)
        () => form.onSetField(task, 'priority', priority),
      if (text.isNotEmpty && text != task.text.trim())
        () => form.onSetText(task, text),
      if (due != (task.due ?? ''))
        () => form.onSetField(task, 'due', due.isEmpty ? 'none' : due),
      if (parent != form.parent) () => form.onSetParent?.call(task, parent),
      for (final MapEntry(:key, :value) in changes.entries)
        () => form.onSetOwnField?.call(task, key, value),
    ];
    for (final write in writes) {
      if (await write() == false) {
        // The board said so; what was typed is still here for another try.
        _saving = false;
        return;
      }
    }
    // Last and without waiting: the board shows the move at once and tells
    // when it fails, but its write ends only with the next scan.
    if (_column != taskColumn(task)) {
      unawaited(form.onSetStatus(task, _column));
    }
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      await navigator.maybePop();
    }
  }

  Future<void> _pickDue() async {
    final current = _typedDue() ?? '';
    final day = current.split('T').first;
    final date = await pickDateValue(context, day);
    if (date != null && mounted) {
      setState(() {
        _dueError = null;
        // A time stays.
        _due.text = date + current.substring(day.length);
      });
    }
  }

  Future<void> _pickParent() async {
    final picked = await widget.onPickParent!();
    if (picked != null && mounted) setState(() => _parent = picked);
  }

  TableColumn? _own(String name) =>
      widget.fields.where((field) => field.name == name).firstOrNull;

  /// What makes the task done and the files it touches. A board's own field
  /// of the same name is the one listing of its value.
  List<Widget> _workNotes(BuildContext context) {
    final doneWhen = '${widget.task.properties['done-when'] ?? ''}'.trim();
    final files = parseTaskFiles(
      _draft['files'] ?? '${widget.task.properties['files'] ?? ''}',
    );
    final field = _own('files');
    final editing = field != null && (_editFiles || files.isEmpty);
    return [
      if (doneWhen.isNotEmpty && _own('done-when') == null) ...[
        Text('Done when', style: Theme.of(context).textTheme.titleSmall),
        Text(
          doneWhen,
          key: const Key('task-edit-done-when'),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: kSpace16),
      ],
      if (editing) ...[
        _ownField(field),
        const SizedBox(height: kSpace16),
      ] else if (files.isNotEmpty) ...[
        FilterChipRow(
          rowKey: const Key('task-edit-files'),
          chips: [
            for (final file in files)
              ActionChip(
                key: ValueKey('task-file-${file.path}'),
                avatar: const Icon(
                  Icons.insert_drive_file_outlined,
                  size: kIconSmall,
                ),
                label: Text(
                  '${file.path.split('/').last}'
                  '${file.decl == null ? '' : '#${file.decl}'}',
                ),
                tooltip: file.path,
                onPressed: widget.onOpenFile == null
                    ? null
                    : () => widget.onOpenFile!(file),
              ),
          ],
          trailing: field == null
              ? null
              : IconButton(
                  key: const Key('task-edit-files-change'),
                  tooltip: 'Edit files',
                  onPressed: () => setState(() => _editFiles = true),
                  icon: const Icon(AppIcons.edit),
                ),
        ),
        const SizedBox(height: kSpace16),
      ],
    ];
  }

  Widget _pictures(PictureReader read) => widget.pictures.isEmpty
      ? Align(
          alignment: Alignment.centerLeft,
          child: ActionChip(
            key: const Key('task-edit-add-picture'),
            avatar: const Icon(AppIcons.photoImport, size: kIconSmall),
            label: const Text('Add picture'),
            onPressed: widget.onAddPictures,
          ),
        )
      : FilterChipRow(
          rowKey: const Key('task-edit-pictures'),
          chips: [
            for (final (i, path) in widget.pictures.indexed)
              TaskPictureThumb(
                key: ValueKey('task-picture-$path'),
                path: path,
                read: read,
                onTap: () => widget.onOpenPicture?.call(i),
              ),
          ],
          trailing: IconButton(
            key: const Key('task-edit-add-picture'),
            tooltip: 'Add picture',
            onPressed: widget.onAddPictures,
            icon: const Icon(AppIcons.photoImport),
          ),
        );

  Widget _ownField(TableColumn field) => PropertyField(
    key: Key('task-edit-field-${field.name}'),
    column: field,
    value: _draft[field.name] ?? taskFieldValue(widget.task, field),
    onChanged: (value) => setState(() {
      _draft[field.name] = value;
      if (field.name == 'files') _editFiles = false;
    }),
  );

  @override
  Widget build(BuildContext context) => widget.dialog
      ? AlertDialog(
          title: const Text('Edit task'),
          constraints: const BoxConstraints.tightFor(width: 520),
          content: _body(),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('task-edit-save'),
              onPressed: _save,
              child: const Text('Save'),
            ),
          ],
        )
      : AppSheet.body(title: 'Edit task', child: _body());

  Widget _body() => SingleChildScrollView(
    child: Padding(
      // Room for the first field's label, which stands on its border.
      padding: widget.dialog
          ? const EdgeInsets.only(top: kSpace8)
          : const EdgeInsets.symmetric(vertical: kSpace8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('task-edit-text'),
            controller: _text,
            decoration: const InputDecoration(
              border: kFieldBorder,
              labelText: 'Task',
            ),
          ),
          const SizedBox(height: kSpace16),
          if (widget.readPicture case final read?) ...[
            _pictures(read),
            const SizedBox(height: kSpace16),
          ],
          ..._workNotes(context),
          TextField(
            key: const Key('task-edit-due'),
            controller: _due,
            onChanged: (_) {
              if (_dueError != null) setState(() => _dueError = null);
            },
            decoration: InputDecoration(
              border: kFieldBorder,
              labelText: 'Due',
              hintText: 'YYYY-MM-DD',
              errorText: _dueError,
              errorMaxLines: 2,
              suffixIcon: IconButton(
                tooltip: 'Choose due date',
                onPressed: _pickDue,
                icon: const Icon(AppIcons.calendarEvent),
              ),
            ),
          ),
          const SizedBox(height: kSpace16),
          if (widget.onPickParent != null) ...[
            InkWell(
              key: const Key('task-edit-parent'),
              onTap: _pickParent,
              child: InputDecorator(
                isEmpty: _parent == null,
                decoration: InputDecoration(
                  border: kFieldBorder,
                  labelText: 'Parent',
                  suffixIcon: _parent == null
                      ? const Icon(Icons.arrow_drop_down)
                      : IconButton(
                          tooltip: 'No parent',
                          onPressed: () => setState(() => _parent = null),
                          icon: const Icon(AppIcons.close),
                        ),
                ),
                child: Text(
                  _parent?.text ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
            ),
            const SizedBox(height: kSpace16),
          ],
          Text('Priority', style: Theme.of(context).textTheme.titleSmall),
          Wrap(
            spacing: kSpace8,
            children: [
              for (final priority in taskPriorities)
                ChoiceChip(
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  visualDensity: VisualDensity.standard,
                  key: Key('task-edit-priority-$priority'),
                  label: Text(taskWord(priority)),
                  selected: _priority == priority,
                  onSelected: (_) {
                    if (priority != _priority) {
                      setState(() => _priority = priority);
                    }
                  },
                ),
            ],
          ),
          const SizedBox(height: kSpace16),
          Text('Status', style: Theme.of(context).textTheme.titleSmall),
          Wrap(
            spacing: kSpace8,
            children: [
              for (final status in [
                ...widget.columns.where((c) => c != 'cancelled'),
                'cancelled',
              ])
                ChoiceChip(
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  visualDensity: VisualDensity.standard,
                  key: Key('task-edit-status-$status'),
                  label: Text(boardColumnLabel(status)),
                  selected: _column == status,
                  onSelected: (_) {
                    if (status != _column) {
                      setState(() => _column = status);
                    }
                  },
                ),
            ],
          ),
          for (final field in widget.fields)
            if (field.name != 'files') _ownField(field),
          const SizedBox(height: kSpace16),
          if (!widget.dialog)
            FilledButton(
              key: const Key('task-edit-save'),
              onPressed: _save,
              child: const Text('Save'),
            ),
          if (widget.onOpenNote != null)
            TextButton(
              key: const Key('task-edit-open-note'),
              onPressed: widget.onOpenNote,
              child: const Text('Open page'),
            ),
        ],
      ),
    ),
  );
}
