import 'dart:async';
import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart'
    show containsAnyNeedle, queryNeedles;
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/table.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../widgets/constants.dart';
import '../widgets/debounced_search_paths.dart';
import '../widgets/ds/app_empty_state.dart';
import '../widgets/ds/app_search_field.dart';
import 'database_controller.dart';
import 'database_screen.dart';
import 'database_view_store.dart';
import 'display_sheet.dart' show viewWith;
import 'list_shell.dart';
import 'quick_filters.dart';

export 'list_shell.dart';

/// One column of a content list, read from the item. Without [write] the
/// table shows it but does not change it.
class ContentField<T> {
  const ContentField(this.column, this.read, {this.write});

  final TableColumn column;
  final String Function(T item) read;
  final Future<void> Function(T item, String value)? write;
}

/// Items of the app (screenshots, recordings, tasks, ...) as a table source.
/// Nothing is stored here: a change goes through the field's own writer.
class ContentSource<T> implements TableSource {
  ContentSource({
    required this.items,
    required this.fields,
    required this.pathOf,
    this.modifiedOf,
  });

  List<T> items;

  /// Read again on each load: choices may come from the items.
  List<ContentField<T>> fields;
  String Function(T item) pathOf;
  int? Function(T item)? modifiedOf;

  /// The items of the last load, by row.
  List<T> loaded = const [];
  List<ContentField<T>> _loadedFields = const [];
  List<List<String>> _rows = const [];

  @override
  Future<TableData> load() async {
    loaded = List.of(items);
    _loadedFields = List.of(fields);
    _rows = [
      for (final item in loaded)
        [for (final field in _loadedFields) field.read(item)],
    ];
    return TableData(
      title: '',
      columns: [for (final field in _loadedFields) field.column],
      rows: [for (final row in _rows) List.of(row)],
      rowPaths: [for (final item in loaded) pathOf(item)],
      rowModified: [for (final item in loaded) modifiedOf?.call(item)],
      canDeleteRows: false,
      fixedColumns: true,
    );
  }

  @override
  Future<SaveResult> save(TableChanges changes) async {
    if (changes.added.isNotEmpty ||
        changes.deleted.isNotEmpty ||
        changes.header != null) {
      return SaveResult.readOnly;
    }
    for (final MapEntry(key: row, value: cells) in changes.edited.entries) {
      for (final (i, field) in _loadedFields.indexed) {
        if (cells[i] == _rows[row][i]) continue;
        final write = field.write;
        if (write == null) return SaveResult.readOnly;
        await write(loaded[row], cells[i]);
        _rows[row][i] = cells[i];
      }
    }
    return SaveResult.saved;
  }

  @override
  Future<String?> saveCopy(TableChanges changes) async => null;

  @override
  TableSettings get settings => const TableSettings();

  @override
  Future<void> saveSettings(TableSettings settings) async {}
}

/// The device setting that keeps how the list [name] was last shown.
String listViewPref(String name) => 'list.$name.view';

/// The one list of the app. Every kind of content is shown with it: cards,
/// table or board, with the same search, filters, sorting, groups, chips,
/// saved views and actions. A kind only says what its columns, its card and
/// its actions are.
class ContentList<T> extends StatefulWidget {
  const ContentList({
    super.key,
    required this.name,
    required this.title,
    required this.icon,
    required this.items,
    this.revision,
    required this.fields,
    required this.pathOf,
    this.modifiedOf,
    required this.onOpen,
    this.chipFields = const [],
    this.home = const DatabaseView(id: 'all', name: 'All'),
    this.cardOf,
    this.gallery = false,
    this.pictureOf,
    this.actionsOf,
    this.addActions = const [],
    this.top = const [],
    this.tree,
    this.controlsOf,
    required this.emptyTitle,
    required this.emptyHint,
    this.loading = false,
    this.storage,
    this.prefs = const {},
    this.onPrefsChanged,
    this.searchOpen = false,
    this.searchPaths,
    this.searchReady = true,
    this.searchRevision = 0,
    this.revision,
  });

