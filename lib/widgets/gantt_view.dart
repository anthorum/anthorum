import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/table.dart' show TaskTree;

import 'board_filter.dart';
import 'constants.dart';
import 'ds/app_empty_state.dart';
import 'ds/library_toolbar.dart';

/// One task's new dates, written by [GanttView.onSetDates].
typedef GanttChange = ({TaskRef task, String? scheduled, String? due});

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

/// The calendar day of a task date (`2026-12-20` or `2026-12-20T09:00`).
DateTime? ganttDay(String? value) {
  if (value == null || value.length < 10) return null;
  final day = DateTime.tryParse(value.substring(0, 10));
  return day == null ? null : DateTime.utc(day.year, day.month, day.day);
}

/// [value] moved by [days] whole days; a time after the date is kept.
String shiftTaskDate(String value, int days) {
  final day = ganttDay(value)!.add(Duration(days: days));
  return '${_ymd(day)}${value.substring(10)}';
}

String _ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

bool _isDone(TaskRef t) => t.status == 'done' || t.status == 'cancelled';

/// A task's bar: start and end day (inclusive). A task with only a due date
/// is a milestone (start == end, [milestone] true); only a start date is one
/// day long. With a [tree], a parent takes each date it lacks from what is
/// below it: the first start, the last end. Dates in [moved] replace the
/// task's own. Null when there are no dates.
({DateTime start, DateTime end, bool milestone})? ganttSpan(
  TaskRef t, {
  TaskTree? tree,
  Map<TaskRef, GanttChange> moved = const {},
}) {
  final now = moved[t];
  var start = ganttDay(now == null ? t.scheduled : now.scheduled);
  var due = ganttDay(now == null ? t.due : now.due);
  if ((start == null || due == null) &&
      tree != null &&
      tree.childrenOf(t).isNotEmpty) {
    final below = _below(t, tree, moved);
    if (below != null) {
      start ??= due != null && due.isBefore(below.start) ? due : below.start;
      due ??= below.end.isBefore(start) ? start : below.end;
      return (start: start, end: due, milestone: false);
    }
  }
  if (start == null && due == null) return null;
  if (start == null) return (start: due!, end: due, milestone: true);
  if (due == null || due.isBefore(start)) {
    return (start: start, end: start, milestone: false);
  }
  return (start: start, end: due, milestone: false);
}

/// First start and last end of the tasks under [t]; cancelled ones do not
/// count.
({DateTime start, DateTime end})? _below(
  TaskRef t,
  TaskTree tree, [
  Map<TaskRef, GanttChange> moved = const {},
]) {
  DateTime? first, last;
  for (final task in tree.descendantsOf(t)) {
    if (task.status == 'cancelled') continue;
    final span = ganttSpan(task, moved: moved);
    if (span == null) continue;
    if (first == null || span.start.isBefore(first)) first = span.start;
    if (last == null || span.end.isAfter(last)) last = span.end;
  }
  return first == null ? null : (start: first, end: last!);
}

