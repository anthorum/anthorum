// Surface: tables
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/table.dart';

import '../ds/app_icons.dart';
import '../ds/constants.dart';
import '../ds/app_search_field.dart';
import '../ds/app_sheet.dart';
import '../ds/edge_fade.dart';
import '../ds/field_type_icons.dart';
import '../ds/property_field.dart' show kMostValues, valuesFound;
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

/// The words and icons of the layouts, in the order they are offered.
const layoutNames = {
  ViewLayout.cards: ('Cards', Icons.view_agenda),
  ViewLayout.table: ('Table', Icons.table_chart),
  ViewLayout.board: ('Board', Icons.view_week),
};

/// The choice of lines per row of a table.
SegmentedButton<int> rowHeightButton({
  required Key key,
  required DatabaseView view,
  required ValueChanged<int> onPick,
}) => SegmentedButton<int>(
  key: key,
  showSelectedIcon: false,
  segments: const [
    ButtonSegment(value: 1, label: Text('1 line')),
    ButtonSegment(value: 2, label: Text('2 lines')),
    ButtonSegment(value: 3, label: Text('3 lines')),
  ],
  selected: {rowLinesOf(view)},
  onSelectionChanged: (picked) => onPick(picked.first),
);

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

// Frame: view_name_dialog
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
    if (name.isNotEmpty) Navigator.pop(context, name);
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
      ValueListenableBuilder(
        valueListenable: _text,
        builder: (_, value, _) => FilledButton(
          onPressed: value.text.trim().isEmpty ? null : _done,
          child: const Text('Save'),
        ),
      ),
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
  // Next to its button on a large window, so the list shows each change.
  popover: true,
  popoverWidth: 400,
  // The value field of a filter stays above the keyboard.
  builder: (sheet) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
    child: _DisplayBody(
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
  ),
);

/// The fields a view can group by, and which choice is on: 0 is None, null a
/// field that is not offered.
({List<TableColumn> columns, int? current}) _groupChoices(
  DatabaseController controller,
) {
  // The title column (0) is never offered: a group per record is useless.
  final cols = (controller.data?.columns ?? const <TableColumn>[])
      .skip(1)
      .toList();
  final group = controller.view.group;
  final at = cols.indexWhere((c) => c.name == group);
  return (columns: cols, current: group == null ? 0 : (at < 0 ? null : at + 1));
}

void _setGroup(DatabaseController controller, TableColumn? column) =>
    controller.setView(
      column == null
          ? viewWith(controller.view, clearGroup: true)
          : viewWith(controller.view, group: column.name),
    );

/// Asks for the view's group field (or None) and applies it.
Future<void> chooseGroupField(
  BuildContext context,
  DatabaseController controller,
) async {
  final (:columns, :current) = _groupChoices(controller);
  final i = await _choose(context, 'Group by', [
    'None',
    for (final c in columns) c.title,
  ], current: current);
  if (i == null) return;
  _setGroup(controller, i == 0 ? null : columns[i - 1]);
}

/// A list sheet that marks [current]; returns the chosen index.
Future<int?> _choose(
  BuildContext context,
  String title,
  List<String> labels, {
  int? current,
}) => showAppSheet<int>(
  context,
  isScrollControlled: true,
  builder: (sheet) => AppSheet(
    title: title,
    children: [
      for (var i = 0; i < labels.length; i++)
        ListTile(
          title: Text(labels[i]),
          selected: i == current,
          trailing: i == current ? const Icon(Icons.check) : null,
          onTap: () => Navigator.pop(sheet, i),
        ),
    ],
  ),
);

/// Icon buttons of the sheet keep their full size on a desktop too.
final _iconTarget = IconButton.styleFrom(
  minimumSize: const Size.square(kMinTapTarget),
  visualDensity: VisualDensity.standard,
);

/// A drop-down menu that marks [current]. [builder] draws what opens it.
class _ChoiceMenu extends StatelessWidget {
  const _ChoiceMenu({
    required this.labels,
    required this.current,
    required this.onChoose,
    required this.builder,
    this.icons,
  });