  /// The fields are read again when it changes, such as with a new day.
  final Object? revision;

  /// Names the views file and the device setting, such as `screenshot`.
  final String name;

  /// The plural people read, such as `Screenshots`.
  final String title;
  final IconData icon;

  /// In the order shown when no sort is chosen.
  final List<T> items;

  /// Changes when the cells must be read again although [items] did not.
  final Object? revision;

  /// The first one is the item's name.
  final List<ContentField<T>> fields;
  final String Function(T item) pathOf;
  final int? Function(T item)? modifiedOf;
  final ValueChanged<T> onOpen;

  /// The fields whose values are chips above the list.
  final List<String> chipFields;

  /// The view behind "All"; keep its id `all`.
  final DatabaseView home;
  final Widget Function(BuildContext context, T item)? cardOf;
  final bool gallery;

  /// The small picture before the name in a table and on a board.
  final Widget Function(T item)? pictureOf;
  final List<ListAction> Function(T item)? actionsOf;
  final List<ListAction> addActions;
  final List<Widget> top;

  /// The shown items as a tree, a layout beside cards, table and board.
  final Widget Function(BuildContext context, List<T> items)? tree;

  /// Controls for the chosen chip, such as "Open database" for a kind.
  final List<Widget> Function(QuickFilter? chip)? controlsOf;
  final String emptyTitle;
  final String emptyHint;

  /// The vault is still being read.
  final bool loading;

  /// Where saved views are kept; null hides saving.
  final VaultStorage? storage;
  final Map<String, String> prefs;
  final ValueChanged<Map<String, String>>? onPrefsChanged;
  final bool searchOpen;
  final Future<Set<String>> Function(String query)? searchPaths;
  final bool searchReady;
  final int searchRevision;

  @override
  State<ContentList<T>> createState() => _ContentListState<T>();
}

class _ContentListState<T> extends State<ContentList<T>> {
  final _query = TextEditingController();
  late final _source = ContentSource<T>(
    items: widget.items,
    fields: widget.fields,
    pathOf: widget.pathOf,
    modifiedOf: widget.modifiedOf,
  );
  late final _controller = DatabaseController(
    _source,
    chipFields: widget.chipFields,
  );
  late final DebouncedSearchPaths _textHits = DebouncedSearchPaths(
    search: widget.searchPaths,
    onChanged: () {
      if (mounted) _findHits();
    },
  );
  DatabaseViewStore? _store;
  late ViewLayout _layout;
  late String _kept;

  @override
  void initState() {
    super.initState();
    final view = _keptView();
    _layout = view.layout;
    _controller.setView(view);
    _kept = _json();
    _controller.addListener(_keep);
    unawaited(_controller.load());
    unawaited(_loadViews());
  }

  DatabaseView _keptView() {
    final kept = widget.prefs[listViewPref(widget.name)];
    if (kept == null || kept.isEmpty) return widget.home;
    try {
      return DatabaseView.fromJson(jsonDecode(kept)) ?? widget.home;
    } on FormatException {
      return widget.home;
    }
  }

  String _json() =>
      jsonEncode(viewWith(_controller.view, layout: _layout).toJson());

  /// What the search finds beside the cells as written: the text of the notes,
  /// and the same word in the other alphabet.
  void _findHits() {
    final needles = queryNeedles(_query.text);
    _controller.setSearchHits({
      ..._textHits.paths,
      if (needles.isNotEmpty)
        for (final item in _source.items)
          if (_source.fields.any(
            (field) => containsAnyNeedle(field.read(item), needles),
          ))
            _source.pathOf(item),
    });
  }

  /// Remembers the view on this device, so the list opens as it was left.
  void _keep() {
    final now = _json();
    if (now == _kept) return;
    _kept = now;
    widget.onPrefsChanged?.call({listViewPref(widget.name): now});
  }