/// The date changes of moving [task] by [days] (or only its start or end,
/// with [edge]). Moving a parent moves everything below it. Followers (tasks
/// that list it, directly or through others, in `dependencies`) are pushed
/// forward when the move makes them start before their predecessor ends,
/// keeping their length; done tasks never move.
List<GanttChange> planGanttMove(
  TaskRef task,
  int days,
  List<TaskRef> all, {
  GanttEdge edge = GanttEdge.both,
  TaskTree? tree,
}) {
  final levels = tree ?? TaskTree(all);
  final span = ganttSpan(task, tree: levels);
  if (days == 0 || span == null) return const [];
  final changes = <TaskRef, GanttChange>{};
  final queue = <TaskRef>[];

  /// Moves [top] and the open tasks below it, and queues whatever now ends
  /// at another day, so that its followers are looked at.
  void move(TaskRef top, int by) {
    final parents = levels.ancestorsOf(top);
    final ends = [
      for (final parent in parents)
        ganttSpan(parent, tree: levels, moved: changes)?.end,
    ];
    final push = Duration(days: by);
    for (final t in [top, ...levels.descendantsOf(top)]) {
      if (t != top && _isDone(t)) continue;
      queue.add(t);
      final own = ganttSpan(t, moved: changes);
      if (own == null) continue;
      changes[t] = _datesFor(t, own.start.add(push), own.end.add(push));
    }
    for (final (i, parent) in parents.indexed) {
      final end = ganttSpan(parent, tree: levels, moved: changes)?.end;
      if (end != null && end != ends[i]) queue.add(parent);
    }
  }

  if (span.milestone || edge == GanttEdge.both) {
    move(task, days);
  } else {
    final shift = Duration(days: days);
    final start = edge == GanttEdge.start ? span.start.add(shift) : span.start;
    final end = edge == GanttEdge.end ? span.end.add(shift) : span.end;
    if (end.isBefore(start)) return const [];
    changes[task] = _datesFor(task, start, end);
    queue.addAll([task, ...levels.ancestorsOf(task)]);
  }
  final fixed = {
    task,
    if (edge == GanttEdge.both) ...levels.descendantsOf(task),
  };
  // Tasks that wait for each other would push for ever.
  for (var i = 0; i < queue.length && i < all.length * 8; i++) {
    final before = queue[i];
    final end = ganttSpan(before, tree: levels, moved: changes)?.end;
    if (end == null) continue;
    for (final follower in all) {
      if (!follower.dependencies.contains(before.id)) continue;
      if (fixed.contains(follower) || _isDone(follower)) continue;
      if (levels.ancestorsOf(follower).contains(before) ||
          levels.ancestorsOf(before).contains(follower)) {
        continue;
      }
      final start = ganttSpan(follower, tree: levels, moved: changes)?.start;
      if (start == null || start.isAfter(end)) continue;
      move(follower, end.difference(start).inDays + 1);
    }
  }
  return changes.values.toList();
}

/// [task]'s dates for a bar from [start] to [end]; a time after a date is
/// kept, a due-only task (milestone) keeps only its due date.
GanttChange _datesFor(TaskRef task, DateTime start, DateTime end) {
  String write(String? old, DateTime day) =>
      '${_ymd(day)}${old != null && old.length > 10 ? old.substring(10) : ''}';
  if (task.scheduled == null) {
    return (task: task, scheduled: null, due: write(task.due, end));
  }
  final hasDue = ganttDay(task.due) != null;
  return (
    task: task,
    scheduled: write(task.scheduled, start),
    due: hasDue || end != start
        ? write(hasDue ? task.due : null, end)
        : task.due,
  );
}

enum GanttEdge { both, start, end }

/// A line of the chart: the header of a section, or a task at its level.
class _Row {
  const _Row.header(String this.header)
    : task = null,
      level = 0,
      parent = false,
      open = false,
      found = true;
  const _Row.task(
    TaskRef this.task, {
    this.level = 0,
    this.parent = false,
    this.open = false,
    this.found = true,
  }) : header = null;

  final String? header;
  final TaskRef? task;
  final int level;

  /// Has rows below it to fold.
  final bool parent;
  final bool open;

