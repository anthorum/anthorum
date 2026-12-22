import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/table.dart' show TableColumn, taskFieldValue;

import 'app_icons.dart';
import 'constants.dart';
import 'ds/library_toolbar.dart';
import 'ds/property_field.dart';
import 'task_fields.dart';
import 'task_pictures.dart';

/// Edit sheet for one task: text, status, priority, due date, Open note (W67.A2-18).
class TaskEditSheet extends StatefulWidget {
  const TaskEditSheet({
    super.key,
    required this.task,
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
  final Future<void> Function(TaskRef task, String text) onSetText;
  final Future<void> Function(TaskRef task, String status) onSetStatus;
  final Future<void> Function(TaskRef task, String field, String value)
  onSetField;
  final VoidCallback? onOpenNote;

  /// The task this one is under.
  final TaskRef? parent;

  /// Asks for another parent; null when nothing was chosen. Without it the
  /// sheet has no Parent field.
  final Future<TaskRef?> Function()? onPickParent;
  final Future<void> Function(TaskRef task, TaskRef? parent)? onSetParent;

  /// The board's own fields; a change is written at once.
  final List<TableColumn> fields;
  final Future<void> Function(TaskRef task, String key, String value)?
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
  late String _files = '${widget.task.properties['files'] ?? ''}';
  bool _editFiles = false;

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

  Future<void> _save() async {
    final navigator = Navigator.of(context);
    final text = _text.text.trim();
    final due = _due.text;
    if (text.isNotEmpty && text != widget.task.text) {
      await widget.onSetText(widget.task, text);
    }
    if (due != (widget.task.due ?? '')) {
      await widget.onSetField(widget.task, 'due', due.isEmpty ? 'none' : due);
    }
    if (_parent != widget.parent) {
      await widget.onSetParent?.call(widget.task, _parent);
    }
    await navigator.maybePop();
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
    final files = parseTaskFiles(_files);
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
    value: field.name == 'files' ? _files : taskFieldValue(widget.task, field),
    onChanged: (value) {
      if (field.name == 'files') {
        setState(() {
          _files = value;
          _editFiles = false;
        });
      }
      widget.onSetOwnField?.call(widget.task, field.name, value);
    },
  );

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: Padding(
      padding: const EdgeInsets.all(kSpace16),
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
            decoration: const InputDecoration(
              border: kFieldBorder,
              labelText: 'Due',
              hintText: 'YYYY-MM-DD',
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
                  key: Key('task-edit-priority-$priority'),
                  label: Text(priority),
                  selected: widget.task.priority == priority,
                  onSelected: (_) {
                    if (priority != widget.task.priority) {
                      widget.onSetField(widget.task, 'priority', priority);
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
              for (final status in taskStatuses)
                ChoiceChip(
                  key: Key('task-edit-status-$status'),
                  label: Text(status),
                  selected: widget.task.status == status,
                  onSelected: (_) {
                    if (status != widget.task.status) {
                      widget.onSetStatus(widget.task, status);
                    }
                  },
                ),
            ],
          ),
          for (final field in widget.fields)
            if (field.name != 'files') _ownField(field),
          const SizedBox(height: kSpace16),
          FilledButton(
            key: const Key('task-edit-save'),
            onPressed: _save,
            child: const Text('Save'),
          ),
          if (widget.onOpenNote != null)
            TextButton(
              key: const Key('task-edit-open-note'),
              onPressed: widget.onOpenNote,
              child: const Text('Open note'),
            ),
        ],
      ),
    ),
  );
}
