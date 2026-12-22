import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/table.dart';

import '../widgets/app_icons.dart';
import '../widgets/constants.dart';
import '../widgets/ds/app_search_field.dart';
import '../widgets/ds/app_sheet.dart';
import '../widgets/ds/edge_fade.dart';
import '../widgets/ds/field_type_icons.dart';
import 'database_controller.dart';
import 'filter_ops.dart';
import 'record_peek.dart' show PickRelation;

DatabaseView viewWith(
  DatabaseView v, {
  ViewLayout? layout,
  RowFilter? filter,
  bool clearFilter = false,
  List<SortKey>? sort,
  String? group,
  bool clearGroup = false,
  List<String>? fields,
  String? name,
  String? id,
  int? rowLines,
  bool? pinned,
  Map<String, Object?> extra = const {},
}) => DatabaseView(
  id: id ?? v.id,
  name: name ?? v.name,
  layout: layout ?? v.layout,
  filter: clearFilter ? null : (filter ?? v.filter),
  sort: sort ?? v.sort,
  group: clearGroup ? null : (group ?? v.group),
  fields: fields ?? v.fields,
  widths: v.widths,
  extra: {...v.extra, 'rowLines': ?rowLines, 'pinned': ?pinned, ...extra},
);

/// Lines per grid row a view asks for; anything but 1, 2 or 3 reads as 1.
int rowLinesOf(DatabaseView v) {
  final lines = v.extra['rowLines'];
  return lines is int && lines >= 1 && lines <= 3 ? lines : 1;
}

bool? pinnedOf(DatabaseView v) {
  final pinned = v.extra['pinned'];
  return pinned is bool ? pinned : null;
}

bool effectivePin(DatabaseView view, double width) {
  return pinnedOf(view) ?? width >= 600;
}

/// Asks for a view name (Cancel, filled Save); null when cancelled or blank.
Future<String?> askViewName(BuildContext context, {required String initial}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _NameDialog(initial: initial),
    );

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.initial});
  final String initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() {
    final name = _text.text.trim();
    Navigator.pop(context, name.isEmpty ? null : name);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('View name'),
    content: TextField(
      controller: _text,
      autofocus: true,
      decoration: const InputDecoration(
        labelText: 'Name',
        border: kFieldBorder,
      ),
      onSubmitted: (_) => _done(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _done, child: const Text('Save')),
    ],
  );
}

/// Opens the database display settings sheet. [viewCount] is the number of
/// saved views, for the default name of a new one.
///
/// Without a [layout] it is the "Filter and group" sheet of a task board: a
/// search field, filter, sort and group, but no layout and no fields. Its
/// [savedViews] are chips below the search field; opening or removing one
/// closes the sheet.
Future<void> showDisplaySheet(
  BuildContext context, {
  required DatabaseController controller,
  ViewLayout? layout,
  ValueChanged<ViewLayout>? onLayout,
  Future<void> Function(DatabaseView view)? onSaveAsView,
  int viewCount = 1,
  Set<String> hiddenQuickFilters = const {},
  Future<bool> Function(Set<String> hidden)? onQuickFilters,
  PickRelation? pickRelation,
  List<DatabaseView> savedViews = const [],
  ValueChanged<DatabaseView>? onOpenView,
  ValueChanged<DatabaseView>? onRemoveView,
}) => showAppSheet<void>(
  context,
  isScrollControlled: true,
  builder: (_) => _DisplayBody(
    controller: controller,
    layout: layout,
    onLayout: onLayout,
    onSaveAsView: onSaveAsView,
    viewCount: viewCount,
    hiddenQuickFilters: hiddenQuickFilters,
    onQuickFilters: onQuickFilters,
    pickRelation: pickRelation,
    savedViews: savedViews,
    onOpenView: onOpenView,
    onRemoveView: onRemoveView,
  ),
);

/// Asks for the view's group field (or None) and applies it.
Future<void> chooseGroupField(
  BuildContext context,
  DatabaseController controller,
) async {
  // The title column (0) is never offered: a group per record is useless.
  final cols = (controller.data?.columns ?? const <TableColumn>[])
      .skip(1)
      .toList();
  final group = controller.view.group;
  final at = cols.indexWhere((c) => c.name == group);
  final i = await _choose(context, 'Group by', [
    'None',
    for (final c in cols) c.title,
  ], current: group == null ? 0 : (at < 0 ? null : at + 1));
  if (i == null) return;
  controller.setView(
    i == 0
        ? viewWith(controller.view, clearGroup: true)
        : viewWith(controller.view, group: cols[i - 1].name),
  );
}