  final List<String> labels;
  final List<IconData>? icons;
  final int? current;
  final ValueChanged<int> onChoose;
  final Widget Function(VoidCallback toggle) builder;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: [
      for (final (i, label) in labels.indexed)
        MergeSemantics(
          child: Semantics(
            selected: i == current,
            child: MenuItemButton(
              style: MenuItemButton.styleFrom(
                minimumSize: const Size(0, kMinTapTarget),
                visualDensity: VisualDensity.standard,
              ),
              leadingIcon: icons == null ? null : Icon(icons![i], size: kIcon),
              trailingIcon: i == current ? const Icon(Icons.check) : null,
              onPressed: () => onChoose(i),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 200),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        ),
    ],
    builder: (context, menu, _) =>
        builder(() => menu.isOpen ? menu.close() : menu.open()),
  );
}

/// What a condition asks for.
enum _ValueKind { none, options, date, number, text, relation }

_ValueKind _valueKind(ColumnType type, FilterOp op) {
  if (!filterOpNeedsValue(op)) return _ValueKind.none;
  return switch (op) {
    FilterOp.linksTo => _ValueKind.relation,
    FilterOp.anyOf => _ValueKind.options,
    FilterOp.withinDays => _ValueKind.number,
    _ when type == ColumnType.date => _ValueKind.date,
    _ when type == ColumnType.number => _ValueKind.number,
    _ => _ValueKind.text,
  };
}

/// Edits one filter in place: field, condition and value. [onChanged] gets
/// every complete condition, and null while something is missing.
class _FilterEditor extends StatefulWidget {
  const _FilterEditor({
    super.key,
    required this.data,
    required this.initial,
    required this.pickRelation,
    required this.onChanged,
    required this.onDone,
  });

  final TableData data;
  final FilterCondition? initial;
  final PickRelation? pickRelation;
  final ValueChanged<FilterCondition?> onChanged;
  final VoidCallback onDone;

  @override
  State<_FilterEditor> createState() => _FilterEditorState();
}

class _FilterEditorState extends State<_FilterEditor> {
  late int _field = widget.data.columns.indexWhere(
    (c) => c.name == widget.initial?.field,
  );
  late FilterOp? _op = _field < 0 ? null : widget.initial?.op;

  /// Null while the value is missing or can't be read.
  late Object? _value = _field < 0 ? null : widget.initial?.value;

  /// The title of a page picked here; no row has to link to it.
  String? _picked;

  /// What the search field above many values holds.
  String _find = '';
  late final _text = TextEditingController(
    text: switch (_value) {
      final String text => text,
      final num number => '$number',
      _ => '',
    },
  );

  TableColumn? get _column => _field < 0 ? null : widget.data.columns[_field];

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _changed() {
    final column = _column, op = _op;
    if (column == null || op == null) return widget.onChanged(null);
    final needsValue = filterOpNeedsValue(op);
    widget.onChanged(
      needsValue && _value == null
          ? null
          : FilterCondition(column.name, op, needsValue ? _value : null),
    );
  }

  void _set(Object? value) {
    setState(() => _value = value);
    _changed();
  }

  void _clearValue() {
    _value = null;
    _picked = null;
    _find = '';
    _text.clear();
  }

  List<FilterOp> _opsFor(TableColumn column) => [
    for (final op in filterOpsFor(column.type))
      if (op != FilterOp.linksTo || widget.pickRelation != null) op,
  ];

  void _setField(int index) {
    if (index == _field) return;
    setState(() {
      _field = index;
      _op = _opsFor(_column!).first;
      _clearValue();
    });
    _changed();
  }

  void _setOp(FilterOp op) {
    if (op == _op) return;
    final type = _column!.type;
    setState(() {
      // From "is before" to "is after" the date stays; other values don't fit.
      if (_valueKind(type, _op!) != _valueKind(type, op)) _clearValue();
      _op = op;
    });
    _changed();
  }

