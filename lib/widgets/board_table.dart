import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/table.dart';

import 'package:anthorum_ui/table/cell_editor.dart';
import 'package:anthorum_ui/table/table_grid.dart';
import 'package:anthorum_ui/table/board_filter.dart';
import 'board_levels.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'task_pictures.dart';

/// A board's tasks as a table, one row per task, at their levels. A cell is
/// edited where it is; the task's name and the fields without an editor of
/// their own open the task.
class BoardTable extends StatefulWidget {
  const BoardTable({
    super.key,
    required this.tree,
    required this.columns,
    required this.shown,
    required this.chips,
    required this.folds,
    required this.onOpen,
    required this.onMove,
    required this.onPickParent,
    required this.onSetField,
    required this.fields,
    required this.onAddField,
    required this.onRemoveField,
    required this.picturesOf,
    required this.readPicture,
    required this.onPictures,
  });

  /// Every task of the board.
  final TaskTree tree;

  /// The board's column ids, in order.
  final List<String> columns;
  final BoardFilterResult shown;
  final List<Widget> chips;
  final BoardFolds folds;
  final ValueChanged<TaskRef> onOpen;
  final Future<void> Function(TaskRef task, String column) onMove;
  final Future<void> Function(TaskRef task) onPickParent;

  /// The board's own fields.
  final List<TableColumn> fields;
  final VoidCallback onAddField;
  final ValueChanged<TableColumn> onRemoveField;

  /// A task's pictures; the table has a column for them once a task has one.
  final List<String> Function(TaskRef task) picturesOf;
  final PictureReader readPicture;

  /// Opens the task's pictures, or adds the first one.
  final ValueChanged<TaskRef> onPictures;

  /// Writes the priority, a date ([TaskField]) or one of [fields].
  final Future<void> Function(TaskRef task, String field, String value)
  onSetField;

  @override
  State<BoardTable> createState() => _BoardTableState();
}

class _BoardTableState extends State<BoardTable> {
  static const _progress = 'progress';

  /// The board's columns, and Cancelled: a task can always be called off.
  List<String> get _columns => {...widget.columns, 'cancelled'}.toList();

  TableData _data() {
    final tree = widget.tree;
    final data = taskTable(
      tree.tasks,
      columns: _columns,
      fields: widget.fields,
    );
    String progress(TaskRef task) {
      final (:done, :total) = tree.progressOf(task);
      return total == 0 ? '' : '$done/$total';
    }

    final pictures = tree.tasks.any((t) => widget.picturesOf(t).isNotEmpty);
    if (!tree.hasLevels && !pictures) return data;
    return TableData(
      title: data.title,
      columns: [
        data.columns.first,
        if (tree.hasLevels)
          const TableColumn(
            _progress,
            ColumnType.text,
            label: 'Done',
            readOnly: true,
          ),
        data.columns[1],
        if (pictures)
          const TableColumn(picturesField, ColumnType.text, label: 'Pictures'),
        ...data.columns.skip(2),
      ],
      rows: [
        for (final (i, row) in data.rows.indexed)
          [
            row.first,
            if (tree.hasLevels) progress(tree.tasks[i]),
            row[1],
            if (pictures) '',
            ...row.skip(2),
          ],
      ],
      canDeleteRows: false,
      fixedColumns: true,
    );
  }

  Future<void> _edit(TableData data, int row, int column, Rect cell) async {
    final task = widget.tree.tasks[row];
    final field = data.columns[column];
    if (field.name == TaskField.parent) return widget.onPickParent(task);
    if (field.name == picturesField) return widget.onPictures(task);
    final own = widget.fields.any((f) => f.name == field.name);
    if (!own &&
        !const {
          TaskField.status,
          TaskField.priority,
          TaskField.scheduled,
          TaskField.due,
        }.contains(field.name)) {
      return widget.onOpen(task);
    }
    final old = data.rows[row][column];
    final next = await editCellInPlace(
      context,
      cell: cell,
      column: field,
      value: old,
    );
    if (!mounted || next == null || next == old) return;
    if (own) return widget.onSetField(task, field.name, next);
    if (next.isEmpty) return;
    if (field.name == TaskField.status) {
      final to = _columns.where((c) => boardColumnLabel(c) == next).firstOrNull;
      if (to != null) await widget.onMove(task, to);
      return;
    }
    final date = switch (field.name) {
      TaskField.scheduled => task.scheduled,
      TaskField.due => task.due,
      _ => null,
    };
    // A time after the date is kept.
    final time = date != null && date.length > 10 ? date.substring(10) : '';
    await widget.onSetField(task, field.name, '$next$time');
  }

  Widget? _picture(TaskRef task) {
    final pictures = widget.picturesOf(task);
    if (pictures.isEmpty) return null;
    return Align(
      alignment: Alignment.centerLeft,
      child: TaskPictureThumb(
        path: pictures.first,
        more: pictures.length - 1,
        read: widget.readPicture,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tree = widget.tree;
    final shown = widget.shown;
    final data = _data();
    final place = {for (final (i, task) in tree.tasks.indexed) task: i};
    final filtered = shown.tasks.length < tree.tasks.length;
    final levels = tree.hasLevels && !shown.grouped
        ? {
            for (final row in levelRows(
              tree,
              shown.tasks,
              widget.folds,
              filtered: filtered,
            ))
              place[row.task]!: row,
          }
        : null;
    final chips = widget.chips;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (chips.isNotEmpty)
          SizedBox(
            height: kMinTapTarget,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: kSpace16),
              child: BoardChipRow(chips: chips),
            ),
          ),
        Expanded(
          child: shown.tasks.isEmpty
              ? AppEmptyState(
                  icon: Icons.table_chart_outlined,
                  title: chips.isEmpty ? 'No tasks yet' : 'No matching tasks',
                  hint: chips.isEmpty
                      ? 'Add a task in Kanban, or write one on any page of '
                            'this project.'
                      : 'Remove a filter to see more tasks.',
                )
              : TableGrid(
                  data: data,
                  order:
                      levels?.keys.toList() ??
                      [for (final task in shown.tasks) place[task]!],
                  groups: shown.grouped
                      ? [
                          for (final group in shown.groups)
                            RowGroup(group.name, [
                              for (final task in group.tasks) place[task]!,
                            ]),
                        ]
                      : null,
                  rowLines: 2,
                  firstColumnShare: levels == null ? 0.4 : 0.6,
                  lead: levels == null
                      ? null
                      : (row) => LevelLead(
                          row: levels[row]!,
                          onFold: (task) => setState(
                            () => widget.folds.toggle(task, filtered: filtered),
                          ),
                        ),
                  dimmed: (row) => levels != null && !levels[row]!.found,
                  onAddColumn: widget.onAddField,
                  cellContent: (row, column) =>
                      data.columns[column].name == picturesField
                      ? _picture(tree.tasks[row])
                      : null,
                  onHeaderLongPress: (column) {
                    final name = data.columns[column].name;
                    for (final field in widget.fields) {
                      if (field.name == name) widget.onRemoveField(field);
                    }
                  },
                  onCellClick: (row, column, cell) =>
                      _edit(data, row, column, cell),
                ),
        ),
      ],
    );
  }
}
