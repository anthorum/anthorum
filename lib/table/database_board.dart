import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/table.dart';

import '../widgets/constants.dart';
import '../widgets/ds/app_empty_state.dart';
import '../widgets/ds/kanban.dart';
import '../widgets/ds/record_card.dart';

/// The records of a database as columns: one per group of the view's group
/// field, in the given order.
class DatabaseBoard extends StatefulWidget {
  const DatabaseBoard({
    super.key,
    required this.data,
    required this.groups,
    this.groupField,
    required this.fields,
    required this.onOpen,
    this.onChooseGroup,
    this.canMove,
    this.onMove,
    this.pictureOf,
  });

  /// A small picture before a card's title.
  final Widget Function(int row)? pictureOf;

  final TableData data;

  /// One column per group; null when the view has no group field.
  final List<RowGroup>? groups;

  /// The field the groups come from; a different one forgets the columns kept for the old one.
  final String? groupField;

  /// The fields a card shows under its title (the first column is the title).
  final List<TableColumn> fields;

  /// A tap on the card of this row.
  final ValueChanged<int> onOpen;

  /// Opens the choice of a group field: the button of the empty state.
  final VoidCallback? onChooseGroup;

  /// Whether the card of [row] may be dragged to another column. Null: no card moves.
  final bool Function(int row)? canMove;

  /// The card of [row] was dropped on another column.
  final void Function(int row, RowGroup from, RowGroup to)? onMove;

  @override
  State<DatabaseBoard> createState() => _DatabaseBoardState();
}

class _DatabaseBoardState extends State<DatabaseBoard> {
  /// The columns drawn last time: one that loses its last card stays, count 0.
  List<RowGroup> _shown = const [];

  @override
  void didUpdateWidget(DatabaseBoard old) {
    super.didUpdateWidget(old);
    if (old.groupField != widget.groupField) _shown = const [];
  }

  List<RowGroup> _withKept(List<RowGroup> groups) {
    final out = [...groups];
    final keys = {for (final g in groups) g.key};
    for (var i = 0; i < _shown.length; i++) {
      if (keys.add(_shown[i].key)) {
        out.insert(
          i.clamp(0, out.length),
          RowGroup(_shown[i].name, const [], key: _shown[i].key),
        );
      }
    }
    _shown = out;
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final groups = widget.groups, onMove = widget.onMove;
    if (groups == null) {
      _shown = const [];
      return AppEmptyState(
        key: const Key('database-board'),
        icon: Icons.view_week,
        title: 'Choose a field to group by',
        hint: 'Pick any field: each of its values becomes a column.',
        primaryAction: widget.onChooseGroup == null
            ? null
            : FilledButton.tonal(
                onPressed: widget.onChooseGroup,
                child: const Text('Group by…'),
              ),
      );
    }
    return KanbanBoard(
      listKey: const Key('database-board'),
      keepColumns: false,
      // Room under the columns for the floating New button.
      padding: const EdgeInsets.fromLTRB(
        kSpace16,
        0,
        kSpace16,
        kMinTapTarget + kSpace16 * 2,
      ),
      columns: [
        for (final group in _withKept(groups))
          KanbanColumn(
            id: group.key,
            title: group.name.isEmpty ? 'No value' : group.name,
            count: group.rows.length,
            itemCount: group.rows.length,
            item: (_, i) => _card(group, group.rows[i]),
            onDrop: onMove == null
                ? null
                : (data, _) {
                    final (row, from) = data as (int, RowGroup);
                    onMove(row, from, group);
                  },
          ),
      ],
    );
  }

  KanbanItem _card(RowGroup group, int row) => KanbanCard(
    data: widget.onMove != null && widget.canMove?.call(row) == true
        ? (row, group)
        : null,
    child: _record(row, key: Key('board-card-${group.key}-$row')),
    heldChild: _record(row),
  );

  Widget _record(int row, {Key? key}) => RecordCard(
    key: key,
    title: widget.data.rows[row].first,
    fields: [
      for (final col in widget.fields)
        (
          column: col,
          value: widget.data.rows[row][widget.data.columns.indexOf(col)],
        ),
    ],
    locked: widget.data.isLocked(row),
    stacked: true,
    picture: widget.pictureOf?.call(row),
    onTap: () => widget.onOpen(row),
  );
}
