import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:material_ui/material_ui.dart';

import '../constants.dart';

/// What stands in a [KanbanColumn], from top to bottom.
sealed class KanbanItem {
  const KanbanItem();
}

/// A card. With [data] it can be dragged, and a screen reader gets each other
/// column that takes it as an action.
class KanbanCard extends KanbanItem {
  const KanbanCard({required this.child, this.heldChild, this.data});
  final Object? data;
  final Widget child;

  /// What the dragged card shows, when a key of [child] may not stand twice.
  final Widget? heldChild;
}

/// The place before a card: a card dropped here goes to [position].
class KanbanPlace extends KanbanItem {
  const KanbanPlace(this.position);
  final int position;
}

/// Anything else between the cards, as a group's heading.
class KanbanLine extends KanbanItem {
  const KanbanLine(this.child);
  final Widget child;
}

class KanbanColumn {
  const KanbanColumn({
    required this.id,
    required this.title,
    required this.count,
    required this.itemCount,
    required this.item,
    this.actions = const [],
    this.hint,
    this.canDrop,
    this.onDrop,
    this.endPosition,
  });

  final String id;
  final String title;

  /// The number beside the title.
  final int count;

  /// Buttons at the end of the header.
  final List<Widget> actions;

  /// Shown under the header.
  final Widget? hint;

  final int itemCount;

  /// Asked only for what is in view.
  final KanbanItem Function(BuildContext context, int index) item;

  /// Whether a card with this data may be dropped here. Null: when there is
  /// an [onDrop].
  final bool Function(Object data)? canDrop;

  /// A card was dropped at a [KanbanPlace], or with [endPosition] on the
  /// column itself.
  final void Function(Object data, int? position)? onDrop;

  /// The place after the last card, in a column whose cards the user orders;
  /// null in one where only a card of another column can be dropped.
  final int? endPosition;

  bool takes(Object data) => onDrop != null && (canDrop?.call(data) ?? true);
}

/// The one Kanban of the app: columns side by side, each with its cards. A
/// held card (at once on a computer, after a long press elsewhere) scrolls the
/// columns near an edge and drops on a column or between two cards.
class KanbanBoard extends StatefulWidget {
  const KanbanBoard({
    super.key,
    required this.columns,
    this.listKey,
    this.trailing,
    this.keepColumns = true,
    this.padding = const EdgeInsets.symmetric(horizontal: kSpace16),
  });

  final List<KanbanColumn> columns;
  final Key? listKey;

  /// After the last column.
  final Widget? trailing;
  final EdgeInsets padding;

  /// Whether a column that went out of view keeps its place in its list; off
  /// for a board that can have thousands of columns.
  final bool keepColumns;

  @override
  State<KanbanBoard> createState() => _KanbanBoardState();
}

/// What a dragged card carries: its data and the column it came from.
class _Drag {
  const _Drag(this.data, this.from);
  final Object data;
  final String from;
}

class _KanbanBoardState extends State<KanbanBoard> {
  static const _tick = Duration(milliseconds: 16);
  final _scroll = ScrollController();
  Timer? _timer;
  double _dir = 0;

