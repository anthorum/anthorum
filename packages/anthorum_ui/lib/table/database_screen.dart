import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/write_turns.dart' show createInTurn;
import 'package:anthorum_core/anthorum_core.dart'
    show
        AddFieldStatus,
        Board,
        NoteRef,
        Ontology,
        UnreadableSettings,
        VaultIndex,
        VaultStorage,
        boardPath,
        erInstanceBoard,
        erSchemaBoard,
        writeBoard;

import '../ds/app_icons.dart';
import 'board_filter.dart' show activeFilterChips;
import '../ds/constants.dart';
import '../ds/app_empty_state.dart';
import '../ds/app_search_field.dart';
import '../ds/app_sheet.dart';
import '../ds/kind_menu.dart';
import '../ds/library_toolbar.dart';
import '../ds/record_card.dart';
import '../ds/dialogs.dart';
import '../ds/snack.dart';
import '../ds/loading.dart';
import 'add_field_dialog.dart';
import 'column_menu.dart';
import 'cell_editor.dart';
import 'conflict_dialog.dart';
import 'database_board.dart';
import 'database_controller.dart';
import 'database_view_store.dart';
import 'display_sheet.dart';
import 'list_shell.dart';
import 'quick_filters.dart';
import 'record_list.dart';
import 'record_peek.dart';
import 'table_grid.dart';

/// A rows diagram draws at most this many cards: 5099 made a blank board on the P30 and a 60 s print (W64.38h).
const kDiagramMaxRows = 300;

/// What the Diagram menu entry needs to draw and save a board. A screen
/// without it has no Diagram entry.
class DatabaseDiagram {
  const DatabaseDiagram({
    required this.storage,
    required this.index,
    required this.ontology,
    this.entityId,
    required this.onOpenBoard,
  });
  final VaultStorage storage;
  final VaultIndex? index;
  final Ontology ontology;

  /// The entity the database belongs to; the board is pinned to it.
  final String? entityId;

  /// Opens the saved board.
  final void Function(BuildContext context, Board board) onOpenBoard;
}

/// What an empty table says: what belongs in it and how to add one.
@visibleForTesting
String emptyTableHint(
  String kind, {
  required bool canNew,
  required bool narrowed,
}) {
  if (narrowed) return 'Nothing matches here yet.';
  if (kind.isEmpty) {
    return canNew
        ? 'This table has no rows yet. Press New to add one.'
        : 'This table has no rows yet.';
  }
  final what = 'Pages of the kind “$kind” are listed here.';
  return canNew
      ? '$what Press New to add one.'
      : '$what Give a page this kind and it appears.';
}

// Frame: db_people_cards, db_board, db_people_grid_desktop, db_typst_cards
/// A database destination embedded in the Library shell.
class DatabaseScreen extends StatefulWidget {
  const DatabaseScreen({
    super.key,
    required this.controller,
    required this.title,
    this.kind = '',
    required this.icon,
    this.store,
    this.onOpenPath,
    this.onOpenUrl,
    this.onNew,
    this.onAddField,
    this.initialLayout,
    this.onViewChanged,
    this.onCopySaved,
    this.leading,
    this.pickRelation,
    this.diagram,
    this.recordActions,
    this.rowPicture,
    this.list,
  });

  /// Set for a list inside another page ([ListShell]).
  final ListShell? list;

  /// What stands before a row's name in the table, such as a face.
  final Widget Function(int row)? rowPicture;

  final DatabaseDiagram? diagram;

  /// Extra controls in a record's peek (News desk decisions).
  final RecordActions? recordActions;
  final DatabaseController controller;
  final String title;
  final String kind;
  final IconData icon;
  final DatabaseViewStore? store;
  final void Function(String path)? onOpenPath;
  final void Function(String url)? onOpenUrl;
  final VoidCallback? onNew;
  final ViewLayout? initialLayout;
  final void Function(DatabaseView)? onViewChanged;
  final void Function(String path)? onCopySaved;
  final Widget? leading;

  /// Picks a note for a link field; without it link fields are read-only.
  final PickRelation? pickRelation;
  final Future<AddFieldStatus> Function({
    required String key,
    required String type,
    String? label,
    List<String> options,
    bool multiple,
    String? range,
  })?
  onAddField;

  @override
  State<DatabaseScreen> createState() => _DatabaseScreenState();
}

class _DatabaseScreenState extends State<DatabaseScreen> {
  static const _maxFields = 4;

  ViewLayout _layout = ViewLayout.cards;
  bool _searching = false;
  final _search = TextEditingController();

  TableChanges? _conflictShownFor;

  // The side panel: the record it opened on (null while closed), and whether
  // the screen is wide enough for it (set while building).
  int? _panelRow;
  bool _editingRich = false; // its dialog still holds the text
  bool _wide = false;
  bool _panelClosing = false;
  final _panel = GlobalKey<RecordSidePanelState>();

  DatabaseController get _c => widget.controller;

  // A database opened on a saved view scrolls the chip row to it once.
  final _openingChip = GlobalKey();
  late final _openingId = _c.view.id == 'all' ? null : _c.view.id;
  late String? _openingView = _openingId;

