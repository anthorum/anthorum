import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/table.dart';

import 'package:anthorum_ui/table/board_filter.dart';
import 'board_levels.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'package:anthorum_ui/ds/library_toolbar.dart';
import 'package:anthorum_ui/ds/zoom_menu.dart';
import 'package:anthorum_ui/desktop.dart';
import 'package:anthorum_ui/date_format.dart';

/// Timeline zoom: how wide one day is and what the header labels.
enum GanttZoom { week, month, quarter }

extension on GanttZoom {
  double get dayWidth => switch (this) {
    GanttZoom.week => 24,
    GanttZoom.month => 16,
    GanttZoom.quarter => 6,
  };
  String get label => switch (this) {
    GanttZoom.week => 'Week',
    GanttZoom.month => 'Month',
    GanttZoom.quarter => 'Quarter',
  };
}

/// A line of the chart: the header of a section, or a task at its level.
typedef _Row = ({String? header, LevelRow? task});

_Row _headerRow(String name) => (header: name, task: null);

/// A Gantt view of a board's tasks: one bar per task from `scheduled` to
/// `due`, grouped by board column, or by their parents when tasks have one
/// (levels that fold, see [TaskTree]), with a today line, zoom, drag to move or
/// stretch (followers are pushed) and a tray of tasks without dates.
/// Text stays the master: every drag goes through [onSetDates].
class GanttView extends StatefulWidget {
  const GanttView({
    super.key,
    required this.tasks,
    required this.columns,
    required this.onOpen,
    required this.onSetDates,
    this.today,
    this.readOnly = false,
    this.shown,
    this.groups,
    this.sorted = false,
    this.chips = const [],
    this.folds,
  });

  /// Every task of the board: a moved bar also pushes followers that a filter
  /// hides.
  final List<TaskRef> tasks;

  /// The tasks that pass the board's filter, in order; null is all of them.
  final List<TaskRef>? shown;

  /// The board's grouping, in place of the sections by column.
  final List<BoardGroup>? groups;

  /// Keeps the order of [shown] inside a section instead of the start date.
  final bool sorted;

  /// The active filter's chips, after the Late chip.
  final List<Widget> chips;

  /// The open parents, when another view of the board shares them.
  final BoardFolds? folds;

  /// Board column ids in board order; a task's group is [taskColumn].
  final List<String> columns;
  final ValueChanged<TaskRef> onOpen;
  final Future<void> Function(List<GanttChange> changes) onSetDates;
  final DateTime? today;
  final bool readOnly;

  /// Fixes "today" in tests and frame screenshots.
  @visibleForTesting
  static DateTime? debugToday;

  @override
  State<GanttView> createState() => _GanttViewState();
}

class _GanttViewState extends State<GanttView> {
  GanttZoom? _zoom;
  bool _lateOnly = false;
  bool _trayOpen = false;

  /// How many chips of the tray are built; more as it is scrolled.
  static const _trayStep = 100;
  int _trayBuilt = _trayStep;
  final _head = ScrollController();
  final _body = ScrollController();
  final _down = ScrollController();

  // Only the rows near the screen are built, in blocks of [_block].
  static const _block = 8;
  final _firstRow = ValueNotifier(0);
  final _timelineKey = GlobalKey();
  bool _scrolledToToday = false;
  final _ownFolds = BoardFolds();

  // The bar being dragged: its [_key], the edge and how many days so far.
  String? _dragId;
  GanttEdge _dragEdge = GanttEdge.both;
  double _dragDx = 0;

  // Worked out once per list of tasks: a drag builds the chart at each day.
  late TaskTree _tree;
  late Set<String> _ids;

  void _readTasks() {
    _tree = TaskTree(widget.tasks);
    _ids = {for (final task in widget.tasks) task.id};
  }

  @override
  void didUpdateWidget(GanttView old) {
    super.didUpdateWidget(old);
    _readTasks();
  }