  /// The column a card is held from: it stays built while the board scrolls
  /// away from it, or the drag would end without a word.
  String? _held;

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
    if (!mounted) return;
    final box = context.findRenderObject() as RenderBox;
    final x = box.globalToLocal(d.globalPosition).dx;
    _dir = x < kBoardEdgeZone
        ? -1
        : x > box.size.width - kBoardEdgeZone
        ? 1
        : 0;
    if (_dir == 0) return _stopScroll();
    _timer ??= Timer.periodic(_tick, (_) {
      if (!_scroll.hasClients) return;
      final p = _scroll.position;
      final step = kBoardEdgeSpeed * _tick.inMilliseconds / 1000;
      _scroll.jumpTo((p.pixels + _dir * step).clamp(0.0, p.maxScrollExtent));
    });
  }

  @override
  Widget build(BuildContext context) {
    final columns = widget.columns;
    final at = {for (final (i, c) in columns.indexed) c.id: i};
    // Only the columns in view: a field can have thousands of values.
    return ListView.builder(
      key: widget.listKey,
      controller: _scroll,
      scrollDirection: Axis.horizontal,
      padding: widget.padding,
      itemExtent: kBoardColumnWidth + kSpace8,
      itemCount: columns.length + (widget.trailing == null ? 0 : 1),
      findChildIndexCallback: (key) =>
          key is ValueKey<String> ? at[key.value] : null,
      itemBuilder: (context, i) => i == columns.length
          ? Align(alignment: Alignment.topLeft, child: widget.trailing)
          : _KeptColumn(
              key: ValueKey(columns[i].id),
              keep: widget.keepColumns || columns[i].id == _held,
              child: _column(context, columns[i]),
            ),
    );
  }

  Widget _target(
    KanbanColumn column, {
    Key? key,
    required bool Function(_Drag drag) accepts,
    required int? position,
    required Widget Function(BuildContext context, bool over) builder,
  }) => DragTarget<_Drag>(
    key: key,
    onWillAcceptWithDetails: (d) =>
        accepts(d.data) && column.takes(d.data.data),
    onAcceptWithDetails: (d) => column.onDrop?.call(d.data.data, position),
    builder: (context, candidates, _) =>
        builder(context, candidates.isNotEmpty),
  );

  Widget _column(BuildContext context, KanbanColumn column) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const corners = BorderRadius.all(Radius.circular(kRadiusLarge));
    final end = column.endPosition;
    return Padding(
      padding: const EdgeInsets.only(right: kSpace8, bottom: kSpace8),
      child: Stack(
        children: [
          // The room under a short column takes a card as well.
          Positioned.fill(
            child: _target(
              column,
              key: end == null ? null : ValueKey('board-${column.id}-$end'),
              accepts: (drag) => end != null || drag.from != column.id,
              position: end,
              builder: (_, over) => DecoratedBox(
                decoration: BoxDecoration(
                  color: over ? scheme.primaryContainer : null,
                  borderRadius: corners,
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),
          SizedBox(
            key: ValueKey('board-column-${column.id}'),
            width: kBoardColumnWidth,
            child: _target(
              column,
              accepts: (drag) => drag.from != column.id,
              position: end,
              builder: (context, over) => DecoratedBox(
                decoration: BoxDecoration(
                  color: over
                      ? scheme.primaryContainer
                      : scheme.surfaceContainerHigh,
                  borderRadius: corners,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _header(theme, column),
                    if (column.hint case final hint?)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          kSpace12,
                          0,
                          kSpace12,
                          kSpace12,
                        ),
                        child: hint,
                      ),
                    Flexible(
                      child: ListView.builder(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(
                          horizontal: kSpace8,
                        ),
                        itemCount: column.itemCount,
                        itemBuilder: (context, i) =>
                            switch (column.item(context, i)) {
                              final KanbanCard card => _card(column, card),
                              KanbanPlace(:final position) => _place(
                                column,
                                position,
                              ),
                              KanbanLine(:final child) => child,
                            },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _header(ThemeData theme, KanbanColumn column) => Padding(
    // A button is as high as the row with its padding.
    padding: column.actions.isEmpty
        ? const EdgeInsets.all(kSpace12)
        : const EdgeInsets.only(left: kSpace12),
    child: Row(
      children: [
        Expanded(
          child: Text(
            column.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelLarge,
          ),
        ),
        DecoratedBox(
          key: ValueKey('board-count-${column.id}'),
          decoration: BoxDecoration(
            color: theme.colorScheme.secondaryContainer,
            borderRadius: const BorderRadius.all(Radius.circular(kRadiusLarge)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: kSpace8,
              vertical: kSpace4,
            ),
            child: Text('${column.count}', style: theme.textTheme.labelSmall),
          ),
        ),
        ...column.actions,
      ],
    ),
  );

  Widget _place(KanbanColumn column, int position) => _target(
    column,
    accepts: (_) => true,
    position: position,
    builder: (context, over) => Container(
      key: ValueKey('board-${column.id}-$position'),
      height: over ? kSpace24 + kSpace16 : kSpace16,
      color: over ? Theme.of(context).colorScheme.primaryContainer : null,
    ),
  );

  Widget _card(KanbanColumn column, KanbanCard card) {
    final face = _face(card);
    final data = card.data;
    if (data == null) return face;
    final desktop = switch (defaultTargetPlatform) {
      TargetPlatform.macOS ||
      TargetPlatform.windows ||
      TargetPlatform.linux => true,
      _ => false,
    };
    final drag = _Drag(data, column.id);
    final feedback = Transform.rotate(
      key: const Key('board-drag-feedback'),
      angle: -kBoardDragTilt,
      child: SizedBox(
        width: kBoardColumnWidth - kSpace8 * 2,
        child: _face(card, held: true),
      ),
    );
    final ghost = Opacity(opacity: kBoardGhostOpacity, child: face);
    void start() => setState(() => _held = column.id);
    // A screen reader can't drag.
    return Semantics(
      customSemanticsActions: {
        for (final to in widget.columns)
          if (to.id != column.id && to.takes(data))
            CustomSemanticsAction(label: 'Move to ${to.title}'): () =>
                to.onDrop!(data, to.endPosition),
      },
      child: desktop
          ? Draggable<_Drag>(
              data: drag,
              feedback: feedback,
              childWhenDragging: ghost,
              onDragStarted: start,
              onDragUpdate: _dragUpdate,
              onDragEnd: (_) => _dragEnd(),
              child: face,
            )
          : LongPressDraggable<_Drag>(
              data: drag,
              feedback: feedback,
              childWhenDragging: ghost,
              onDragStarted: start,
              onDragUpdate: _dragUpdate,
              onDragEnd: (_) => _dragEnd(),
              child: face,
            ),
    );
  }

  Widget _face(KanbanCard card, {bool held = false}) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: kSpace8),
      child: Card(
        margin: EdgeInsets.zero,
        color: scheme.surface,
        elevation: held ? kBoardDragElevation : kElevation0,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.all(Radius.circular(kRadiusMedium)),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        child: held ? card.heldChild ?? card.child : card.child,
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