  /// False for a parent that the filter hides, kept to show where what is
  /// under it belongs.
  final bool found;
}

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
  final _head = ScrollController();
  final _body = ScrollController();
  final _timelineKey = GlobalKey();
  bool _scrolledToToday = false;

  // The bar being dragged: its [_key], the edge and how many days so far.
  String? _dragId;
  GanttEdge _dragEdge = GanttEdge.both;
  double _dragDx = 0;

  // The parents opened by hand, and while a filter is on (which opens all of
  // them) the ones closed by hand.
  final _opened = <String>{};
  final _closed = <String>{};

  static String _key(TaskRef t) => '${t.notePath}#${t.id}';

  @override
  void initState() {
    super.initState();
    _body.addListener(() {
      if (_head.hasClients && _head.offset != _body.offset) {
        _head.jumpTo(_body.offset);
      }
    });
  }

  @override
  void dispose() {
    _head.dispose();
    _body.dispose();
    super.dispose();
  }

  DateTime get _today {
    final now = widget.today ?? GanttView.debugToday ?? DateTime.now();
    return DateTime.utc(now.year, now.month, now.day);
  }

  bool get _desktop => switch (defaultTargetPlatform) {
    TargetPlatform.macOS ||
    TargetPlatform.windows ||
    TargetPlatform.linux => true,
    _ => false,
  };

  bool _late(TaskRef t) {
    final due = ganttDay(t.due);
    return !_isDone(t) && due != null && due.isBefore(_today);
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
        final tree = TaskTree(all);
        // A chosen grouping replaces the levels.
        final levels = tree.hasLevels && widget.groups == null;
        // Under a parent, a task without dates has a row of its own.
        final undated = kept
            .where(
              (t) =>
                  ganttSpan(t) == null &&
                  !_isDone(t) &&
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
          rows.add(_Row.header('$name · ${list.length}'));
          rows.addAll(list.map(_Row.task));
        }
        if (levels) _addLevels(rows, tree, shown, all);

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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final row in rows)
                      if (row.header case final name?)
                        header(name)
                      else
                        _NameCell(
                          row: row,
                          levels: levels,
                          progress: tree.progressOf(row.task!),
                          onTap: widget.onOpen,
                          onFold: _fold,
                        ),
                  ],
                ),
              )
            : null;

        final lanes = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Keyed by place: a task with two tags is in two groups.
            for (final (i, row) in rows.indexed)
              KeyedSubtree(
                key: ValueKey(i),
                child: SizedBox(
                  width: width,
                  height: kMinTapTarget,
                  child: row.header != null
                      ? (wide ? null : _pinned(header(row.header!)))
                      : _lane(row, x, dayW, width, all, tree, wide),
                ),
              ),
          ],
        );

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
                scheduled: _ymd(day),
                due: _ymd(day.add(const Duration(days: 2))),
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
                  MenuAnchor(
                    builder: (context, menu, _) => TextButton.icon(
                      key: const ValueKey('gantt-zoom'),
                      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                      iconAlignment: IconAlignment.end,
                      icon: const Icon(Icons.arrow_drop_down),
                      label: Text(zoom.label),
                    ),
                    menuChildren: [
                      for (final z in GanttZoom.values)
                        MenuItemButton(
                          onPressed: () => setState(() {
                            _zoom = z;
                            _scrolledToToday = false;
                          }),
                          child: Text(z.label),
                        ),
                    ],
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
                  ? AppEmptyState(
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
                          : 'Give a task a start or due date, or drag one '
                                'from the tray below onto a day.',
                    )
                  : SingleChildScrollView(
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

  /// The tasks of [shown] under their parents. A filter opens every parent
  /// of what it finds; without one, only the parents opened by hand.
  void _addLevels(
    List<_Row> rows,
    TaskTree tree,
    List<TaskRef> shown,
    List<TaskRef> all,
  ) {
    final filtered = _lateOnly || widget.shown != null;
    final found = shown.toSet();
    final visible = {
      ...found,
      for (final task in shown) ...tree.ancestorsOf(task),
    };
    // The filter's own order, then the parents it hides.
    final ordered = {...shown, ...all.where(visible.contains)};
    final roots = <TaskRef>[];
    final under = <TaskRef, List<TaskRef>>{};
    for (final task in ordered) {
      final parent = tree.parentOf(task);
      (parent == null ? roots : under[parent] ??= []).add(task);
    }
    void add(List<TaskRef> list, int level) {
      if (!widget.sorted) {
        final starts = {
          for (final t in list) t: ganttSpan(t, tree: tree)?.start,
        };
        final place = {for (final (i, t) in list.indexed) t: i};
        list.sort((a, b) {
          final (from, to) = (starts[a], starts[b]);
          final byDate = from == null || to == null
              ? (from == null ? 1 : 0) - (to == null ? 1 : 0)
              : from.compareTo(to);
          return byDate != 0 ? byDate : place[a]!.compareTo(place[b]!);
        });
      }
      for (final task in list) {
        final below = under[task];
        final key = _key(task);
        final open = filtered ? !_closed.contains(key) : _opened.contains(key);
        // Tasks without dates and without a parent are in the tray.
        if (level == 0 &&
            tree.childrenOf(task).isEmpty &&
            ganttSpan(task) == null) {
          continue;
        }
        rows.add(
          _Row.task(
            task,
            level: level,
            parent: below != null,
            open: open,
            found: found.contains(task),
          ),
        );
        if (below != null && open) add(below, level + 1);
      }
    }

    add(roots, 0);
  }

  void _fold(TaskRef task) => setState(() {
    final by = _lateOnly || widget.shown != null ? _closed : _opened;
    if (!by.remove(_key(task))) by.add(_key(task));
  });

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
                  for (final t in undated)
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
      ],
    ),
  );

  Widget _draggableChip(TaskRef t, Widget chip) {
    if (widget.readOnly) return chip;
    final feedback = Material(
      color: Colors.transparent,
      child: Chip(label: Text(t.text)),
    );
    return _desktop
        ? Draggable<TaskRef>(data: t, feedback: feedback, child: chip)
        : LongPressDraggable<TaskRef>(data: t, feedback: feedback, child: chip);
  }

  Widget _lane(
    _Row row,
    double Function(DateTime) x,
    double dayW,
    double width,
    List<TaskRef> all,
    TaskTree tree,
    bool wide,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final t = row.task!;
    // A parent is a thin line over its tasks, also when it is folded.
    final below = tree.childrenOf(t).isNotEmpty && widget.groups == null;
    final span = ganttSpan(t, tree: below ? tree : null);
    // What is under a dragged parent moves with it.
    final dragging =
        _dragId == _key(t) ||
        (_dragEdge == GanttEdge.both &&
            !_isDone(t) &&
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
    final done = _isDone(t);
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
    final waits = t.dependencies.any((d) => all.any((o) => o.id == d));
    // On a phone there is no name column, so the name sits in or after the bar.
    final labelInside = barW >= 96;

    Widget gesture({required GanttEdge edge, required Widget child}) {
      if (widget.readOnly) return child;
      void start() => setState(() {
        _dragId = _key(t);
        _dragEdge = edge;
        _dragDx = 0;
      });
      void update(double dx) => setState(() => _dragDx += dx);
      void end() {
        final days = (_dragDx / dayW).round();
        setState(() => _dragId = null);
        final changes = planGanttMove(t, days, all, edge: edge, tree: tree);
        if (changes.isNotEmpty) widget.onSetDates(changes);
      }

      void cancel() => setState(() => _dragId = null);
      if (_desktop) {
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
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
      final last = _below(t, tree)?.end;
      final late = last != null && last.isAfter(span.end)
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
                    '${t.text}, ${_ymd(span.start)} to ${_ymd(span.end)}'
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
      mark = gesture(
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
          if (done) ...[
            Icon(Icons.check, size: kIconDense, color: fg),
            const SizedBox(width: kSpace4),
          ],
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
              label: '${t.text}, ${_ymd(span.start)} to ${_ymd(span.end)}',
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
  final _Row row;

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
    final task = row.task!;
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
  final _Row row;
  final ({int done, int total}) progress;
  final TextStyle? style;
  final ValueChanged<TaskRef> onTap;
  final ValueChanged<TaskRef> onFold;

  /// Fills the name column; otherwise as wide as the name.
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final task = row.task!;
    final name = Text(
      task.text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style?.copyWith(
        color: row.found && !_isDone(task)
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
          // Deeper levels keep the fourth indent: the name needs the room.
          SizedBox(width: kSpace16 * math.min(row.level, 4)),
          if (row.parent)
            IconButton(
              key: ValueKey('gantt-fold-${task.id}'),
              tooltip: row.open ? 'Fold' : 'Unfold',
              onPressed: () => onFold(task),
              icon: Icon(row.open ? Icons.expand_more : Icons.chevron_right),
            )
          else
            const SizedBox(width: kMinTapTarget),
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
          label = '${day.day} ${_months[day.month - 1]}';
        case GanttZoom.quarter:
          final next = DateTime.utc(day.year, day.month + 1);
          span = math.min(next.difference(day).inDays, days - i);
          label = _months[day.month - 1];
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
