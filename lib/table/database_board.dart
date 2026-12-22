import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/table.dart';

import '../widgets/constants.dart';
import '../widgets/ds/app_empty_state.dart';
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
  static const _tick = Duration(milliseconds: 16);
  final _scroll = ScrollController();
  Timer? _timer;
  double _dir = 0;

  /// The columns drawn last time: one that loses its last card stays, count 0.
  List<RowGroup> _shown = const [];

  TableData get data => widget.data;
  List<TableColumn> get fields => widget.fields;
  ValueChanged<int> get onOpen => widget.onOpen;
  bool Function(int row)? get canMove => widget.canMove;
  void Function(int row, RowGroup from, RowGroup to)? get onMove =>
      widget.onMove;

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
  void dispose() {
    _timer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _stopScroll() {
    _timer?.cancel();
    _timer = null;
  }

  /// Scrolls sideways while a held card is within [kBoardEdgeZone] of an edge.
  void _dragUpdate(DragUpdateDetails d) {
    final box = context.findRenderObject() as RenderBox;
    final x = box.globalToLocal(d.globalPosition).dx;
    final dir = x < kBoardEdgeZone
        ? -1.0
        : x > box.size.width - kBoardEdgeZone
        ? 1.0
        : 0.0;
    _dir = dir;
    if (dir == 0) return _stopScroll();
    _timer ??= Timer.periodic(_tick, (_) {
      if (!_scroll.hasClients) return;
      final p = _scroll.position;
      final step = kBoardEdgeSpeed * _tick.inMilliseconds / 1000;
      _scroll.jumpTo((p.pixels + _dir * step).clamp(0.0, p.maxScrollExtent));
    });
  }

  @override
  Widget build(BuildContext context) {
    final groups = widget.groups;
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
    return SingleChildScrollView(
      key: const Key('database-board'),
      controller: _scroll,
      scrollDirection: Axis.horizontal,
      // Room under the columns for the floating New button.
      padding: const EdgeInsets.fromLTRB(
        kSpace16,
        0,
        kSpace16,
        kMinTapTarget + kSpace16 * 2,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [for (final g in _withKept(groups)) _column(context, g)],
      ),
    );
  }

  Widget _column(BuildContext context, RowGroup group) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: kSpace8, bottom: kSpace8),
      child: SizedBox(
        key: Key('board-column-${group.key}'),
        width: kBoardColumnWidth,
        child: DragTarget<_Drag>(
          onWillAcceptWithDetails: (d) =>
              onMove != null && d.data.from.key != group.key,
          onAcceptWithDetails: (d) =>
              onMove?.call(d.data.row, d.data.from, group),
          builder: (context, candidates, _) => DecoratedBox(
            decoration: BoxDecoration(
              color: candidates.isEmpty
                  ? scheme.surfaceContainerHigh
                  : scheme.primaryContainer,
              borderRadius: const BorderRadius.all(
                Radius.circular(kRadiusLarge),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.all(kSpace12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          group.name.isEmpty ? 'No value' : group.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelLarge,
                        ),
                      ),
                      DecoratedBox(
                        key: Key('board-count-${group.key}'),
                        decoration: BoxDecoration(
                          color: scheme.secondaryContainer,
                          borderRadius: const BorderRadius.all(
                            Radius.circular(kRadiusLarge),
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: kSpace8,
                            vertical: kSpace4,
                          ),
                          child: Text(
                            '${group.rows.length}',
                            style: theme.textTheme.labelSmall,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(horizontal: kSpace8),
                    itemCount: group.rows.length,
                    itemBuilder: (_, i) => _card(context, group, group.rows[i]),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _card(BuildContext context, RowGroup group, int row) {
    final card = _cardBody(context, group, row);
    if (onMove == null || canMove?.call(row) != true) return card;
    return LongPressDraggable<_Drag>(
      data: _Drag(row, group),
      feedback: Transform.rotate(
        key: const Key('board-drag-feedback'),
        angle: -kBoardDragTilt,
        child: SizedBox(
          width: kBoardColumnWidth - kSpace8 * 2,
          child: _cardBody(context, group, row, feedback: true),
        ),
      ),
      onDragUpdate: _dragUpdate,
      onDragEnd: (_) => _stopScroll(),
      onDraggableCanceled: (_, _) => _stopScroll(),
      onDragCompleted: _stopScroll,
      childWhenDragging: Opacity(opacity: kBoardGhostOpacity, child: card),
      child: card,
    );
  }

  Widget _cardBody(
    BuildContext context,
    RowGroup group,
    int row, {
    bool feedback = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: kSpace8),
      child: Material(
        color: scheme.surface,
        elevation: feedback ? kBoardDragElevation : kElevation0,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.all(Radius.circular(kRadiusMedium)),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        child: RecordCard(
          key: feedback ? null : Key('board-card-${group.key}-$row'),
          title: data.rows[row].first,
          fields: [
            for (final col in fields)
              (column: col, value: data.rows[row][data.columns.indexOf(col)]),
          ],
          locked: data.isLocked(row),
          stacked: true,
          picture: widget.pictureOf?.call(row),
          onTap: () => onOpen(row),
        ),
      ),
    );
  }
}

/// What a dragged card carries: its row and the column it came from.
class _Drag {
  const _Drag(this.row, this.from);
  final int row;
  final RowGroup from;
}