  Future<void> _loadViews() async {
    final storage = widget.storage;
    if (storage == null) return;
    final store = DatabaseViewStore(storage, 'list-${widget.name}');
    await store.load();
    if (mounted) setState(() => _store = store);
  }

  @override
  void didUpdateWidget(covariant ContentList<T> old) {
    super.didUpdateWidget(old);
    _source
      ..fields = widget.fields
      ..pathOf = widget.pathOf
      ..modifiedOf = widget.modifiedOf;
    if (widget.revision != old.revision ||
        !listEquals(widget.items, _source.items)) {
      _source.items = widget.items;
      unawaited(_controller.load());
      if (_query.text.trim().isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _findHits();
        });
      }
    }
    if (widget.storage != old.storage) unawaited(_loadViews());
    if (old.searchOpen && !widget.searchOpen) {
      _query.clear();
      _textHits.update('');
      // Not while building: the list listens.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _controller.setSearch('');
      });
    }
    // The index finished after the query was typed: ask again.
    if ((widget.searchReady && !old.searchReady ||
            widget.searchRevision != old.searchRevision) &&
        _query.text.trim().isNotEmpty) {
      _textHits.update(_query.text);
    }
  }

  @override
  void dispose() {
    _textHits.dispose();
    _controller.dispose();
    _query.dispose();
    super.dispose();
  }

  T _item(int row) => _source.loaded[row];

  Widget _empty(BuildContext context) {
    final words = _query.text.trim().isNotEmpty;
    final searching = words && !widget.searchReady;
    final none = widget.items.isEmpty && !words;
    final reading = widget.loading && widget.items.isEmpty;
    return AppEmptyState(
      icon: widget.icon,
      loading: reading || searching,
      title: reading
          ? 'Indexing…'
          : searching
          ? 'Indexing search…'
          : none
          ? widget.emptyTitle
          : 'Nothing matches',
      hint: none ? widget.emptyHint : 'Try another search or filter.',
      primaryAction: none ? _emptyAction(0) : null,
      secondaryAction: none ? _emptyAction(1) : null,
    );
  }

  Widget? _emptyAction(int i) {
    if (i >= widget.addActions.length) return null;
    final action = widget.addActions[i];
    final icon = Icon(action.icon, size: kIcon);
    return i == 0
        ? FilledButton.icon(
            onPressed: action.onSelected,
            icon: icon,
            label: Text(action.label),
          )
        : OutlinedButton.icon(
            onPressed: action.onSelected,
            icon: icon,
            label: Text(action.label),
          );
  }

  @override
  Widget build(BuildContext context) => DatabaseScreen(
    controller: _controller,
    title: widget.title,
    icon: widget.icon,
    store: _store,
    initialLayout: _layout,
    onViewChanged: (view) {
      _layout = view.layout;
      _keep();
    },
    rowPicture: widget.pictureOf == null
        ? null
        : (row) => widget.pictureOf!(_item(row)),
    list: ListShell(
      home: widget.home,
      openRow: (row) => widget.onOpen(_item(row)),
      cardOf: widget.cardOf == null
          ? null
          : (context, row) => widget.cardOf!(context, _item(row)),
      gallery: widget.gallery,
      actionsOf: widget.actionsOf == null
          ? null
          : (row) => widget.actionsOf!(_item(row)),
      addActions: widget.addActions,
      top: widget.top,
      controlsOf: widget.controlsOf,
      tree: widget.tree == null
          ? null
          : (context, rows) =>
                widget.tree!(context, [for (final row in rows) _item(row)]),
      search: !widget.searchOpen
          ? null
          : AppSearchField(
              controller: _query,
              fieldKey: Key('${widget.name}-search'),
              hintText: 'Search ${widget.title.toLowerCase()}',
              onChanged: (text) {
                _textHits.update(text);
                _controller.setSearch(text);
                _findHits();
              },
            ),
      empty: _empty,
    ),
  );
}