  Future<void> _pickDate() async {
    final first = DateTime(1900), last = DateTime(2200);
    final value = _value;
    final current = value is String ? parseTableDate(value) : null;
    final date = await showDatePicker(
      context: context,
      initialDate:
          current == null || current.isBefore(first) || current.isAfter(last)
          ? DateTime.now()
          : current,
      firstDate: first,
      lastDate: last,
    );
    if (date == null || !mounted) return;
    _set(formatTableDate(date, [for (final r in widget.data.rows) r[_field]]));
  }

  Future<void> _pickPage() async {
    final page = await widget.pickRelation!(
      context,
      _column!,
      '',
      allowCreate: false,
    );
    if (page == null || !mounted) return;
    _picked = page.title;
    _set(page.id);
  }

  Widget _menu({
    required Key key,
    required String label,
    required List<String> labels,
    required int? current,
    required ValueChanged<int> onChoose,
    List<IconData>? icons,
  }) => _ChoiceMenu(
    labels: labels,
    icons: icons,
    current: current,
    onChoose: onChoose,
    builder: (toggle) => MergeSemantics(
      child: Semantics(
        button: true,
        enabled: labels.isNotEmpty,
        child: InkWell(
          key: key,
          borderRadius: kRadiusListTile,
          onTap: labels.isEmpty ? null : toggle,
          child: InputDecorator(
            isEmpty: current == null,
            decoration: InputDecoration(
              labelText: label,
              border: kFieldBorder,
              enabled: labels.isNotEmpty,
              suffixIcon: const Icon(Icons.arrow_drop_down),
            ),
            child: current == null
                ? null
                : Text(
                    labels[current],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
          ),
        ),
      ),
    ),
  );

  Widget _pickButton(IconData icon, String label, VoidCallback? onPressed) =>
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          key: const Key('filter-value'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, kMinTapTarget),
            visualDensity: VisualDensity.standard,
          ),
          icon: Icon(icon),
          label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          onPressed: onPressed,
        ),
      );

  Widget _options(TableColumn column) {
    final value = _value;
    final picked = {
      if (value is List)
        for (final v in value) '$v',
    };
    // A value that no row has any more can still be taken off.
    final options = {...column.options, ...picked};
    if (options.isEmpty) return const Text('No values to choose from');
    final many = options.length > kMostValues;
    final shown = !many
        ? options
        : {...picked, ...valuesFound(options, _find).take(kMostValues)};
    final chips = EdgeFade(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          spacing: kSpace8,
          children: [
            for (final option in shown)
              FilterChip(
                label: Text(option),
                selected: picked.contains(option),
                // The fill shows the choice, so a chip keeps its width.
                showCheckmark: false,
                materialTapTargetSize: MaterialTapTargetSize.padded,
                visualDensity: VisualDensity.standard,
                onSelected: (on) {
                  final next = [
                    for (final o in options)
                      if (o == option ? on : picked.contains(o)) o,
                  ];
                  _set(next.isEmpty ? null : next);
                },
              ),
          ],
        ),
      ),
    );
    if (!many) return chips;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppSearchField(
          key: ValueKey('find-value-${column.name}'),
          hintText: 'Find a value',
          onChanged: (text) => setState(() => _find = text),
        ),
        chips,
      ],
    );
  }

  Widget _textField(
    Object? Function(String text) read, {
    bool number = false,
  }) => TextField(
    key: const Key('filter-value'),
    controller: _text,
    keyboardType: number ? TextInputType.number : TextInputType.text,
    textInputAction: TextInputAction.done,
    decoration: InputDecoration(
      labelText: 'Value',
      border: kFieldBorder,
      errorText: number && _value == null && _text.text.trim().isNotEmpty
          ? 'Not a number'
          : null,
    ),
    onChanged: (text) => _set(read(text.trim())),
  );

  Widget _valueField() {
    final column = _column, op = _op;
    if (column == null || op == null) return const SizedBox.shrink();
    return switch (_valueKind(column.type, op)) {
      _ValueKind.none => const SizedBox.shrink(),
      _ValueKind.options => _options(column),
      _ValueKind.text => _textField((text) => text.isEmpty ? null : text),
      _ValueKind.number => _textField(
        op == FilterOp.withinDays ? int.tryParse : num.tryParse,
        number: true,
      ),
      _ValueKind.date => _pickButton(
        Icons.event,
        _value == null ? 'Choose a date' : '$_value',
        _pickDate,
      ),
      _ValueKind.relation => _pickButton(
        AppIcons.link,
        _value == null
            ? 'Choose a page'
            : _picked ??
                  conditionValue(
                    FilterCondition(column.name, op, _value),
                    widget.data,
                  ),
        widget.pickRelation == null ? null : _pickPage,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final columns = widget.data.columns;
    final column = _column, op = _op;
    // A saved filter can hold a condition this field does not offer.
    final ops = column == null
        ? const <FilterOp>[]
        : {..._opsFor(column), ?op}.toList();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: kSpace8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: kSpace8,
        children: [
          Row(
            spacing: kSpace8,
            children: [
              Expanded(
                child: _menu(
                  key: const Key('filter-field'),
                  label: 'Field',
                  labels: [for (final c in columns) c.title],
                  icons: [for (final c in columns) fieldTypeIcon(c.type)],
                  current: _field < 0 ? null : _field,
                  onChoose: _setField,
                ),
              ),
              Expanded(
                child: _menu(
                  key: const Key('filter-condition'),
                  label: 'Condition',
                  labels: [for (final op in ops) filterOpLabel(op)],
                  current: op == null ? null : ops.indexOf(op),
                  onChoose: (i) => _setOp(ops[i]),
                ),
              ),
            ],
          ),
          Row(
            spacing: kSpace8,
            children: [
              Expanded(child: _valueField()),
              TextButton(
                key: const Key('filter-done'),
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, kMinTapTarget),
                  visualDensity: VisualDensity.standard,
                ),
                onPressed: widget.onDone,
                child: const Text('Done'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// Frame: db_display_sheet, board_filter_sheet, filter_editor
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

  /// The place of the filter being edited; a new one is last. Null: none.
  int? _editing;

  /// What stood there when the editor opened; null for a new filter.
  FilterCondition? _before;
  Key _editorKey = UniqueKey();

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

  void _edit(int? at) => setState(() {
    final conditions = conditionsOf(_c.view.filter);
    _editing = at;
    _before = at == null || at >= conditions.length ? null : conditions[at];
    _editorKey = UniqueKey();
  });

  /// Puts [next] in the place of the edited filter. While the editor is
  /// incomplete ([next] is null) the filter from before it holds.
  void _applyEdit(FilterCondition? next) {
    final at = _editing!;
    final conditions = [...conditionsOf(_c.view.filter)];
    final condition = next ?? _before;
    final applied = at < conditions.length;
    if (condition == null && !applied) return;
    if (applied) conditions.removeAt(at);
    if (condition != null) conditions.insert(at, condition);
    _setFilter(conditions);
  }

  void _removeFilter(int at) {
    final editing = _editing;
    if (editing == at) {
      _edit(null);
    } else if (editing != null && at < editing) {
      setState(() => _editing = editing - 1);
    }
    final conditions = [...conditionsOf(_c.view.filter)];
    if (at < conditions.length) _setFilter(conditions..removeAt(at));
  }

  void _setSort(TableColumn? column) {
    if (column != null && column.name == _c.view.sort.firstOrNull?.field) {
      return;
    }
    _update(
      viewWith(_c.view, sort: [if (column != null) SortKey(column.name)]),
    );
  }

  /// Turns the first sort field around; a saved view can have more of them.
  void _flipSort() {
    final first = _c.view.sort.first;
    _update(
      viewWith(
        _c.view,
        sort: [
          SortKey(first.field, ascending: !first.ascending),
          ..._c.view.sort.skip(1),
        ],
      ),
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
      final groups = _groupChoices(_c);
      final narrowed =
          _c.search.trim().isNotEmpty ||
          view.filter != null ||
          view.sort.isNotEmpty ||
          view.group != null;
      Widget removeFilter(VoidCallback onPressed) => IconButton(
        tooltip: 'Remove filter',
        style: _iconTarget,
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
              segments: [
                for (final MapEntry(:key, value: (name, icon))
                    in layoutNames.entries)
                  ButtonSegment(
                    value: key,
                    icon: Icon(icon),
                    label: Text(name),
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
              rowHeightButton(
                key: const Key('display-row-lines'),
                view: view,
                onPick: (lines) => _update(viewWith(view, rowLines: lines)),
              ),
              SwitchListTile(
                key: const Key('display-pin'),
                title: const Text('Pin header and first column'),
                value: effectivePin(view, MediaQuery.sizeOf(context).width),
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
            for (var i = 0; i < conditions.length || i == _editing; i++) ...[
              ListTile(
                leading: const Icon(Icons.filter_list, size: kIcon),
                title: Text(
                  i < conditions.length
                      ? describeCondition(conditions[i], data)
                      : 'New filter',
                ),
                trailing: removeFilter(() => _removeFilter(i)),
                onTap: i == _editing ? null : () => _edit(i),
              ),
              if (i == _editing)
                _FilterEditor(
                  key: _editorKey,
                  data: data,
                  initial: _before,
                  pickRelation: widget.pickRelation,
                  onChanged: _applyEdit,
                  onDone: () => _edit(null),
                ),
            ],
            TextButton.icon(
              style: TextButton.styleFrom(
                minimumSize: const Size(0, kMinTapTarget),
                visualDensity: VisualDensity.standard,
                alignment: Alignment.centerLeft,
              ),
              icon: const Icon(Icons.add),
              label: const Text('Add filter'),
              // One unfinished filter at a time.
              onPressed: _editing == conditions.length
                  ? null
                  : () => _edit(conditions.length),
            ),
          ],
          _heading('sort', 'Sort and group'),
          _ChoiceMenu(
            labels: ['None', for (final c in data.columns) c.title],
            current: view.sort.isEmpty
                ? 0
                : data.columns.indexWhere(
                        (c) => c.name == view.sort.first.field,
                      ) +
                      1,
            onChoose: (i) => _setSort(i == 0 ? null : data.columns[i - 1]),
            builder: (toggle) => ListTile(
              leading: const Icon(Icons.sort, size: kIcon),
              title: Text(describeSort(view.sort, data)),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (view.sort.isNotEmpty)
                    IconButton(
                      tooltip: view.sort.first.ascending
                          ? 'Sort descending'
                          : 'Sort ascending',
                      style: _iconTarget,
                      icon: Icon(
                        view.sort.first.ascending
                            ? Icons.arrow_upward
                            : Icons.arrow_downward,
                      ),
                      onPressed: _flipSort,
                    ),
                  const Icon(Icons.arrow_drop_down),
                ],
              ),
              onTap: toggle,
            ),
          ),
          _ChoiceMenu(
            labels: ['None', for (final c in groups.columns) c.title],
            current: groups.current,
            onChoose: (i) =>
                _setGroup(_c, i == 0 ? null : groups.columns[i - 1]),
            builder: (toggle) => ListTile(
              leading: const Icon(AppIcons.folder, size: kIcon),
              title: Text(
                'Group by: ${[for (final c in data.columns)
                      if (c.name == view.group) c.title].firstOrNull ?? 'None'}',
              ),
              subtitle: switch (_layout) {
                ViewLayout.board => const Text("The board's columns"),
                _ => null,
              },
              trailing: const Icon(Icons.arrow_drop_down),
              onTap: toggle,
            ),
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