/// A list sheet that marks [current]; returns the chosen index.
Future<int?> _choose(
  BuildContext context,
  String title,
  List<String> labels, {
  List<IconData?>? icons,
  int? current,
}) => showAppSheet<int>(
  context,
  isScrollControlled: true,
  builder: (sheet) => AppSheet(
    title: title,
    children: [
      for (var i = 0; i < labels.length; i++)
        ListTile(
          leading: icons?[i] == null ? null : Icon(icons![i], size: kIcon),
          title: Text(labels[i]),
          selected: i == current,
          trailing: i == current ? const Icon(Icons.check) : null,
          onTap: () => Navigator.pop(sheet, i),
        ),
    ],
  ),
);

/// A list sheet with a check box per label; returns the checked labels.
Future<List<String>?> _chooseMany(
  BuildContext context,
  String title,
  List<String> labels,
) {
  final picked = <String>{};
  return showAppSheet<List<String>>(
    context,
    isScrollControlled: true,
    builder: (sheet) => StatefulBuilder(
      builder: (sheet, setState) => AppSheet(
        title: title,
        trailing: TextButton(
          onPressed: picked.isEmpty
              ? null
              : () => Navigator.pop(sheet, [
                  for (final label in labels)
                    if (picked.contains(label)) label,
                ]),
          child: const Text('Done'),
        ),
        children: [
          for (final label in labels)
            CheckboxListTile(
              title: Text(label),
              value: picked.contains(label),
              onChanged: (on) => setState(
                () => on! ? picked.add(label) : picked.remove(label),
              ),
            ),
        ],
      ),
    ),
  );
}

Future<String?> _askText(
  BuildContext context,
  String title, {
  required bool numeric,
}) => showAppSheet<String>(
  context,
  isScrollControlled: true,
  builder: (sheet) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
    child: AppSheet(
      title: title,
      children: [
        TextField(
          autofocus: true,
          keyboardType: numeric ? TextInputType.number : TextInputType.text,
          textInputAction: TextInputAction.done,
          decoration: const InputDecoration(
            labelText: 'Value',
            border: kFieldBorder,
          ),
          onSubmitted: (value) => Navigator.pop(sheet, value.trim()),
        ),
      ],
    ),
  ),
);

class _DisplayBody extends StatefulWidget {
  const _DisplayBody({
    required this.controller,
    required this.layout,
    required this.onLayout,
    required this.onSaveAsView,
    required this.viewCount,
    this.hiddenQuickFilters = const {},
    this.onQuickFilters,
    this.pickRelation,
    this.savedViews = const [],
    this.onOpenView,
    this.onRemoveView,
  });

  final DatabaseController controller;
  final ViewLayout? layout;
  final ValueChanged<ViewLayout>? onLayout;
  final Future<void> Function(DatabaseView view)? onSaveAsView;
  final int viewCount;
  final Set<String> hiddenQuickFilters;
  final Future<bool> Function(Set<String> hidden)? onQuickFilters;
  final PickRelation? pickRelation;
  final List<DatabaseView> savedViews;
  final ValueChanged<DatabaseView>? onOpenView;
  final ValueChanged<DatabaseView>? onRemoveView;

  @override
  State<_DisplayBody> createState() => _DisplayBodyState();
}

class _DisplayBodyState extends State<_DisplayBody> {
  late ViewLayout? _layout = widget.layout;
  late final _search = TextEditingController(text: _c.search);
  late Set<String> _hidden = {...widget.hiddenQuickFilters};

  DatabaseController get _c => widget.controller;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _update(DatabaseView view) => _c.setView(view);

  Future<void> _setQuick(String id, bool shown) async {
    final earlier = _hidden;
    setState(
      () => _hidden = shown ? ({...earlier}..remove(id)) : {...earlier, id},
    );
    if (!await widget.onQuickFilters!(_hidden) && mounted) {
      setState(() => _hidden = earlier);
    }
  }

  void _setFilter(List<FilterCondition> conditions) {
    final filter = filterFrom(conditions);
    _update(viewWith(_c.view, filter: filter, clearFilter: filter == null));
  }

  Future<void> _addFilter(TableData data) async {
    final cols = data.columns;
    final ci = await _choose(
      context,
      'Filter field',
      [for (final c in cols) c.title],
      icons: [for (final c in cols) fieldTypeIcon(c.type)],
    );
    if (ci == null || !mounted) return;
    final col = cols[ci];
    final ops = [
      for (final op in filterOpsFor(col.type))
        if (op != FilterOp.linksTo || widget.pickRelation != null) op,
    ];
    final oi = await _choose(context, col.title, [
      for (final op in ops) filterOpLabel(op),
    ]);
    if (oi == null || !mounted) return;
    final op = ops[oi];
    Object? value;
    if (op == FilterOp.linksTo) {
      value = (await widget.pickRelation!(
        context,
        col,
        '',
        allowCreate: false,
      ))?.id;
      if (value == null) return;
    } else if (filterOpNeedsValue(op)) {
      value = await _value(data, col, ci, op);
      if (value == null) return;
    }
    _setFilter([
      ...conditionsOf(_c.view.filter),
      FilterCondition(col.name, op, value),
    ]);
  }