  static String _key(TaskRef t) => '${t.notePath}#${t.id}';

  @override
  void initState() {
    super.initState();
    _readTasks();
    rulerFollows(_head, _body);
    _down.addListener(_showNearby);
  }

  void _showNearby() {
    // The dragged bar stays in the tree, or its drag would end.
    if (_dragId != null || !_down.hasClients) return;
    final row = _down.offset ~/ kMinTapTarget;
    _firstRow.value = math.max(0, row ~/ _block * _block - _block);
  }

  @override
  void dispose() {
    _head.dispose();
    _body.dispose();
    _down.dispose();
    _firstRow.dispose();
    super.dispose();
  }

  DateTime get _today {
    final now = widget.today ?? GanttView.debugToday ?? DateTime.now();
    return DateTime.utc(now.year, now.month, now.day);
  }

  bool _late(TaskRef t) {
    final due = ganttDay(t.due);
    return !isTaskClosed(t) && due != null && due.isBefore(_today);
  }

  /// First Monday on or before the earliest date (or a week before today),
  /// to a week after the latest (at least five weeks).
  ({DateTime start, int days}) _range(List<TaskRef> dated) {
    var first = _today.subtract(const Duration(days: 7));
    var last = _today.add(const Duration(days: 28));
    for (final t in dated) {
      final s = ganttSpan(t)!;
      if (s.start.isBefore(first)) first = s.start;
      if (s.end.isAfter(last)) last = s.end;
    }
    first = first.subtract(Duration(days: first.weekday - 1));
    last = last.add(const Duration(days: 7));
    return (start: first, days: last.difference(first).inDays + 1);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 720;
        final zoom = _zoom ?? (wide ? GanttZoom.month : GanttZoom.week);
        final dayW = zoom.dayWidth;
        final all = widget.tasks;
        final kept = widget.shown ?? all;
        final shown = _lateOnly ? kept.where(_late).toList() : kept;
        final dated = shown.where((t) => ganttSpan(t) != null).toList();
        final tree = _tree;
        // A chosen grouping replaces the levels.
        final levels = tree.hasLevels && widget.groups == null;
        // Under a parent, a task without dates has a row of its own.
        final undated = kept
            .where(
              (t) =>
                  ganttSpan(t) == null &&
                  !isTaskClosed(t) &&
                  !(levels &&
                      (tree.parentOf(t) != null ||
                          tree.childrenOf(t).isNotEmpty)),
            )
            .toList();
        final range = _range(all.where((t) => ganttSpan(t) != null).toList());
        final width = range.days * dayW;
        double x(DateTime day) => day.difference(range.start).inDays * dayW;
        final lateCount = kept.where(_late).length;

        if (!_scrolledToToday) {
          _scrolledToToday = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!_body.hasClients) return;
            // Today sits a little in from the left: 3 days (Week), a week
            // (Month) or two weeks (Quarter) of the past stay in view.
            final before = switch (zoom) {
              GanttZoom.week => 3,
              GanttZoom.month => 7,
              GanttZoom.quarter => 14,
            };
            final target = (x(_today) - before * dayW).clamp(
              0.0,
              _body.position.maxScrollExtent,
            );
            _body.jumpTo(target);
          });
        }

        // Rows: a section header per column that has tasks, then its tasks.
        final sections = <(String, List<TaskRef>)>[];
        final grouping = widget.groups;
        if (grouping != null) {
          final visible = dated.toSet();
          for (final group in grouping) {
            sections.add((
              group.name,
              group.tasks.where(visible.contains).toList(),
            ));
          }
        } else if (!levels) {
          final byColumn = <String, List<TaskRef>>{};
          for (final t in dated) {
            (byColumn[taskColumn(t)] ??= []).add(t);
          }
          for (final column in {...widget.columns, ...byColumn.keys}) {
            sections.add((
              boardColumnLabel(column),
              byColumn[column] ?? const [],
            ));
          }
        }
        final rows = <_Row>[];
        for (final (name, list) in sections) {
          if (list.isEmpty) continue;
          if (!widget.sorted) {
            list.sort(
              (a, b) => ganttSpan(a)!.start.compareTo(ganttSpan(b)!.start),
            );
          }
          rows.add(_headerRow('$name · ${list.length}'));
          rows.addAll([
            for (final t in list)
              (
                header: null,
                task: (
                  task: t,
                  level: 0,
                  parent: false,
                  open: false,
                  found: true,
                ),
              ),
          ]);
        }
        if (levels) rows.addAll(_levels(tree, shown));

        // The rows from [first] on that fill the screen, with the room of the
        // others above and below them. Every row is as high as the next.
        Widget nearby(Widget Function(int index) row) => ValueListenableBuilder(
          valueListenable: _firstRow,
          builder: (context, first, _) {
            final screen = (constraints.maxHeight / kMinTapTarget).ceil();
            final count = math.min(rows.length, screen + 3 * _block);
            final from = math.min(first, rows.length - count);
            return Padding(
              padding: EdgeInsets.only(
                top: from * kMinTapTarget,
                bottom: (rows.length - count - from) * kMinTapTarget,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Keyed by place: a task with two tags is in two groups.
                  for (var i = from; i < from + count; i++)
                    KeyedSubtree(key: ValueKey(i), child: row(i)),
                ],
              ),
            );
          },
        );

        Widget header(String label) => SizedBox(
          height: kMinTapTarget,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: kSpace16),
              child: Semantics(
                header: true,
                child: Text(
                  label,
                  style: text.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        );

        final names = wide
            ? SizedBox(
                width: 240,
                child: nearby((i) {
                  final row = rows[i];
                  return row.header != null
                      ? header(row.header!)
                      : _NameCell(
                          row: row.task!,
                          levels: levels,
                          progress: tree.progressOf(row.task!.task),
                          onTap: widget.onOpen,
                          onFold: _fold,
                        );
                }),
              )
            : null;

        final lanes = nearby((i) {
          final row = rows[i];
          return SizedBox(
            height: kMinTapTarget,
            child: row.header != null
                ? (wide ? null : _pinned(header(row.header!)))
                : _lane(row.task!, x, dayW, width, all, tree, wide),
          );
        });

        final timeline = DragTarget<TaskRef>(
          key: _timelineKey,
          onAcceptWithDetails: (details) {
            final box =
                _timelineKey.currentContext?.findRenderObject() as RenderBox?;
            if (box == null) return;
            final local = box.globalToLocal(details.offset);
            final day = range.start.add(
              Duration(
                days: (local.dx / dayW).floor().clamp(0, range.days - 1),
              ),
            );
            widget.onSetDates([
              (
                task: details.data,
                scheduled: ganttDate(day),
                due: ganttDate(day.add(const Duration(days: 2))),
              ),
            ]);
          },
          builder: (context, _, _) => SizedBox(
            width: width,
            child: Stack(
              children: [
                lanes,
                Positioned(
                  left: x(_today) + dayW / 2 - 1,
                  top: 0,
                  bottom: 0,
                  child: IgnorePointer(
                    child: Container(
                      key: const ValueKey('gantt-today'),
                      width: 2,
                      color: scheme.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: kSpace16),
              child: Row(
                children: [
                  LibraryFilterChip(
                    label: 'Late',
                    count: lateCount,
                    selected: _lateOnly,
                    onSelected: (on) => setState(() => _lateOnly = on),
                  ),
                  Expanded(
                    child: BoardChipRow(chips: widget.chips, lead: true),
                  ),
                  ZoomMenu(
                    key: const ValueKey('gantt-zoom'),
                    values: GanttZoom.values,
                    value: zoom,
                    labelOf: (z) => z.label,
                    onChanged: (z) => setState(() {
                      _zoom = z;
                      _scrolledToToday = false;
                    }),
                  ),
                ],
              ),
            ),
            Row(
              children: [
                if (wide)
                  SizedBox(
                    width: 240,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: kSpace16),
                      child: Text(
                        'Task',
                        style: text.labelMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  child: SingleChildScrollView(
                    controller: _head,
                    scrollDirection: Axis.horizontal,
                    physics: const NeverScrollableScrollPhysics(),
                    child: _DateHeader(
                      start: range.start,
                      days: range.days,
                      zoom: zoom,
                      today: _today,
                    ),
                  ),
                ),
              ],
            ),
            const Divider(height: 1),
            Expanded(
              child: rows.isEmpty
                  ? _overDays(
                      // A task of the tray can be dropped on these days too.
                      days: _lateOnly || undated.isEmpty || widget.readOnly
                          ? null
                          : timeline,
                      left: wide ? 240 : 0,
                      child: AppEmptyState(
                        icon: Icons.view_timeline_outlined,
                        title: _lateOnly
                            ? 'No late tasks'
                            : widget.chips.isNotEmpty
                            ? 'No matching tasks with dates'
                            : 'No dates yet',
                        hint: _lateOnly
                            ? 'Every task with a due date is on time.'
                            : widget.chips.isNotEmpty
                            ? 'Remove a filter to see more tasks.'
                            : undated.isEmpty
                            ? 'Give a task a start or due date to see it here.'
                            : 'Give a task a start or due date, or drag one '
                                  'from the tray below onto a day.',
                      ),
                    )
                  : SingleChildScrollView(
                      controller: _down,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ?names,
                          Expanded(
                            child: SingleChildScrollView(
                              controller: _body,
                              scrollDirection: Axis.horizontal,
                              child: timeline,
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
            if (undated.isNotEmpty) _tray(undated, scheme, text),
          ],
        );
      },
    );
  }

  /// [child], and behind it the empty [days].
  Widget _overDays({
    required Widget? days,
    required double left,
    required Widget child,
  }) => days == null
      ? child
      : Stack(
          fit: StackFit.expand,
          children: [
            Padding(
              padding: EdgeInsets.only(left: left),
              child: SingleChildScrollView(
                controller: _body,
                scrollDirection: Axis.horizontal,
                child: days,
              ),
            ),
            IgnorePointer(child: child),
          ],
        );

  bool get _filtered =>
      _lateOnly ||
      (widget.shown?.length ?? widget.tasks.length) < widget.tasks.length;

  /// The tasks of [shown] under their parents; those that share one go by
  /// their start, tasks without dates last.
  List<_Row> _levels(TaskTree tree, List<TaskRef> shown) => [
    for (final row in levelRows(
      tree,
      shown,
      widget.folds ?? _ownFolds,
      filtered: _filtered,
      arrange: widget.sorted
          ? null
          : (siblings) {
              final starts = {
                for (final t in siblings) t: ganttSpan(t, tree: tree)?.start,
              };
              final place = {for (final (i, t) in siblings.indexed) t: i};
              siblings.sort((a, b) {
                final (from, to) = (starts[a], starts[b]);
                final byDate = from == null || to == null
                    ? (from == null ? 1 : 0) - (to == null ? 1 : 0)
                    : from.compareTo(to);
                return byDate != 0 ? byDate : place[a]!.compareTo(place[b]!);
              });
            },
    ))
      // Tasks without dates and without a parent are in the tray.
      if (row.level > 0 ||
          tree.childrenOf(row.task).isNotEmpty ||
          ganttSpan(row.task) != null)
        (header: null, task: row),
  ];

  void _fold(TaskRef task) => setState(
    () => (widget.folds ?? _ownFolds).toggle(task, filtered: _filtered),
  );

  /// [child] at the left edge of what is in view: a phone has no name column.
  Widget _pinned(Widget child) => AnimatedBuilder(
    animation: _body,
    builder: (context, child) => Stack(
      children: [
        Positioned(
          left: _body.hasClients ? _body.offset : 0,
          top: 0,
          bottom: 0,
          child: child!,
        ),
      ],
    ),
    child: child,
  );

  Widget _tray(
    List<TaskRef> undated,
    ColorScheme scheme,
    TextTheme text,
  ) => Material(
    color: scheme.surfaceContainer,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: () => setState(() => _trayOpen = !_trayOpen),
          child: SizedBox(
            height: 56,
            child: Padding(
              padding: const EdgeInsets.only(left: kSpace16),
              child: Row(
                children: [
                  Icon(
                    Icons.inbox,
                    size: kIconSmall,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: kSpace12),
                  Expanded(
                    child: Text(
                      '${undated.length} '
                      '${undated.length == 1 ? 'task' : 'tasks'} without '
                      'dates${widget.readOnly ? '' : ' · drag one onto a day'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: _trayOpen ? 'Hide' : 'Show',
                    onPressed: () => setState(() => _trayOpen = !_trayOpen),
                    icon: Icon(
                      _trayOpen ? Icons.expand_more : Icons.expand_less,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_trayOpen)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 160),
            // The chips are built as they are scrolled to: a thousand at
            // once hold the screen.
            child: NotificationListener<ScrollNotification>(
              onNotification: (scroll) {
                if (scroll.metrics.extentAfter < 160 &&
                    _trayBuilt < undated.length) {
                  setState(() => _trayBuilt += _trayStep);
                }
                return false;
              },
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  kSpace16,
                  0,
                  kSpace16,
                  kSpace8,
                ),
                child: Wrap(
                  spacing: kSpace8,
                  children: [
                    for (final t in undated.take(_trayBuilt))
                      _draggableChip(
                        t,
                        ActionChip(
                          label: Text(t.text),
                          onPressed: () => widget.onOpen(t),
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

  Widget _draggableChip(TaskRef t, Widget chip) {
    if (widget.readOnly) return chip;
    final feedback = Material(
      color: Colors.transparent,
      child: Chip(label: Text(t.text)),
    );
    return isDesktopTarget()
        ? Draggable<TaskRef>(data: t, feedback: feedback, child: chip)
        : LongPressDraggable<TaskRef>(data: t, feedback: feedback, child: chip);
  }

  Widget _lane(
    LevelRow row,
    double Function(DateTime) x,
    double dayW,
    double width,
    List<TaskRef> all,
    TaskTree tree,
    bool wide,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final t = row.task;
    // A parent is a thin line over its tasks, also when it is folded.
    final below = tree.childrenOf(t).isNotEmpty && widget.groups == null;
    final span = ganttSpan(t, tree: below ? tree : null);
    // What is under a dragged parent moves with it.
    final dragging =
        _dragId == _key(t) ||
        (_dragEdge == GanttEdge.both &&
            !isTaskClosed(t) &&
            _dragId != null &&
            tree.ancestorsOf(t).any((parent) => _key(parent) == _dragId));
    if (span == null) {
      final name = _RowName(
        row: row,
        progress: tree.progressOf(t),
        style: text.labelMedium,
        onTap: widget.onOpen,
        onFold: _fold,
      );
      return SizedBox(
        key: ValueKey('gantt-row-${t.id}'),
        child: wide ? null : _pinned(_draggableChip(t, name)),
      );
    }
    final shift = dragging ? (_dragDx / dayW).round() : 0;
    var left = x(span.start);
    var barW = (span.end.difference(span.start).inDays + 1) * dayW;
    if (dragging) {
      switch (_dragEdge) {
        case GanttEdge.both:
          left += shift * dayW;
        case GanttEdge.start:
          left += shift * dayW;
          barW = math.max(dayW, barW - shift * dayW);
        case GanttEdge.end:
          barW = math.max(dayW, barW + shift * dayW);
      }
    }
    final done = isTaskClosed(t);
    final doing = taskColumn(t) == 'doing';
    final bg = done
        ? scheme.surfaceContainerHighest
        : doing
        ? scheme.primary
        : scheme.surfaceContainerHigh;
    final fg = done
        ? scheme.onSurfaceVariant
        : doing
        ? scheme.onPrimary
        : scheme.onSurface;
    final waits = t.dependencies.any(_ids.contains);
    // On a phone there is no name column, so the name sits in or after the bar.
    final labelInside = barW >= 96;

    Widget gesture({required GanttEdge edge, required Widget child}) {
      if (widget.readOnly) return child;
      // The ends of a bar are for a pointer; a reader has the bar itself.
      final quiet = edge != GanttEdge.both;
      void start() => setState(() {
        _dragId = _key(t);
        _dragEdge = edge;
        _dragDx = 0;
      });
      // Bars go by whole days: the steps between them change nothing.
      void update(double dx) {
        final before = (_dragDx / dayW).round();
        _dragDx += dx;
        if ((_dragDx / dayW).round() != before) setState(() {});
      }

      void end() {
        final days = (_dragDx / dayW).round();
        setState(() => _dragId = null);
        _showNearby();
        final changes = planGanttMove(t, days, all, edge: edge, tree: tree);
        if (changes.isNotEmpty) widget.onSetDates(changes);
      }

      void cancel() {
        setState(() => _dragId = null);
        _showNearby();
      }

      if (isDesktopTarget()) {
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: quiet,
          // Counts the whole distance, slop included, so a bar lands where
          // the pointer is.
          dragStartBehavior: DragStartBehavior.down,
          onHorizontalDragStart: (_) => start(),
          onHorizontalDragUpdate: (d) => update(d.delta.dx),
          onHorizontalDragEnd: (_) => end(),
          onHorizontalDragCancel: cancel,
          child: child,
        );
      }
      double? last;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: quiet,
        onLongPressStart: (d) {
          last = d.globalPosition.dx;
          start();
        },
        onLongPressMoveUpdate: (d) {
          update(d.globalPosition.dx - (last ?? d.globalPosition.dx));
          last = d.globalPosition.dx;
        },
        onLongPressEnd: (_) => end(),
        onLongPressCancel: cancel,
        child: child,
      );
    }

    final label = Text(
      t.text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: text.labelMedium?.copyWith(
        color: labelInside ? fg : scheme.onSurface,
      ),
    );

    if (below) {
      final last = ganttBelow(t, tree)?.end;
      final late = !done && last != null && last.isAfter(span.end)
          ? last.difference(span.end).inDays
          : 0;
      const height = 8.0;
      Widget line(double width, Color color) => Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(kRadiusExtraSmall),
        ),
      );
      final color = done || !row.found
          ? scheme.outlineVariant
          : scheme.onSurfaceVariant;
      return SizedBox(
        key: ValueKey('gantt-row-${t.id}'),
        width: width,
        height: kMinTapTarget,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: left,
              top: 0,
              bottom: 0,
              child: Semantics(
                button: true,
                label:
                    '${t.text}, ${ganttDate(span.start)} to ${ganttDate(span.end)}'
                    '${late > 0 ? ', a task below ends later' : ''}',
                child: gesture(
                  edge: GanttEdge.both,
                  child: InkWell(
                    onTap: () => widget.onOpen(t),
                    child: Align(
                      // Under the name on a phone.
                      alignment: wide
                          ? Alignment.centerLeft
                          : Alignment.bottomLeft,
                      child: Row(
                        key: ValueKey('gantt-bar-${t.id}'),
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          line(barW, color),
                          if (late > 0)
                            Tooltip(
                              message: 'A task below ends later',
                              child: KeyedSubtree(
                                key: ValueKey('gantt-late-${t.id}'),
                                child: line(late * dayW, scheme.error),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (!wide)
              _pinned(
                gesture(
                  edge: GanttEdge.both,
                  child: _RowName(
                    row: row,
                    progress: tree.progressOf(t),
                    style: text.labelMedium,
                    onTap: widget.onOpen,
                    onFold: _fold,
                  ),
                ),
              ),
          ],
        ),
      );
    }

    final Widget mark;
    if (span.milestone) {
      mark = Semantics(
        button: true,
        label: '${t.text}, ${ganttDate(span.end)}',
        child: gesture(
          edge: GanttEdge.both,
          child: GestureDetector(
            onTap: () => widget.onOpen(t),
            child: SizedBox(
              width: kMinTapTarget,
              height: kMinTapTarget,
              child: Icon(
                Icons.diamond,
                size: kIconSmall,
                color: done ? scheme.onSurfaceVariant : scheme.tertiary,
              ),
            ),
          ),
        ),
      );
      return SizedBox(
        key: ValueKey('gantt-row-${t.id}'),
        width: width,
        height: kMinTapTarget,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: left + dayW / 2 - kMinTapTarget / 2,
              top: 0,
              child: mark,
            ),
            Positioned(
              left: left + dayW / 2 + kMinTapTarget / 2 - kSpace12,
              top: 0,
              bottom: 0,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  t.text,
                  style: text.labelMedium?.copyWith(
                    color: done ? scheme.onSurfaceVariant : scheme.tertiary,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final bar = Container(
      key: ValueKey('gantt-bar-${t.id}'),
      width: barW,
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: kSpace8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(kRadiusSmall),
        border: !done && !doing ? Border.all(color: scheme.outline) : null,
      ),
      child: Row(
        children: [
          // The bar of a day or two by quarter is too short for the tick.
          if (done && barW >= kIconDense + 2 * kSpace8 + 2)
            Icon(Icons.check, size: kIconDense, color: fg),
          if (done && labelInside) const SizedBox(width: kSpace4),
          if (labelInside) Expanded(child: label),
        ],
      ),
    );

    const handle = 12.0;
    return SizedBox(
      key: ValueKey('gantt-row-${t.id}'),
      width: width,
      height: kMinTapTarget,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (waits)
            Positioned(
              left: left - kIconSmall - kSpace4,
              top: 0,
              bottom: 0,
              child: Tooltip(
                message: 'Waits for another task',
                child: Icon(
                  Icons.subdirectory_arrow_right,
                  size: kIconSmall,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          Positioned(
            left: left,
            top: kSpace8,
            child: Semantics(
              button: true,
              label:
                  '${t.text}, ${ganttDate(span.start)} to ${ganttDate(span.end)}',
              child: gesture(
                edge: GanttEdge.both,
                child: InkWell(
                  borderRadius: BorderRadius.circular(kRadiusSmall),
                  onTap: () => widget.onOpen(t),
                  child: bar,
                ),
              ),
            ),
          ),
          if (!widget.readOnly && !done) ...[
            Positioned(
              left: left - handle / 2,
              top: kSpace8,
              width: handle,
              height: 32,
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeLeftRight,
                child: gesture(edge: GanttEdge.start, child: const SizedBox()),
              ),
            ),
            Positioned(
              left: left + barW - handle / 2,
              top: kSpace8,
              width: handle,
              height: 32,
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeLeftRight,
                child: gesture(edge: GanttEdge.end, child: const SizedBox()),
              ),
            ),
          ],
          if (!labelInside)
            Positioned(
              left: left + barW + kSpace8,
              top: 0,
              bottom: 0,
              child: Center(child: label),
            ),
        ],
      ),
    );
  }
}

/// A task's name in the name column of a wide chart.
class _NameCell extends StatelessWidget {
  const _NameCell({
    required this.row,
    required this.levels,
    required this.progress,
    required this.onTap,
    required this.onFold,
  });
  final LevelRow row;

  /// The chart shows levels: names line up after the fold buttons.
  final bool levels;
  final ({int done, int total}) progress;
  final ValueChanged<TaskRef> onTap;
  final ValueChanged<TaskRef> onFold;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium;
    if (levels) {
      return _RowName(
        row: row,
        progress: progress,
        style: style,
        onTap: onTap,
        onFold: onFold,
        fill: true,
      );
    }
    final task = row.task;
    return InkWell(
      onTap: () => onTap(task),
      child: SizedBox(
        height: kMinTapTarget,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: kSpace16),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  task.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ),
              if (task.assignees.isNotEmpty) ...[
                const SizedBox(width: kSpace8),
                _Aside(task.assignees.first),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The name of a task at its level, with the button that folds what is under
/// it and how much of that is done.
class _RowName extends StatelessWidget {
  const _RowName({
    required this.row,
    required this.progress,
    required this.style,
    required this.onTap,
    required this.onFold,
    this.fill = false,
  });
  final LevelRow row;
  final ({int done, int total}) progress;
  final TextStyle? style;
  final ValueChanged<TaskRef> onTap;
  final ValueChanged<TaskRef> onFold;

  /// Fills the name column; otherwise as wide as the name.
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final task = row.task;
    final name = Text(
      task.text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style?.copyWith(
        color: row.found && !isTaskClosed(task)
            ? scheme.onSurface
            : scheme.onSurfaceVariant,
      ),
    );
    final aside = progress.total > 0
        ? '${progress.done}/${progress.total}'
        : fill
        ? task.assignees.firstOrNull
        : null;
    return SizedBox(
      height: kMinTapTarget,
      child: Row(
        mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
        children: [
          LevelLead(row: row, onFold: onFold),
          Flexible(
            fit: fill ? FlexFit.tight : FlexFit.loose,
            child: InkWell(
              onTap: () => onTap(task),
              child: Row(
                mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
                children: [
                  if (fill)
                    Expanded(child: name)
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 200),
                      child: name,
                    ),
                  if (aside != null) ...[
                    const SizedBox(width: kSpace8),
                    _Aside(aside),
                  ],
                  if (fill) const SizedBox(width: kSpace16),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Aside extends StatelessWidget {
  const _Aside(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: Theme.of(context).textTheme.labelSmall?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  );
}

class _DateHeader extends StatelessWidget {
  const _DateHeader({
    required this.start,
    required this.days,
    required this.zoom,
    required this.today,
  });
  final DateTime start;
  final int days;
  final GanttZoom zoom;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.labelSmall;
    final dayW = zoom.dayWidth;
    final cells = <Widget>[];
    var i = 0;
    while (i < days) {
      final day = start.add(Duration(days: i));
      final int span;
      final String label;
      switch (zoom) {
        case GanttZoom.week:
          span = 1;
          label = '${day.day}';
        case GanttZoom.month:
          span = math.min(7, days - i);
          label = dayMonth(day);
        case GanttZoom.quarter:
          final next = DateTime.utc(day.year, day.month + 1);
          span = math.min(next.difference(day).inDays, days - i);
          label = monthName(day.month, short: true);
      }
      final isToday = zoom == GanttZoom.week && day == today;
      final weekend = zoom == GanttZoom.week && day.weekday >= 6;
      cells.add(
        SizedBox(
          width: span * dayW,
          height: 32,
          child: Align(
            alignment: zoom == GanttZoom.week
                ? Alignment.center
                : Alignment.centerLeft,
            child: Padding(
              padding: EdgeInsets.only(
                left: zoom == GanttZoom.week ? 0 : kSpace4,
              ),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.clip,
                style: style?.copyWith(
                  color: isToday
                      ? scheme.primary
                      : weekend || zoom != GanttZoom.week
                      ? scheme.onSurfaceVariant
                      : scheme.onSurface,
                ),
              ),
            ),
          ),
        ),
      );
      i += span;
    }
    return Row(children: cells);
  }
}
