import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';

import 'constants.dart';
import 'task_fields.dart';

/// Edit sheet for one task: text, status, priority, due date, Open note (W67.A2-18).
class TaskEditSheet extends StatefulWidget {
  const TaskEditSheet({
    super.key,
    required this.task,
    required this.onSetText,
    required this.onSetStatus,
    required this.onSetField,
    this.onOpenNote,
  });
  final TaskRef task;
  final Future<void> Function(TaskRef task, String text) onSetText;
  final Future<void> Function(TaskRef task, String status) onSetStatus;
  final Future<void> Function(TaskRef task, String field, String value)
  onSetField;
  final VoidCallback? onOpenNote;

  @override
  State<TaskEditSheet> createState() => _TaskEditSheetState();
}

class _TaskEditSheetState extends State<TaskEditSheet> {
  late final TextEditingController _text;
  late final TextEditingController _due;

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
    await navigator.maybePop();
  }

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
          TextField(
            key: const Key('task-edit-due'),
            controller: _due,
            decoration: const InputDecoration(
              border: kFieldBorder,
              hintText: 'YYYY-MM-DD',
            ),
          ),
          const SizedBox(height: kSpace16),
          Text('Priority'),
          Wrap(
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
          Text('Status'),
          Wrap(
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