  void _showOpeningChip() {
    if (_openingView == null || _c.data == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final chip = _openingChip.currentContext;
      if (!mounted || _openingView == null || chip == null) return;
      _openingView = null;
      Scrollable.ensureVisible(chip, alignment: 0.5);
    });
  }

  @override
  void initState() {
    super.initState();
    _layout = widget.initialLayout ?? ViewLayout.cards;
    _c.addListener(_onController);
    _c.conflictScreen = this;
    _showOpeningChip();
    _tellDamagedViews();
  }

  /// Says that the views file is damaged, with "Start again"; the list opens
  /// without its saved views.
  void _tellDamagedViews() {
    final problem = widget.store?.problem;
    if (problem is! UnreadableSettings) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) showSettingsError(context, 'Views not read', problem);
    });
  }

  Future<void> _refresh() async {
    await _c.reload();
    final error = _c.loadError;
    // The rows of before stay on screen.
    if (error == null || _c.data == null || !mounted) return;
    showError(ScaffoldMessenger.of(context), 'read the table', error);
  }

  @override
  void didUpdateWidget(DatabaseScreen old) {
    super.didUpdateWidget(old);
    if (old.store != widget.store) _tellDamagedViews();
    if (old.controller != widget.controller) {
      _leaveController(old.controller);
      widget.controller
        ..addListener(_onController)
        ..conflictScreen = this;
      // The replacement shows what the user had chosen.
      widget.controller.setView(old.controller.view);
      widget.controller.setSearch(old.controller.search);
      final preset = old.controller.linksToPreset;
      if (preset != null) {
        widget.controller.showLinksTo(
          preset.field,
          preset.id,
          title: preset.title,
        );
      }
    }
  }

  /// Shows the conflict dialog once for each refused save.
  void _onController() {
    _showOpeningChip();
    final pending = _c.pendingChanges;
    if (pending == null) {
      _conflictShownFor = null;
    } else if (_c.hasConflict && !identical(pending, _conflictShownFor)) {
      _conflictShownFor = pending;
      final before = _c.data!;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _conflict(pending, before),
      );
    }
  }

  /// The typed values of a refused save go back on screen: the table is read
  /// again, and the record opens with them.
  Future<void> _keepEditing(TableChanges refused, TableData before) async {
    // A cell's own dialog still holds its text, and so does the record of that
    // row when it is still open. Both go on with the table read again.
    final refusedRow = refused.edited.keys.firstOrNull ?? -1;
    final open =
        _editingRich || _c.openRecords.any((r) => r.openRow == refusedRow);
    await _c.reload();
    if (open || !mounted || _c.data == null) return;
    if (refused.edited.entries.firstOrNull case final edit?) {
      await _openTyped(_c.typedAfter(before, edit.key, edit.value));
    } else if (refused.added.firstOrNull case final added?) {
      await _openTyped(_c.typedAfter(before, -1, added));
    }
  }

  /// Opens the record with typed values that are not in the table, and says
  /// what another writer changed there.
  Future<void> _openTyped(
    ({int? row, List<String> values, List<int> theirs}) typed,
  ) => showRecordPeek(
    context,
    controller: _c,
    row: typed.row ?? -1,
    draft: typed.values,
    notice: _c.theirsNotice(typed.row, typed.theirs),
    onOpenPath: widget.onOpenPath,
    onOpenUrl: widget.onOpenUrl,
    pickRelation: widget.pickRelation,
    recordActions: widget.recordActions,
  );

  Future<void> _keepUnsaved(UnsavedRow unsaved) => keepUnsavedRow(
    context,
    _c,
    unsaved,
    onOpenPath: widget.onOpenPath,
    onOpenUrl: widget.onOpenUrl,
    pickRelation: widget.pickRelation,
    recordActions: widget.recordActions,
  );

  Future<void> _conflict(TableChanges refused, TableData before) async {
    if (!mounted) return;
    final choice = await showConflictDialog(
      context,
      file: widget.onCopySaved != null,
      canCopy: widget.onCopySaved != null && !(_c.data?.fixedColumns ?? true),
    );
    if (!mounted) return;
    switch (choice) {
      case ConflictChoice.reload:
        await _c.discardEdits();
      case ConflictChoice.copy:
        final path = await _c.saveCopy();
        if (!mounted) return;
        if (path == null) {
          showSnack(context, 'Could not save a copy');
          // Still refused: the question stays until it has an answer.
          return _conflict(refused, before);
        }
        widget.onCopySaved?.call(path);
      case null:
        await _keepEditing(refused, before);
    }
  }

  bool get _fileTable => !(_c.data?.fixedColumns ?? true);

  void _leaveController(DatabaseController controller) {
    controller.removeListener(_onController);
    if (identical(controller.conflictScreen, this)) {
      controller.conflictScreen = null;
    }
  }

  @override
  void dispose() {
    _leaveController(_c);
    _search.dispose();
    super.dispose();
  }

  void _toggleSearch() {
    setState(() => _searching = !_searching);
    if (!_searching) {
      _search.clear();
      _c.setSearch('');
    }
  }

  void _peek(int row) {
    if (widget.list case final list?) return list.openRow(row);
    if (!_wide) {
      unawaited(
        showRecordPeek(
          context,
          controller: _c,
          row: row,
          onOpenPath: widget.onOpenPath,
          onOpenUrl: widget.onOpenUrl,
          pickRelation: widget.pickRelation,
          recordActions: widget.recordActions,
        ),
      );
    } else if (_panelRow == null) {
      setState(() => _panelRow = row);
    } else {
      unawaited(_panel.currentState?.show(row));
    }
  }

  /// A mouse click edits an editable cell in place, any other cell opens the
  /// record.
  Future<void> _cellClick(int row, int column, Rect cell) async {
    final data = _c.data;
    if (data == null) return;
    if (!cellEditableInPlace(data, row, column)) return _peek(row);
    final old = column < data.rows[row].length ? data.rows[row][column] : '';
    if (data.richSources[row]?[column] != null) {
      _editingRich = true;
      final saved = await editRichTableCell(
        context,
        _c,
        row,
        column,
      ).whenComplete(() => _editingRich = false);
      if (saved != null && mounted) await _c.reload();
      return;
    }
    final String? next;
    if (data.columns[column].type == ColumnType.entity) {
      final pick = widget.pickRelation;
      if (pick == null) return _peek(row);
      final note = await pick(
        context,
        data.columns[column],
        old,
        anchor: cell,
        rowPath: row < data.rowPaths.length ? data.rowPaths[row] : null,
      );
      next = note == null || note.id.isEmpty
          ? null
          : linkAdded(old, data.columns[column], note.id, note.title);
    } else {
      next = await editCellInPlace(
        context,
        cell: cell,
        column: data.columns[column],
        value: old,
        columnValues: data.fixedColumns
            ? null
            : [for (final r in data.rows) column < r.length ? r[column] : ''],
      );
    }
    if (!mounted || next == null || next == old) return;
    var values = [
      ...data.rows[row],
      for (var i = data.rows[row].length; i < data.columns.length; i++) '',
    ];
    values[column] = next;
    // The table can be read again while the cell is open, and while the edit
    // waits for the write before it.
    if (!identical(_c.data, data)) {
      final typed = _c.typedAfter(data, row, values);
      if (typed.row == null) {
        return _keepUnsaved((row: null, values: typed.values, notice: null));
      }
      if (typed.theirs.isNotEmpty) return _openTyped(typed);
      row = typed.row!;
      values = typed.values;
    }
    final controller = _c;
    final navigator = Navigator.of(context);
    final asked = _c.data!;
    final before = List.of(asked.rows[row]);
    final result = await commitRowWithSnack(context, _c, row, values, count: 1);
    if (!mounted &&
        (result == SaveResult.failed || result == SaveResult.changedOnDisk)) {
      return keepLeftRow(
        navigator,
        controller,
        TableData(
          title: asked.title,
          columns: asked.columns,
          rows: List.of(asked.rows)..[row] = before,
          rowPaths: asked.rowPaths,
        ),
        row,
        values,
        recordActions: widget.recordActions,
        onOpenUrl: widget.onOpenUrl,
        pickRelation: widget.pickRelation,
      );
    }
    if (result == SaveResult.failed && mounted) {
      if (!identical(_c.data, asked)) {
        final typed = _c.typedAfter(asked, row, values);
        if (typed.theirs.isNotEmpty) return _openTyped(typed);
        return _keepUnsaved((
          row: typed.row,
          values: typed.values,
          notice: null,
        ));
      }
      await _keepUnsaved((row: row, values: values, notice: null));
    }
  }

  // Header and footer rows of a note table are not records (W58.15).
  int get _recordCount =>
      (_c.data?.rows.length ?? 0) - (_c.data?.fixedRows.length ?? 0);
  int get _shownCount => _c.rows
      .where((r) => !(_c.data?.fixedRows.containsKey(r) ?? false))
      .length;

  /// Commits the shown record, removes the panel, then opens [path].
  Future<void> _closePanel(String? path) async {
    if (_panelRow == null || _panelClosing) return;
    _panelClosing = true;
    final controller = _c;
    final navigator = Navigator.of(context);
    final unsaved = await _panel.currentState?.close();
    _panelClosing = false;
    if (!mounted) {
      if (unsaved == null) return;
      return keepLeftUnsaved(
        navigator,
        controller,
        unsaved,
        recordActions: widget.recordActions,
        onOpenUrl: widget.onOpenUrl,
        pickRelation: widget.pickRelation,
      );
    }
    setState(() => _panelRow = null);
    if (unsaved != null) return _keepUnsaved(unsaved);
    if (path != null) widget.onOpenPath?.call(path);
  }

  void _newRow() => showRecordPeek(
    context,
    controller: _c,
    isNew: true,
    onOpenPath: widget.onOpenPath,
    onOpenUrl: widget.onOpenUrl,
  );

  Future<void> _copyRow(List<String> names, List<String> row) async {
    await Clipboard.setData(ClipboardData(text: rowsToTsv(names, [row])));
    if (mounted) showSnack(context, 'Copied');
  }

  List<TableColumn> _fieldsFor(TableData data) {
    final named = _c.view.fields;
    if (named.isNotEmpty) {
      return [
        for (final name in named)
          for (final col in data.columns)
            if (col.name == name) col,
      ];
    }
    return data.columns
        .skip(1)
        .where((col) => col.name != 'Tags')
        .take(_maxFields)
        .toList();
  }

  /// Asks Schema or These rows, then saves the drawing as a new board.
  Future<void> _diagram() async {
    final d = widget.diagram;
    if (d == null) return;
    final choice = await showAppSheet<String>(
      context,
      builder: (_) => _DiagramSheet(title: widget.title, rows: _c.rows.length),
    );
    if (choice == null || !mounted) return;
    try {
      final kinds = [if (widget.kind.isNotEmpty) widget.kind];
      final data = _c.data;
      final notes = {
        for (final n in d.index?.notes ?? const <NoteRef>[]) n.path: n,
      };
      final drawn = choice == 'schema'
          ? erSchemaBoard(d.ontology, kinds)
          : erInstanceBoard([
              for (final i in _c.rows.take(kDiagramMaxRows))
                if (data != null && i < data.rowPaths.length)
                  ?notes[data.rowPaths[i]],
            ], d.ontology);
      final first =
          'diagram-${widget.kind.isEmpty ? 'rows' : widget.kind}-$choice';
      Board named(String id) => Board.fromJson({
        ...drawn.toJson(),
        'id': id,
        'title': '${widget.title} ${choice == 'schema' ? 'schema' : 'diagram'}',
        if (d.entityId != null)
          'scope': {...drawn.scopeExtra, 'entity': d.entityId},
      });
      var board = named(first);
      // Two made at once each get a file of their own.
      for (
        var n = 2;
        !await createInTurn(
          d.storage,
          boardPath(board.id),
          () => writeBoard(d.storage, board),
        );
        n++
      ) {
        board = named('$first-$n');
      }
      if (!mounted) return;
      if (choice != 'schema' && _c.rows.length > kDiagramMaxRows) {
        showSnack(
          context,
          'Drew the first $kDiagramMaxRows of ${_c.rows.length} rows. Filter the table to pick others.',
        );
      }
      d.onOpenBoard(context, board);
    } catch (error, stack) {
      if (!mounted) return;
      showError(
        ScaffoldMessenger.of(context),
        'create the diagram',
        error,
        stack: stack,
      );
    }
  }

  Future<void> _display() async {
    final before = jsonEncode(viewWith(_c.view, layout: _layout).toJson());
    await _showDisplay();
    if (!mounted) return;
    final view = viewWith(_c.view, layout: _layout);
    if (jsonEncode(view.toJson()) != before) widget.onViewChanged?.call(view);
  }

  Future<void> _showDisplay() => showDisplaySheet(
    context,
    controller: _c,
    layout: _layout,
    onLayout: _setLayout,
    onSaveAsView: widget.store == null ? null : _saveAsView,
    viewCount: widget.store?.views.views.length ?? 1,
    hiddenQuickFilters: _hiddenQuick,
    onQuickFilters: widget.store == null ? null : _setHiddenQuick,
    pickRelation: widget.pickRelation,
  );

  void _setLayout(ViewLayout layout) {
    if (layout == _layout) return;
    setState(() => _layout = layout);
    // A table reports once, when its Display sheet closes.
    if (widget.list != null) {
      widget.onViewChanged?.call(viewWith(_c.view, layout: layout));
    }
  }

  Set<String> get _hiddenQuick =>
      hiddenQuickFilters(widget.store?.views ?? DatabaseViews.defaults());

  List<QuickFilter> get _visibleQuick =>
      visibleQuickFilters(_c.quickFilters, _hiddenQuick);

  Future<bool> _setHiddenQuick(Set<String> next) async {
    final store = widget.store!;
    final saved = await _writeViews(
      store.views.views,
      extra: withHiddenQuickFilters(store.views, next).extra,
    );
    if (saved && next.contains(_c.quickFilter?.id)) _c.setQuickFilter(null);
    return saved;
  }

  void _addField() => showAddFieldDialog(
    context,
    kinds: widget.diagram?.ontology.classes.keys ?? const [],
    onAdd:
        ({
          required key,
          required type,
          label,
          options = const [],
          multiple = false,
          range,
        }) async {
          final status = await widget.onAddField!(
            key: key,
            type: type,
            label: label,
            options: options,
            multiple: multiple,
            range: range,
          );
          if (status == AddFieldStatus.added) unawaited(_refresh());
          return status;
        },
  );

  /// Writes [next] through the store and reports the outcome; true when saved.
  Future<bool> _writeViews(
    List<DatabaseView> next, {
    Map<String, Object?>? extra,
  }) async {
    final store = widget.store!;
    final result = await store.save(
      DatabaseViews(next, extra: extra ?? store.views.extra),
    );
    if (!mounted) return false;
    switch (result) {
      case ViewSaveResult.saved:
        setState(() {});
        return true;
      case ViewSaveResult.unchanged:
        return false;
      case ViewSaveResult.blocked:
        showSettingsError(context, 'Views not saved', store.problem!);
      case ViewSaveResult.changedOnDisk:
        await store.load();
        if (!mounted) return false;
        setState(() {});
        showSnack(context, 'Views changed on another device. Reloaded.');
      case ViewSaveResult.failed:
        showSnack(context, 'Could not save views.');
    }
    return false;
  }

  Future<void> _saveAsView(DatabaseView view) async {
    if (await _writeViews([...widget.store!.views.views, view])) {
      _c.setView(view);
    }
  }

  /// A card dropped on another column writes the group field of its row.
  void _move(int row, RowGroup from, RowGroup to) {
    final data = _c.data;
    if (data == null) return;
    final column = data.columns.indexWhere((c) => c.name == _c.view.group);
    if (column < 0) return;
    final values = List<String>.of(data.rows[row]);
    values[column] = movedCell(
      values[column],
      data.columns[column],
      fromKey: from.key,
      toKey: to.key,
      toName: to.name,
    );
    commitRowWithSnack(context, _c, row, values, count: 1);
  }

  void _select(DatabaseView v) {
    // In a list "All" takes everything chosen away; the layout stays.
    if (widget.list case final list? when v.id == 'all') {
      _c.setQuickFilter(null);
      _c.setView(
        _tree
            ? viewWith(list.home, extra: {ListShell.treeKey: true})
            : list.home,
      );
      return;
    }
    // With a quick chip on, the shown view's chip only clears that chip and
    // keeps unsaved edits such as the Board grouping.
    if (v.id == _c.view.id && _c.quickFilter != null) {
      _c.setQuickFilter(null);
      return;
    }
    // The layout chosen with the switch is not stored in the view: keep it
    // when the view already shown is selected again.
    if (v.id != _c.view.id) _setLayout(v.layout);
    _c.setQuickFilter(null);
    _c.setView(v);
  }

  Future<void> _chipMenu(DatabaseView v, Offset at) async {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        at & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: const [
        // Surface: tables
        PopupMenuItem(value: 'rename', child: Text('Rename')),
        // Surface: tables
        PopupMenuItem(value: 'delete', child: Text('Delete')),
      ],
    );
    if (choice == null || !mounted) return;
    final views = widget.store!.views.views;
    if (choice == 'rename') {
      final name = await askViewName(context, initial: v.name);
      if (name == null) return;
      await _writeViews([
        for (final w in views)
          if (w.id == v.id)
            DatabaseView(
              id: w.id,
              name: name,
              layout: w.layout,
              filter: w.filter,
              sort: w.sort,
              group: w.group,
              fields: w.fields,
              widths: w.widths,
              extra: w.extra,
            )
          else
            w,
      ]);
    } else if (await showConfirmDialog(
      context,
      title: 'Delete view?',
      message: 'View "${v.name}" is removed. Records are not affected.',
      confirmLabel: 'Delete',
      destructive: true,
    )) {
      final rest = [
        for (final w in views)
          if (w.id != v.id) w,
      ];
      if (await _writeViews(rest) && _c.view.id == v.id) _select(rest.first);
    }
  }

  Widget _card(TableData data, List<TableColumn> cols, int row) => RecordRow(
    key: Key('record-card-$row'),
    label: data.fixedRows[row],
    title: data.rows[row].first,
    line: recordLine([
      for (final col in cols)
        (column: col, value: data.rows[row][data.columns.indexOf(col)]),
    ]),
    leading: _avatar(data.rows[row].first, row),
    locked: data.isLocked(row),
    onTap: () => _peek(row),
    // Kind rows stay inert: without a handler a long press falls through to onTap.
    onLongPress: data.fixedColumns
        ? () {}
        : () =>
              _copyRow([for (final c in data.columns) c.name], data.rows[row]),
  );

  Widget _avatar(String title, int row) =>
      widget.rowPicture?.call(row) ??
      RecordAvatar(
        icon: widget.icon,
        name: widget.kind == 'person' ? title : '',
      );

  bool get _canNew =>
      (widget.onNew != null || _fileTable) && !(_c.data?.readOnly ?? true);

  /// Why Board cards cannot be dragged, or nothing when they can.
  Widget _lockLine(ThemeData theme, TableData data) {
    String? reason;
    final group = _c.view.group;
    if (_layout == ViewLayout.board && group != null) {
      if (data.readOnly) {
        reason = 'this database is read-only';
      } else if (data.columns.any((c) => c.name == group && c.readOnly)) {
        final title = data.columns.firstWhere((c) => c.name == group).title;
        reason = '$title is filled in by the app';
      }
    }
    if (reason == null) return const SizedBox.shrink();
    final color = theme.colorScheme.onSurfaceVariant;
    return Padding(
      key: const Key('board-lock-line'),
      padding: const EdgeInsets.symmetric(
        horizontal: kSpace16,
        vertical: kSpace4,
      ),
      child: Row(
        children: [
          Icon(Icons.lock, size: kIconInline, color: color),
          const SizedBox(width: kSpace8),
          Expanded(
            child: Text(
              'Cards cannot be moved here: $reason.',
              style: theme.textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }

  Widget _header(ThemeData theme) => Padding(
    // With a back button the row sits like the shell's bar (buttons kSpace4
    // from the edges), which also leaves a narrow phone room for the title.
    padding: EdgeInsets.only(
      left: widget.leading != null ? kSpace4 : kSpace16,
      right: kSpace4,
    ),
    child: Row(
      children: [
        if (widget.leading != null)
          SizedBox.square(dimension: kMinTapTarget, child: widget.leading),
        // On a phone the back button, or the longer "12 of 89", leaves no
        // room for it next to the three actions; every row carries the
        // kind's picture anyway.
        if (MediaQuery.sizeOf(context).width >= 600 ||
            (widget.leading == null && _shownCount == _recordCount)) ...[
          Icon(widget.icon, color: theme.colorScheme.primary),
          const SizedBox(width: kSpace8),
        ],
        // On a narrow phone the title gives way; the count stays whole.
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  widget.title,
                  key: const Key('database-title'),
                  style: theme.textTheme.titleLarge,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                _shownCount == _recordCount
                    ? ' · $_shownCount'
                    : ' · $_shownCount of $_recordCount',
                key: const Key('database-count'),
                style: theme.textTheme.titleMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                maxLines: 1,
              ),
            ],
          ),
        ),
        IconButton(
          key: const Key('database-search'),
          tooltip: 'Search',
          icon: const Icon(Icons.search),
          onPressed: _toggleSearch,
        ),
        // Cards, Table or Board is chosen here.
        IconButton(
          key: const Key('database-display'),
          tooltip: 'Display',
          icon: const Icon(Icons.tune),
          onPressed: _display,
        ),
        PopupMenuButton<String>(
          key: const Key('database-more'),
          tooltip: 'More',
          icon: const Icon(AppIcons.overflowVertical),
          onSelected: (v) => switch (v) {
            'display' => _display(),
            'diagram' => _diagram(),
            'add-field' => _addField(),
            'columns' => showColumnList(context, _c),
            'refresh' => _refresh(),
            _ => null,
          },
          itemBuilder: (_) => [
            if (widget.diagram != null)
              // Surface: diagrams
              const PopupMenuItem(value: 'diagram', child: Text('Diagram')),
            // Surface: tables
            const PopupMenuItem(value: 'display', child: Text('Display…')),
            if (_fileTable && !(_c.data?.readOnly ?? true))
              // Surface: tables
              const PopupMenuItem(value: 'columns', child: Text('Columns…')),
            if (widget.onAddField != null && !_fileTable)
              // Surface: tables
              const PopupMenuItem(
                value: 'add-field',
                child: Text('Add field…'),
              ),
            // Surface: tables
            const PopupMenuItem(value: 'refresh', child: Text('Refresh')),
          ],
        ),
        // A wide table has its own control row, with New at its end.
        if (_wide && _layout != ViewLayout.table && _canNew)
          Padding(
            padding: const EdgeInsets.only(left: kSpace8, right: kSpace12),
            child: _newButton(),
          ),
      ],
    ),
  );

  Widget _newButton() => FilledButton.icon(
    key: const Key('database-new'),
    style: FilledButton.styleFrom(minimumSize: const Size(0, kMinTapTarget)),
    onPressed: widget.onNew ?? _newRow,
    icon: const Icon(Icons.add),
    label: const Text('New'),
  );

  /// The list of records, and what stands above it, keep a readable width in
  /// a wide window; a table and a board use all of it.
  Widget _narrow(Widget child) =>
      widget.list != null || _layout != ViewLayout.cards
      ? child
      : Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: kListMaxWidth),
            child: child,
          ),
        );

  /// "All" alone is not worth a row; chips appear with the first saved view.
  bool get _hasSavedViews =>
      _c.linksToPreset != null ||
      _visibleQuick.isNotEmpty ||
      (widget.store?.views.views ?? [_c.view]).any((v) => v.id != 'all');

  /// The links-to filter of a note's incoming-link sheet, removable here.
  Widget _linksToChip(({String field, String id, String? title}) preset) {
    final columns = _c.data?.columns ?? const <TableColumn>[];
    final column = columns.where((c) => c.name == preset.field);
    final name = column.isEmpty ? preset.field : column.first.title;
    return Padding(
      padding: const EdgeInsets.only(right: kSpace8),
      child: InputChip(
        key: const Key('links-to-chip'),
        label: Text('$name: ${preset.title ?? preset.id}'),
        deleteButtonTooltipMessage: 'Remove filter',
        onDeleted: _c.clearLinksTo,
      ),
    );
  }

  /// What stands above a list: one row of what narrows it, then the controls.
  /// On a page of several kinds ([ListHeading]) the controls end the row with
  /// the kind's name, and what narrows the list follows under it.
  Widget _listBar() {
    final list = widget.list!;
    final data = _c.data;
    final views = widget.store?.views.views ?? const <DatabaseView>[];
    final filtered =
        jsonEncode(_c.view.filter?.toJson()) !=
        jsonEncode(list.home.filter?.toJson());
    final narrowed =
        filtered ||
        jsonEncode([for (final s in _c.view.sort) s.toJson()]) !=
            jsonEncode([for (final s in list.home.sort) s.toJson()]) ||
        _c.view.group != list.home.group;
    final ticks = _c.chipFields.isNotEmpty;
    // With drop-downs a changed sort or grouping narrows nothing, and
    // "Clear filters" leaves it.
    final leaveView = ticks ? filtered : narrowed;
    final anyOn =
        leaveView ||
        list.narrowed ||
        _c.quickFilter != null ||
        _c.ticks.isNotEmpty ||
        _c.view.id != 'all';
    void all() {
      _c.clearTicks();
      // Back from the list's own chip: the view stays as it was.
      if (list.narrowed) list.onAll?.call();
      if (ticks ? filtered || _c.view.id != 'all' : !list.narrowed) {
        _select(list.home);
      }
    }

    final chips = [
      // A list with drop-downs has no "All": nothing ticked is all, and
      // "Clear filters" ends the row while something narrows it.
      if (!ticks)
        LibraryFilterChip(
          key: const Key('database-chip-all'),
          showCheck: false,
          label: list.home.name,
          // While a chip of the list narrows it, the number is that chip's.
          count: list.narrowed ? null : _recordCount,
          selected: !anyOn,
          onSelected: (_) => all(),
        ),
      ...list.chips,
      if (ticks)
        for (final field in _c.chipFields)
          if ([
                for (final f in _visibleQuick)
                  if (f.field == field) (f.value!, f.count),
              ]
              case final values when values.isNotEmpty)
            TickMenuChip(
              key: Key('tick-chip-$field'),
              label:
                  data?.columns
                      .where((c) => c.name == field)
                      .firstOrNull
                      ?.title ??
                  field,
              values: values,
              ticked: _c.ticks[field] ?? const {},
              onChanged: (values) => _c.setTicks(field, values),
            ),
      if (narrowed && data != null)
        ...activeFilterChips(_c, data, words: false),
      for (final v in views)
        if (v.id != 'all') _viewChip(v, gap: false),
      if (!ticks)
        for (final f in _visibleQuick) _quickChip(f),
    ];
    final controls = [
      ...?list.controlsOf?.call(_c.ticks),
      // Ticks and the list's own chip are taken off where they were put on;
      // only a filter of the view or a saved view needs a way back here.
      if (ticks && (filtered || _c.view.id != 'all'))
        IconButton(
          key: const Key('list-clear'),
          tooltip: 'Clear filters',
          icon: const Icon(Icons.filter_alt_off_outlined, size: kIcon),
          onPressed: all,
        ),
      PopupMenuButton<ViewLayout?>(
        key: const Key('list-layout'),
        tooltip: 'View: ${_tree ? 'Tree' : layoutNames[_layout]!.$1}',
        icon: Icon(
          _tree ? Icons.account_tree : layoutNames[_layout]!.$2,
          size: kIcon,
        ),
        itemBuilder: (_) => [
          for (final (layout, name, icon) in [
            for (final MapEntry(key: layout, value: (name, icon))
                in layoutNames.entries)
              (layout, name, icon),
            // Surface: tables
            if (list.tree != null) (null, 'Tree', Icons.account_tree),
          ])
            PopupMenuItem(
              onTap: () => _setListLayout(layout),
              child: Row(
                children: [
                  Icon(icon, size: kIcon),
                  const SizedBox(width: kSpace12),
                  Text(name),
                ],
              ),
            ),
        ],
      ),
      IconButton(
        key: const Key('list-display'),
        tooltip: 'Filter and group',
        isSelected: narrowed,
        icon: const Icon(Icons.tune, size: kIcon),
        onPressed: data == null ? null : _display,
      ),
    ];
    Widget chipRow([Widget? trailing]) => Padding(
      padding: const EdgeInsets.only(left: kSpace16),
      child: FilterChipRow(
        rowKey: const Key('list-chips'),
        chips: chips,
        // A few drop-downs share the width; more than that scrolls.
        fit: ticks && chips.length <= 4,
        trailing: trailing,
      ),
    );
    final search = list.search == null
        ? null
        : Padding(
            padding: const EdgeInsets.symmetric(horizontal: kSpace16),
            child: list.search,
          );
    final menu = ListHeading.menuOf(context);
    if (menu == null) {
      return Column(
        children: [
          ?search,
          chipRow(Row(mainAxisSize: MainAxisSize.min, children: controls)),
        ],
      );
    }
    return Align(
      alignment: Alignment.centerLeft,
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: kListMaxWidth),
        child: Column(
          children: [
            // A wide window has room for the controls beside the kinds; on a
            // phone they end the chip row, so that every kind shows.
            KindRow(menu: menu, actions: _wide ? controls : const []),
            ?search,
            // "All · 0" over an empty list says nothing.
            if (_recordCount > 0 || list.narrowed)
              chipRow(
                _wide
                    ? null
                    : Row(mainAxisSize: MainAxisSize.min, children: controls),
              ),
          ],
        ),
      ),
    );
  }

  /// Whether the list is drawn as a tree ([ListShell.tree]).
  bool get _tree =>
      widget.list?.tree != null && _c.view.extra[ListShell.treeKey] == true;

  /// Null is the tree.
  void _setListLayout(ViewLayout? layout) {
    if (_tree != (layout == null)) {
      _c.setView(viewWith(_c.view, extra: {ListShell.treeKey: layout == null}));
    }
    if (layout != null) _setLayout(layout);
  }

  void _rowMenu(int row) => unawaited(
    showListActions(
      context,
      title: _c.data!.rows[row].first,
      actions: widget.list!.actionsOf!(row),
    ),
  );

  Widget _quickChip(QuickFilter f) => LibraryFilterChip(
    key: Key('quick-chip-${f.id}'),
    showCheck: false,
    label: f.label,
    count: f.count,
    selected: _c.quickFilter?.id == f.id,
    onSelected: (_) => _c.setQuickFilter(_c.quickFilter?.id == f.id ? null : f),
  );

  /// The cards of a list page, and with no [ListShell] those of a database.
  Widget _cards(TableData data) {
    final list = widget.list;
    final fields = _fieldsFor(data);
    return RecordList(
      key: list == null ? null : const Key('list-cards'),
      rows: _c.rows,
      groups: _c.view.group == null ? null : _c.groups,
      card: (row) =>
          list?.cardOf?.call(context, row) ?? _card(data, fields, row),
      top: list?.top ?? const [],
      empty: list?.empty(context),
      gallery: list?.gallery ?? false,
      inset: list != null,
    );
  }

  Widget _viewChip(DatabaseView v, {bool gap = true}) => Padding(
    key: v.id == _openingId ? _openingChip : null,
    padding: EdgeInsets.only(right: gap ? kSpace8 : 0),
    child: Builder(
      builder: (context) {
        final fixed = widget.store == null || v.id == 'all';
        void menu() {
          final box = context.findRenderObject()! as RenderBox;
          _chipMenu(v, box.localToGlobal(box.size.center(Offset.zero)));
        }

        // A right click and a screen reader's action open it too. One item to a
        // screen reader: the gestures alone would be a second, unnamed one.
        return MergeSemantics(
          child: Semantics(
            onLongPress: fixed ? null : menu,
            customSemanticsActions: fixed
                ? null
                : {const CustomSemanticsAction(label: 'View actions'): menu},
            child: GestureDetector(
              excludeFromSemantics: true,
              onLongPressStart: fixed
                  ? null
                  : (d) => _chipMenu(v, d.globalPosition),
              onSecondaryTapUp: fixed
                  ? null
                  : (d) => _chipMenu(v, d.globalPosition),
              child: LibraryFilterChip(
                key: Key('database-chip-${v.id}'),
                showCheck: false,
                label: v.name,
                count: v.id == 'all' ? _recordCount : null,
                selected:
                    _c.view.id == v.id &&
                    (v.id != 'all' || _c.quickFilter == null),
                onSelected: (_) => _select(v),
              ),
            ),
          ),
        );
      },
    ),
  );

  Widget _chips() {
    final views = widget.store?.views.views ?? [_c.view];
    final all = views.where((v) => v.id == 'all');
    final allView = all.isEmpty
        ? const DatabaseView(id: 'all', name: 'All')
        : all.first;
    final preset = _c.linksToPreset;
    final quick = _visibleQuick;
    final saved = views.where((v) => v.id != 'all');
    return SizedBox(
      key: const Key('database-view-chips'),
      width: double.infinity,
      height: kMinTapTarget,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: kSpace16),
        child: Row(
          children: [
            if (preset != null) _linksToChip(preset),
            _viewChip(allView),
            for (final f in quick)
              Padding(
                padding: const EdgeInsets.only(right: kSpace8),
                child: _quickChip(f),
              ),
            if (quick.isNotEmpty && saved.isNotEmpty)
              const Padding(
                padding: EdgeInsets.only(right: kSpace8),
                child: VerticalDivider(key: Key('chips-divider'), width: 1),
              ),
            for (final v in saved) _viewChip(v),
          ],
        ),
      ),
    );
  }

  Widget _rowLead(int row) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: kSpace8),
    child: widget.rowPicture!(row),
  );

  Widget _content(ThemeData theme) {
    final data = _c.data;
    final list = widget.list;
    if (data == null) {
      final body = _c.loadError == null
          ? const Center(child: LoadingIndicator())
          : AppEmptyState.error(
              title: 'Could not load records',
              hint:
                  'The records could not be read. Check the vault, then retry.',
              details: '${_c.loadError}',
              primaryAction: FilledButton(
                onPressed: _c.reload,
                child: const Text('Retry'),
              ),
            );
      final menu = list == null ? null : ListHeading.menuOf(context);
      // The way to another kind stays while this one loads or fails.
      return menu == null
          ? body
          : Column(
              children: [
                KindRow(menu: menu),
                Expanded(child: body),
              ],
            );
    }
    final pin = effectivePin(_c.view, MediaQuery.sizeOf(context).width);
    final notice = Container(
      margin: const EdgeInsets.all(kSpace16),
      padding: const EdgeInsets.all(kSpace12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(kRadiusMedium),
      ),
      child: Text(
        data.notice ?? '',
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
    return Column(
      children: [
        if (list != null) _listBar() else _header(theme),
        if (_searching)
          _narrow(
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: kSpace16),
              child: AppSearchField(
                hintText: 'Search records',
                controller: _search,
                autofocus: true,
                onChanged: _c.setSearch,
              ),
            ),
          ),
        if (list == null && _wide && _layout == ViewLayout.table)
          Padding(
            key: const Key('database-toolbar'),
            padding: const EdgeInsets.all(kSpace16),
            child: Row(
              children: [
                const Spacer(),
                Text(
                  'Row height',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: kSpace12),
                rowHeightButton(
                  key: const Key('header-row-lines'),
                  view: _c.view,
                  onPick: (lines) {
                    _c.setView(viewWith(_c.view, rowLines: lines));
                    widget.onViewChanged?.call(
                      viewWith(_c.view, layout: _layout),
                    );
                  },
                ),
                const SizedBox(width: kSpace16),
                if (_canNew) _newButton(),
              ],
            ),
          ),
        AnimatedSize(
          duration: kMotionStatus,
          alignment: Alignment.topCenter,
          child: list == null && _hasSavedViews
              ? _narrow(_chips())
              : const SizedBox.shrink(),
        ),
        AnimatedSize(
          duration: kMotionStatus,
          alignment: Alignment.topCenter,
          child: _lockLine(theme, data),
        ),
        // The frames put the notice above cards and boards, below a table.
        if (data.notice != null && _layout != ViewLayout.table) _narrow(notice),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _tree && _c.rows.isNotEmpty
                    ? list!.tree!(context, _c.rows)
                    : _layout == ViewLayout.board
                    ? DatabaseBoard(
                        data: data,
                        groups: _c.view.group == null ? null : _c.boardGroups,
                        groupField: _c.view.group,
                        fields: _fieldsFor(data),
                        onOpen: _peek,
                        onChooseGroup: () => chooseGroupField(context, _c),
                        canMove: (row) {
                          final column = data.columns.indexWhere(
                            (c) => c.name == _c.view.group,
                          );
                          // A merged group cell stands for several slots: it does not move.
                          final g = data.gridRow(row);
                          return column >= 0 &&
                              cellEditableInPlace(data, row, column) &&
                              !data.merges.any(
                                (m) =>
                                    m.row <= g &&
                                    g < m.row + m.rowSpan &&
                                    m.column <= column &&
                                    column < m.column + m.colSpan,
                              );
                        },
                        onMove: _move,
                        pictureOf: widget.rowPicture,
                      )
                    : list != null && _layout == ViewLayout.cards
                    ? _cards(data)
                    : _c.rows.isEmpty
                    ? list?.empty(context) ??
                          AppEmptyState(
                            icon: Icons.inbox,
                            title: 'No records',
                            hint: emptyTableHint(
                              widget.kind,
                              canNew: _canNew,
                              narrowed:
                                  _c.view.filter != null ||
                                  _c.quickFilter != null ||
                                  _c.ticks.isNotEmpty ||
                                  _search.text.trim().isNotEmpty,
                            ),
                          )
                    : _layout == ViewLayout.table
                    ? TableGrid(
                        data: data,
                        order: _c.rows,
                        groups: _c.view.group == null ? null : _c.groups,
                        // A list has no record sheet: a cell that can be
                        // changed is changed where it is, by touch too.
                        onCellTap: list != null ? null : (row, _) => _peek(row),
                        onRowMenu: list?.actionsOf == null ? null : _rowMenu,
                        bottomClearance: list == null ? 0 : kFabClearance,
                        onCellClick: _cellClick,
                        rowLines: rowLinesOf(_c.view),
                        pinned: pin,
                        showAddHint: _wide,
                        lead: widget.rowPicture == null ? null : _rowLead,
                        onHeaderLongPress: _fileTable && !data.readOnly
                            ? (column) => showColumnMenu(context, _c, column)
                            : null,
                      )
                    : _narrow(_cards(data)),
              ),
              // Beside the records and under the header rows, as in the
              // frame `db_people_grid_desktop`.
              if (_panelRow != null)
                SizedBox(
                  width: kSidePeekWidth,
                  child: RecordSidePanel(
                    key: _panel,
                    controller: _c,
                    row: _panelRow!,
                    snackContext: context,
                    onOpenUrl: widget.onOpenUrl,
                    pickRelation: widget.pickRelation,
                    recordActions: widget.recordActions,
                    onClose: (path) => unawaited(_closePanel(path)),
                  ),
                ),
            ],
          ),
        ),
        if (data.notice != null && _layout == ViewLayout.table) notice,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        _wide = box.maxWidth >= kSidePeekMinWidth;
        if (!_wide && _panelRow != null) {
          // Narrower than the rule: commit and close, never become a sheet.
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => unawaited(_closePanel(null)),
          );
        }
        return ListenableBuilder(
          listenable: _c,
          builder: (context, _) => Stack(
            children: [
              Positioned.fill(child: _content(theme)),
              if (widget.list == null && !_wide && _canNew)
                Positioned(
                  right: kSpace16 + (_panelRow == null ? 0 : kSidePeekWidth),
                  bottom: kSpace16,
                  child: FloatingActionButton.extended(
                    key: const Key('database-new'),
                    onPressed: widget.onNew ?? _newRow,
                    icon: const Icon(Icons.add),
                    label: const Text('New'),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

// Frame: w64_db_diagram_sheet
class _DiagramSheet extends StatefulWidget {
  const _DiagramSheet({required this.title, required this.rows});
  final String title;
  final int rows;
  @override
  State<_DiagramSheet> createState() => _DiagramSheetState();
}

class _DiagramSheetState extends State<_DiagramSheet> {
  String _choice = 'schema';

  @override
  Widget build(BuildContext context) => AppSheet(
    title: 'Diagram',
    children: [
      RadioGroup<String>(
        groupValue: _choice,
        onChanged: (v) => setState(() => _choice = v ?? _choice),
        child: Column(
          children: [
            RadioListTile<String>(
              value: 'schema',
              secondary: const Icon(Icons.account_tree),
              title: const Text('Schema: fields and links of this kind'),
              subtitle: Text(
                'One record card for ${widget.title} with its link fields',
              ),
            ),
            RadioListTile<String>(
              value: 'rows',
              secondary: const Icon(Icons.table_rows),
              title: const Text(
                'These rows: the records in this view and their links',
              ),
              subtitle: Text('${widget.rows} cards and the links between them'),
            ),
          ],
        ),
      ),
      const SizedBox(height: kSpace12),
      FilledButton.icon(
        onPressed: () => Navigator.of(context).pop(_choice),
        icon: const Icon(Icons.dashboard),
        label: const Text('Create whiteboard'),
      ),
    ],
  );
}
