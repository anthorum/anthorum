import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/table.dart';

import '../table/database_controller.dart';
import '../table/display_sheet.dart' show viewWith;
import '../table/filter_ops.dart';
import 'constants.dart';
import 'ds/edge_fade.dart';

/// A board's tasks as a [TableSource], so the filter, sort and group sheet of
/// tables works on a board. Read only: tasks change through the board.
class BoardTaskSource implements TableSource {
  BoardTaskSource(this.tasks);

  final List<TaskRef> Function() tasks;

  /// The board's column ids; the board sets them when it draws.
  List<String> columns = const BoardColumns().values;

  /// The board's own fields, set in the same way.
  List<TableColumn> fields = const [];

  @override
  Future<TableData> load() async =>
      taskTable(tasks(), columns: columns, fields: fields);

  @override
  Future<SaveResult> save(TableChanges changes) async => SaveResult.readOnly;

  @override
  Future<String?> saveCopy(TableChanges changes) async => null;

  @override
  TableSettings get settings => const TableSettings();

  @override
  Future<void> saveSettings(TableSettings settings) async {}
}

/// The device setting that holds the last filter of the board of [entityId].
String boardViewPref(String entityId) => 'board.$entityId.view';

DatabaseView parseBoardView(String? json) {
  const all = DatabaseView(id: 'board', name: 'Board');
  if (json == null) return all;
  try {
    return DatabaseView.fromJson(jsonDecode(json)) ?? all;
  } on FormatException {
    return all;
  }
}

bool boardViewActive(DatabaseController view) =>
    view.search.trim().isNotEmpty ||
    view.view.filter != null ||
    view.view.sort.isNotEmpty ||
    view.view.group != null;

typedef BoardGroup = ({String name, List<TaskRef> tasks});

/// The tasks of a board that pass its filter, in order, and their groups.
class BoardFilterResult {
  BoardFilterResult._(
    this._view,
    this._columns,
    this.data,
    this.tasks,
    this.groups,
  );

  factory BoardFilterResult.of(
    DatabaseController? controller,
    List<TaskRef> tasks,
    List<String> columns, {
    List<TableColumn> fields = const [],
  }) {
    final source = controller?.source;
    if (source is BoardTaskSource) {
      source
        ..columns = columns
        ..fields = fields;
    }
    if (controller == null || !boardViewActive(controller)) {
      return BoardFilterResult._(null, columns, null, tasks, const []);
    }
    final data = taskTable(tasks, columns: columns, fields: fields);
    final view = controller.view;
    final rows = queryRows(
      data,
      search: controller.search,
      filter: view.filter,
      sort: view.sort,
    );
    final field = view.group;
    final column = data.columns.where((c) => c.name == field).firstOrNull;
    return BoardFilterResult._(
      controller,
      columns,
      data,
      [for (final row in rows) tasks[row]],
      column == null
          ? const []
          : [
              for (final group in groupRows(data, rows, column.name))
                (
                  name: group.key.isEmpty
                      ? 'No ${column.title.toLowerCase()}'
                      : group.name,
                  tasks: [for (final row in group.rows) tasks[row]],
                ),
            ],
    );
  }

  final DatabaseController? _view;
  final List<String> _columns;

  /// Null when nothing is filtered, sorted or grouped.
  final TableData? data;
  final List<TaskRef> tasks;
  final List<BoardGroup> groups;

  bool get active => _view != null;
  bool get grouped => groups.isNotEmpty;
  bool get sorted => _view?.view.sort.isNotEmpty ?? false;

  /// True while the cards keep the order the user dragged them into.
  bool get ordered => !sorted && !grouped;

  late final _kept = tasks.toSet();

  /// What a Kanban column of [cards] (all its tasks, in order) draws: a card,
  /// a String for a group's heading, and an int for the drop place before the
  /// card at that position of [cards].
  List<Object> columnEntries(List<TaskRef> cards) {
    final entries = <Object>[];
    final place = {for (final (i, card) in cards.indexed) card: i};
    void add(TaskRef card) => entries
      ..add(place[card]!)
      ..add(card);
    if (!grouped) {
      (sorted
              ? tasks.where(place.containsKey)
              : active
              ? cards.where(_kept.contains)
              : cards)
          .forEach(add);
      return entries;
    }
    for (final group in groups) {
      final list = group.tasks.where(place.containsKey).toList();
      if (list.isEmpty) continue;
      if (!sorted) {
        list.sort((a, b) => place[a]!.compareTo(place[b]!));
      }
      entries.add('${group.name} · ${list.length}');
      list.forEach(add);
    }
    return entries;
  }

  /// Whether an issue in [column] passes the filter, read as a task with that
  /// text, column and [tags].
  bool keepsIssue(String text, String column, {List<String> tags = const []}) {
    final view = _view;
    if (view == null) return true;
    final core = const ['todo', 'doing', 'done', 'cancelled'].contains(column);
    return queryRows(
      taskTable([
        TaskRef(
          id: '',
          notePath: '',
          text: text,
          status: core ? column : 'todo',
          tags: tags,
          properties: {if (!core) 'column': column},
        ),
      ], columns: _columns),
      search: view.search,
      filter: view.view.filter,
    ).isNotEmpty;
  }
}

/// A chip per active filter, plus one for the search words and one for the
/// group; each removes what it shows.
List<Widget> boardFilterChips(
  DatabaseController? controller,
  BoardFilterResult result,
) {
  final data = result.data;
  if (controller == null || data == null) return const [];
  return activeFilterChips(controller, data);
}

/// The chips of [boardFilterChips], for any table; [words] false leaves out
/// the search words, for a screen that shows them in a search field.
List<Widget> activeFilterChips(
  DatabaseController controller,
  TableData data, {
  bool words = true,
}) {
  final view = controller.view;
  InputChip chip(String label, VoidCallback onRemove) => InputChip(
    label: Text(label),
    onDeleted: onRemove,
    deleteButtonTooltipMessage: 'Remove',
  );
  final search = controller.search.trim();
  final conditions = conditionsOf(view.filter);
  final group = data.columns.where((c) => c.name == view.group).firstOrNull;
  return [
    if (words && search.isNotEmpty)
      chip('“$search”', () => controller.setSearch('')),
    for (final (i, condition) in conditions.indexed)
      chip(describeCondition(condition, data), () {
        final filter = filterFrom([...conditions]..removeAt(i));
        controller.setView(
          viewWith(view, filter: filter, clearFilter: filter == null),
        );
      }),
    if (group != null)
      chip(
        'By ${group.title.toLowerCase()}',
        () => controller.setView(viewWith(view, clearGroup: true)),
      ),
    if (view.sort.isNotEmpty)
      chip(
        describeSort(view.sort, data),
        () => controller.setView(viewWith(view, sort: const [])),
      ),
  ];
}

/// One scrolling row of [chips]; [lead] leaves a gap before the first one.
class BoardChipRow extends StatelessWidget {
  const BoardChipRow({super.key, required this.chips, this.lead = false});

  final List<Widget> chips;
  final bool lead;

  @override
  Widget build(BuildContext context) => chips.isEmpty
      ? const SizedBox.shrink()
      : EdgeFade(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final (i, chip) in chips.indexed) ...[
                  if (lead || i > 0) const SizedBox(width: kSpace8),
                  chip,
                ],
              ],
            ),
          ),
        );
}

/// The heading of a group inside a Kanban column.
class BoardGroupHeading extends StatelessWidget {
  const BoardGroupHeading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(kSpace4, kSpace8, kSpace4, 0),
    child: Semantics(
      header: true,
      child: Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    ),
  );
}