  Future<Object?> _value(
    TableData data,
    TableColumn col,
    int ci,
    FilterOp op,
  ) async {
    if (op == FilterOp.anyOf) {
      final picked = await _chooseMany(context, col.title, col.options);
      return picked == null || picked.isEmpty ? null : picked;
    }
    if (col.type == ColumnType.date && op != FilterOp.withinDays) {
      final date = await showDatePicker(
        context: context,
        initialDate: DateTime.now(),
        firstDate: DateTime(1900),
        lastDate: DateTime(2200),
      );
      if (date == null) return null;
      return formatTableDate(date, [for (final r in data.rows) r[ci]]);
    }
    final text = await _askText(
      context,
      col.title,
      numeric: col.type == ColumnType.number || op == FilterOp.withinDays,
    );
    if (text == null || text.isEmpty) return null;
    if (op == FilterOp.withinDays) return int.tryParse(text);
    if (col.type == ColumnType.number) return num.tryParse(text);
    return text;
  }

  Future<void> _pickSort(TableData data) async {
    final cols = data.columns;
    final current = _c.view.sort.isEmpty
        ? 0
        : cols.indexWhere((c) => c.name == _c.view.sort.first.field) + 1;
    final i = await _choose(context, 'Sort by', [
      'None',
      for (final c in cols) c.title,
    ], current: current);
    if (i == null || !mounted) return;
    if (i == 0) return _update(viewWith(_c.view, sort: const []));
    final d = await _choose(context, cols[i - 1].title, const [
      'Ascending',
      'Descending',
    ], current: _c.view.sort.isEmpty || _c.view.sort.first.ascending ? 0 : 1);
    if (d == null) return;
    _update(
      viewWith(_c.view, sort: [SortKey(cols[i - 1].name, ascending: d == 0)]),
    );
  }

  void _toggleField(TableData data, String name, bool on) {
    final shown = _c.view.fields.isEmpty
        ? {for (final c in data.columns.skip(1)) c.name}
        : _c.view.fields.toSet();
    on ? shown.add(name) : shown.remove(name);
    final names = [
      for (final c in data.columns.skip(1))
        if (shown.contains(c.name)) c.name,
    ];
    _update(
      viewWith(
        _c.view,
        fields: names.length == data.columns.length - 1 ? const [] : names,
      ),
    );
  }

  Future<void> _saveAsView() async {
    final name = await askViewName(
      context,
      // An opened view is saved over itself unless it gets another name.
      initial:
          [
            for (final view in widget.savedViews)
              if (view.id == _c.view.id) view.name,
          ].firstOrNull ??
          'View ${widget.viewCount + 1}',
    );
    if (name == null || !mounted) return;
    final view = viewWith(
      _c.view,
      id: 'v${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      layout: _layout,
    );
    Navigator.pop(context);
    await widget.onSaveAsView!(view);
  }

  /// Whether the board shows exactly [saved], without later changes.
  bool _isOpen(DatabaseView saved) =>
      jsonEncode(saved.toJson()) == jsonEncode(_c.view.toJson()) &&
      _c.search.trim() == (saved.extra['search'] ?? '');

