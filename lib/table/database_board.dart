import 'dart:async';

import 'package:flutter/semantics.dart' show CustomSemanticsAction;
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

  /// The column a card is held from: it stays built while the board scrolls
  /// away from it, or the drag would end without a word.
  String? _held;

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

  void _dragEnd() {
    _stopScroll();
    if (mounted && _held != null) setState(() => _held = null);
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
    final columns = _withKept(groups);
    final at = {for (final (i, g) in columns.indexed) g.key: i};
    // Only the columns in view: a field can have thousands of values.
    return ListView.builder(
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
      itemExtent: kBoardColumnWidth + kSpace8,
      itemCount: columns.length,
      findChildIndexCallback: (key) => at[(key as ValueKey<String>).value],
      itemBuilder: (context, i) => _KeptColumn(
        key: ValueKey(columns[i].key),
        keep: columns[i].key == _held,
        child: Align(
          alignment: Alignment.topLeft,
          child: _column(context, columns[i]),
        ),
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
    // A screen reader can't drag: it gets each other column as an action.
    return Semantics(
      customSemanticsActions: {
        for (final to in _shown)
          if (to.key != group.key)
            CustomSemanticsAction(
              label: 'Move to ${to.name.isEmpty ? 'No value' : to.name}',
            ): () =>
                onMove!(row, group, to),
      },
      child: _draggable(context, group, row, card),
    );
  }

  Widget _draggable(
    BuildContext context,
    RowGroup group,
    int row,
    Widget card,
  ) {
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
      onDragStarted: () => setState(() => _held = group.key),
      onDragUpdate: _dragUpdate,
      onDragEnd: (_) => _dragEnd(),
      onDraggableCanceled: (_, _) => _dragEnd(),
      onDragCompleted: _dragEnd,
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

/// A column that stays built while [keep], also out of view.
class _KeptColumn extends StatefulWidget {
  const _KeptColumn({super.key, required this.keep, required this.child});
  final bool keep;
  final Widget child;

  @override
  State<_KeptColumn> createState() => _KeptColumnState();
}

class _KeptColumnState extends State<_KeptColumn>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => widget.keep;

  @override
  void didUpdateWidget(_KeptColumn old) {
    super.didUpdateWidget(old);
    if (old.keep != widget.keep) updateKeepAlive();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// What a dragged card carries: its row and the column it came from.
class _Drag {
  const _Drag(this.row, this.from);
  final int row;
  final RowGroup from;
}
