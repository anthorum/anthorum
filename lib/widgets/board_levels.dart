import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/table.dart' show TaskTree;

import 'package:anthorum_ui/ds/constants.dart';

/// Which parents of a board are open, shared by its Gantt and Table views.
/// Parents start folded; a filter opens all of them, so that what it finds
/// is in view.
class BoardFolds {
  final _opened = <String>{};
  final _closed = <String>{};

  static String _key(TaskRef task) => '${task.notePath}#${task.id}';

  bool isOpen(TaskRef task, {required bool filtered}) =>
      filtered ? !_closed.contains(_key(task)) : _opened.contains(_key(task));

  void toggle(TaskRef task, {required bool filtered}) {
    final changed = filtered ? _closed : _opened;
    if (!changed.remove(_key(task))) changed.add(_key(task));
  }
}

/// A task at its level.
typedef LevelRow = ({
  TaskRef task,
  int level,

  /// Has rows below it to fold.
  bool parent,
  bool open,

  /// False for a parent that the filter hides, kept to show where what is
  /// under it belongs.
  bool found,
});

/// [shown] under their parents, in order; [arrange] may sort the tasks that
/// share a parent. Folded parents hide what is below them.
List<LevelRow> levelRows(
  TaskTree tree,
  List<TaskRef> shown,
  BoardFolds folds, {
  required bool filtered,
  void Function(List<TaskRef> siblings)? arrange,
}) {
  final found = shown.toSet();
  final visible = {
    ...found,
    for (final task in shown) ...tree.ancestorsOf(task),
  };
  // The filter's own order, then the parents it hides.
  final ordered = {...shown, ...tree.tasks.where(visible.contains)};
  final roots = <TaskRef>[];
  final under = <TaskRef, List<TaskRef>>{};
  for (final task in ordered) {
    final parent = tree.parentOf(task);
    (parent == null ? roots : under[parent] ??= []).add(task);
  }
  final rows = <LevelRow>[];
  void add(List<TaskRef> siblings, int level) {
    arrange?.call(siblings);
    for (final task in siblings) {
      final below = under[task];
      final open = below != null && folds.isOpen(task, filtered: filtered);
      rows.add((
        task: task,
        level: level,
        parent: below != null,
        open: open,
        found: found.contains(task),
      ));
      if (open) add(below, level + 1);
    }
  }

  add(roots, 0);
  return rows;
}

/// The room before a name at [row]'s level, and the button that folds what is
/// under it.
class LevelLead extends StatelessWidget {
  const LevelLead({super.key, required this.row, required this.onFold});

  final LevelRow row;
  final ValueChanged<TaskRef> onFold;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      // Deeper levels keep the fourth indent: the name needs the room.
      SizedBox(width: kSpace16 * math.min(row.level, 4)),
      if (row.parent)
        IconButton(
          key: ValueKey('board-fold-${row.task.id}'),
          tooltip: row.open ? 'Fold' : 'Unfold',
          onPressed: () => onFold(row.task),
          icon: Icon(row.open ? Icons.expand_more : Icons.chevron_right),
        )
      else
        const SizedBox(width: kMinTapTarget),
    ],
  );
}