  Widget _heading(String id, String text) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (id != 'layout')
          Divider(key: Key('display-divider-$id'), height: kSpace16 * 2),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: kSpace4),
          child: Text(
            text,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _c,
    builder: (context, _) {
      final data = _c.data;
      final view = _c.view;
      if (data == null) return const AppSheet(title: 'Display', children: []);
      final shown = view.fields.isEmpty
          ? {for (final c in data.columns.skip(1)) c.name}
          : view.fields.toSet();
      final conditions = conditionsOf(view.filter);
      final custom = !isEditableFilter(view.filter);
      final narrowed =
          _c.search.trim().isNotEmpty ||
          view.filter != null ||
          view.sort.isNotEmpty ||
          view.group != null;
      Widget removeFilter(VoidCallback onPressed) => IconButton(
        tooltip: 'Remove filter',
        icon: const Icon(AppIcons.close),
        onPressed: onPressed,
      );
      return AppSheet(
        title: _layout == null ? 'Filter and group' : 'Display',
        children: [
          if (_layout == null)
            AppSearchField(
              controller: _search,
              hintText: 'Find in tasks',
              onChanged: _c.setSearch,
            )
          else ...[
            _heading('layout', 'Layout'),
            SegmentedButton<ViewLayout>(
              expandedInsets: EdgeInsets.zero,
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: ViewLayout.cards,
                  icon: Icon(Icons.view_agenda),
                  label: Text('Cards'),
                ),
                ButtonSegment(
                  value: ViewLayout.table,
                  icon: Icon(Icons.table_chart),
                  label: Text('Table'),
                ),
                ButtonSegment(
                  value: ViewLayout.board,
                  icon: Icon(Icons.view_week),
                  label: Text('Board'),
                ),
              ],
              selected: {_layout!},
              onSelectionChanged: (s) {
                setState(() => _layout = s.first);
                widget.onLayout!(s.first);
              },
            ),
            if (_layout == ViewLayout.table) ...[
              _heading('rows', 'Row height'),
              SegmentedButton<int>(
                key: const Key('display-row-lines'),
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 1, label: Text('1 line')),
                  ButtonSegment(value: 2, label: Text('2 lines')),
                  ButtonSegment(value: 3, label: Text('3 lines')),
                ],
                selected: {rowLinesOf(view)},
                onSelectionChanged: (s) =>
                    _update(viewWith(view, rowLines: s.first)),
              ),
              SwitchListTile(
                key: const Key('display-pin'),
                title: const Text('Pin header and first column'),
                value: pinnedOf(view) ?? true,
                onChanged: (on) => _update(viewWith(view, pinned: on)),
              ),
            ],
            _heading('fields', 'Fields'),
            for (final c in data.columns.skip(1))
              SwitchListTile(
                secondary: Icon(fieldTypeIcon(c.type), size: kIcon),
                title: Text(c.title),
                value: shown.contains(c.name),
                // Hiding the last field would bring every field back.
                onChanged: shown.length == 1 && shown.contains(c.name)
                    ? null
                    : (on) => _toggleField(data, c.name, on),
              ),
          ],
          if (widget.savedViews.isNotEmpty) ...[
            _heading('views', 'Saved views'),
            EdgeFade(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  spacing: kSpace8,
                  children: [
                    for (final saved in widget.savedViews)
                      InputChip(
                        key: Key('saved-view-${saved.id}'),
                        label: Text(saved.name),
                        selected: _isOpen(saved),
                        onPressed: () {
                          Navigator.pop(context);
                          widget.onOpenView?.call(saved);
                        },
                        onDeleted: () {
                          Navigator.pop(context);
                          widget.onRemoveView?.call(saved);
                        },
                        deleteButtonTooltipMessage: 'Remove view',
                      ),
                  ],
                ),
              ),
            ),
          ],
          _heading('filter', 'Filter'),
          if (custom)
            ListTile(
              leading: const Icon(Icons.filter_list, size: kIcon),
              title: const Text('Custom filter'),
              trailing: removeFilter(
                () => _update(viewWith(view, clearFilter: true)),
              ),
            )
          else ...[
            for (final (i, cond) in conditions.indexed)
              ListTile(
                leading: const Icon(Icons.filter_list, size: kIcon),
                title: Text(describeCondition(cond, data)),
                trailing: removeFilter(
                  () => _setFilter([...conditions]..removeAt(i)),
                ),
              ),
            TextButton.icon(
              style: TextButton.styleFrom(
                minimumSize: const Size(0, kMinTapTarget),
                alignment: Alignment.centerLeft,
              ),
              icon: const Icon(Icons.add),
              label: const Text('Add filter'),
              onPressed: () => _addFilter(data),
            ),
          ],
          _heading('sort', 'Sort and group'),
          ListTile(
            leading: const Icon(Icons.sort, size: kIcon),
            title: Text(describeSort(view.sort, data)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _pickSort(data),
          ),
          ListTile(
            leading: const Icon(AppIcons.folder, size: kIcon),
            title: Text(
              'Group by: ${[for (final c in data.columns)
                    if (c.name == view.group) c.title].firstOrNull ?? 'None'}',
            ),
            subtitle: switch (_layout) {
              ViewLayout.board => const Text("The board's columns"),
              _ => null,
            },
            trailing: const Icon(Icons.chevron_right),
            onTap: () => chooseGroupField(context, _c),
          ),
          if (widget.onQuickFilters != null && _c.quickFilters.isNotEmpty) ...[
            _heading('quick', 'Quick filters'),
            for (final f in _c.quickFilters)
              SwitchListTile(
                key: Key('quick-switch-${f.id}'),
                title: Text(f.label),
                value: !_hidden.contains(f.id),
                onChanged: (shown) => _setQuick(f.id, shown),
              ),
          ],
          if (widget.onSaveAsView != null && (_layout != null || narrowed)) ...[
            const SizedBox(height: kSpace16),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(kMinTapTarget),
              ),
              onPressed: _saveAsView,
              child: const Text('Save as view'),
            ),
          ],
        ],
      );
    },
  );
}
