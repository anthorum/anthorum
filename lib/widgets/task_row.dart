// Surface: libraryTasks
import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart' show isOpenLoan;
import 'package:anthorum_core/models.dart';
import 'task_chip_strip.dart';
import 'task_fields.dart';

IconData taskStatusIcon(String status) => switch (status) {
  'doing' => Icons.timelapse,
  'done' => Icons.check_box,
  'cancelled' => Icons.disabled_by_default_outlined,
  _ => Icons.check_box_outline_blank,
};

class TaskRow extends StatefulWidget {
  const TaskRow({
    super.key,
    required this.task,
    required this.onOpenPath,
    this.onSetStatus,
    this.onSetField,
    this.subtitle,
    this.compact = false,
  });
  final TaskRef task;
  final ValueChanged<String> onOpenPath;
  final Future<void> Function(TaskRef, String)? onSetStatus;
  final Future<void> Function(TaskRef, String, String)? onSetField;
  final String? subtitle;
  // Inside a page (journal read view): tight row, chips only for set fields.
  final bool compact;

  @override
  State<TaskRow> createState() => _TaskRowState();
}

class _TaskRowState extends State<TaskRow> {
  LocalHistoryEntry? _menuHistory;
  late final _menu = ContextMenuController(
    onRemove: () {
      final history = _menuHistory;
      _menuHistory = null;
      history?.remove();
    },
  );
  TaskRef get task => widget.task;
  Future<void> Function(TaskRef, String)? get onSetStatus => widget.onSetStatus;
  Future<void> Function(TaskRef, String, String)? get onSetField =>
      widget.onSetField;
  @override
  void dispose() {
    _menu.remove();
    super.dispose();
  }

  void _statusMenu(BuildContext context, Offset position) =>
      _field(context, 'status', position & const Size(1, 1));

  void _field(BuildContext context, String field, Rect anchor) {
    if (field == 'status' ? onSetStatus == null : onSetField == null) return;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    var bounds = Offset.zero & overlay.size;
    final body = Scaffold.maybeOf(context)?.widget.body;
    context.visitAncestorElements((element) {
      if (element.widget != body) return true;
      final box = element.findRenderObject()! as RenderBox;
      bounds = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
      return false;
    });
    _menu.remove();
    _menuHistory = LocalHistoryEntry(onRemove: _menu.remove);
    ModalRoute.of(context)?.addLocalHistoryEntry(_menuHistory!);
    _menu.show(
      context: context,
      contextMenuBuilder: (context) => Stack(
        children: [
          Positioned.fill(
            child: Semantics(
              label: 'Close menu',
              child: GestureDetector(
                onTap: _menu.remove,
                behavior: HitTestBehavior.opaque,
              ),
            ),
          ),
          TaskFieldPopup(
            field: field,
            anchor: anchor,
            bounds: bounds,
            onCalendar: _menu.remove,
            onPicked: (value) {
              _menu.remove();
              unawaited(
                field == 'status'
                    ? onSetStatus!(task, value)
                    : onSetField!(task, field, value),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _status(BuildContext context) => MergeSemantics(
    // a screen reader hears the task and its state, not an unnamed button
    // (persona night N-004); the hold and the tooltip belong to it, or the row
    // beside it loses its name
    child: Tooltip(
      message: isOpenLoan(task) ? 'Returned' : 'Task status',
      triggerMode: TooltipTriggerMode.manual,
      child: GestureDetector(
        onLongPressStart: onSetStatus == null
            ? null
            : (details) => _statusMenu(context, details.globalPosition),
        child: Semantics(
          label: task.text,
          checked: task.status == 'done',
          value: switch (task.status) {
            'doing' => 'in progress',
            'cancelled' => 'cancelled',
            _ => null,
          },
          child: IconButton(
            visualDensity: widget.compact ? VisualDensity.compact : null,
            onPressed: onSetStatus == null
                ? null
                : () => unawaited(
                    onSetStatus!(task, task.status == 'done' ? 'todo' : 'done'),
                  ),
            // Icons, not ☑ glyphs: Android draws those as colour emoji.
            icon: Icon(taskStatusIcon(task.status)),
          ),
        ),
      ),
    ),
  );

  Text _title() => Text(
    task.text,
    style: task.status == 'cancelled' || task.status == 'done'
        ? const TextStyle(decoration: TextDecoration.lineThrough)
        : null,
  );

  // Only fields with a value show (persona night N-012: empty flag, clock
  // and repeat icons took a row under every task). The strip's one "more"
  // chip sets the others.
  Widget _strip() => Builder(
    builder: (context) => TaskChipStrip(
      task: task,
      showFieldsMenu: onSetField != null && !widget.compact,
      onCommand: (field) async {
        final box = context.findRenderObject()! as RenderBox;
        final anchor = box.localToGlobal(Offset.zero) & box.size;
        // What an extension's chip says is not a field: its task has the rest.
        if (!const {
          'fields',
          'status',
          'priority',
          'due',
          'scheduled',
          'repeat',
        }.contains(field)) {
          return widget.onOpenPath(task.notePath);
        }
        if (field != 'fields') return _field(context, field, anchor);
        final overlay =
            Overlay.of(context).context.findRenderObject()! as RenderBox;
        final picked = await showMenu<String>(
          context: context,
          position: RelativeRect.fromRect(anchor, Offset.zero & overlay.size),
          items: [
            if (task.due == null)
              const PopupMenuItem(value: 'due', child: Text('Due date')),
            if (task.scheduled == null)
              const PopupMenuItem(value: 'scheduled', child: Text('Scheduled')),
            if (task.priority == 'normal')
              const PopupMenuItem(value: 'priority', child: Text('Priority')),
            if (task.recurrence == null)
              const PopupMenuItem(value: 'repeat', child: Text('Repeat')),
            if (onSetStatus != null)
              const PopupMenuItem(value: 'remove', child: Text('Remove task')),
          ],
        );
        if (picked == 'remove') {
          unawaited(onSetStatus!(task, taskRemoveStatus));
          return;
        }
        if (picked != null && context.mounted) _field(context, picked, anchor);
      },
    ),
  );

  @override
  Widget build(BuildContext context) => widget.compact
      ? InkWell(
          onTap: () => widget.onOpenPath(task.notePath),
          child: Row(
            children: [
              _status(context),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [_title(), _strip()],
                ),
              ),
            ],
          ),
        )
      : ListTile(
          leading: _status(context),
          title: _title(),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.subtitle != null && widget.subtitle!.isNotEmpty)
                Text(widget.subtitle!),
              _strip(),
            ],
          ),
          onTap: () => widget.onOpenPath(task.notePath),
        );
}
