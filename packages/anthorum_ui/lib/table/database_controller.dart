import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:anthorum_core/table.dart';

import '../diagnostics/app_log.dart';
import 'quick_filters.dart';
import 'quick_filters.dart' as qf show quickFilters;

/// One edit of a row, for Undo.
typedef _Edit = ({int row, List<String> previous, List<String> values});

/// A table that is part of a page: a save reaches the disk with the page.
abstract interface class PageTableSource {
  Future<bool> written();
}

/// A record sheet or panel, see [DatabaseController.openRecords].
abstract interface class OpenRecord {
  /// The row it holds; negative for a new one.
  int get openRow;

  /// [edited] rows went into a copy of the table: what is typed here and in
  /// the copy is not for this table any more.
  void copied(Map<int, List<String>> edited);
}

/// What the rows and groups were worked out from; a view is never changed in
/// place.
typedef _Key = (int, DatabaseView, String);

class DatabaseController extends ChangeNotifier {
  DatabaseController(
    this.source, {
    DateTime Function()? clock,
    this.chipFields = const [],
  }) : _clock = clock ?? DateTime.now;

  /// Fields whose values are the automatic chips, in place of "Recent" and
  /// "No organization".
  final List<String> chipFields;

  final TableSource source;

  /// "Now" for the automatic chips; tests pass a fixed time.
  final DateTime Function() _clock;
  TableData? _data;
  Object? _loadError;
  DatabaseView _view = const DatabaseView(id: 'all', name: 'All');
  String _search = '';
  int _dataVersion = 0;
  int _queryComputations = 0;
  _Key? _rowsKey;
  _Key? _groupsKey;
  List<int> _rows = const [];
  List<RowGroup> _groups = const [];
  _Key? _boardKey;
  List<RowGroup> _boardGroups = const [];
  final _undoStack = <_Edit>[];
  bool _hasConflict = false;
  bool _busy = false;
  bool _reshaping = false; // the running write moves rows or columns
  String? _refusal;
  TableChanges? _pendingChanges;

  TableData? get data => _data;
  Object? get loadError => _loadError;
  String? get refusal => _refusal;

  /// The automatic chips of the loaded data at the clock's time. Empty before a load.
  List<QuickFilter> get quickFilters {
    final data = _data;
    if (data == null) return const [];
    if (_quickKey != _dataVersion) {
      _quickFilters = chipFields.isEmpty
          ? qf.quickFilters(data, _clock())
          : valueFilters(data, chipFields, keep: _ticks);
      _quickKey = _dataVersion;
    }
    return _quickFilters;
  }

  int? _quickKey;
  List<QuickFilter> _quickFilters = const [];
  QuickFilter? _quickFilter;

  /// The automatic chip that narrows the rows, or null. Never part of a view.
  QuickFilter? get quickFilter => _quickFilter;

  /// Narrows the rows to those [filter] keeps, on top of the view's filter and
  /// the search; null removes the narrowing.
  void setQuickFilter(QuickFilter? filter) {
    if (identical(_quickFilter, filter)) return;
    _quickFilter = filter;
    notifyListeners();
  }

  Map<String, Set<String>> _ticks = const {};

  /// The values ticked in a list's drop-downs, by field: a row stays when it
  /// has one of the ticked values of every field. Never part of a view.
  Map<String, Set<String>> get ticks => _ticks;

  /// Ticks [values] of [field]; an empty set takes the field's narrowing away.
  void setTicks(String field, Set<String> values) {
    if (setEquals(_ticks[field] ?? const {}, values)) return;
    _ticks = {
      for (final entry in _ticks.entries)
        if (entry.key != field) entry.key: entry.value,
      if (values.isNotEmpty) field: values,
    };
    _ticksVersion++;
    notifyListeners();
  }

  void clearTicks() {
    if (_ticks.isEmpty) return;
    _ticks = const {};
    _ticksVersion++;
    notifyListeners();
  }

  int _ticksVersion = 0;

  Future<void> load() async {
    _pendingChanges = null;
    try {
      final loaded = await source.load();
      final before = _data;
      _data = TableData(
        title: loaded.title,
        columns: List.of(loaded.columns),
        rows: loaded.rows
            .map(
              (row) => [
                ...row,
                for (var i = row.length; i < loaded.columns.length; i++) '',
              ],
            )
            .toList(),
        readOnly: loaded.readOnly,
        notice: loaded.notice,
        canDeleteRows: loaded.canDeleteRows,
        fixedColumns: loaded.fixedColumns,
        rowPaths: List.of(loaded.rowPaths),
        lockedRows: Map.of(loaded.lockedRows),
        // Row-keyed extras of the source travel with the rows.
        fixedLinks: loaded.fixedLinks,
        rowModified: List.of(loaded.rowModified),
        merges: List.of(loaded.merges),
        fixedRows: Map.of(loaded.fixedRows),
        namesRow: loaded.namesRow,
        richSources: {
          for (final e in loaded.richSources.entries) e.key: Map.of(e.value),
        },
      );
      _loadError = null;
      final kept = [
        if (before != null)
          for (final edit in _undoStack) ?_editIn(_data!, before, edit),
      ];
      _undoStack
        ..clear()
        ..addAll(kept);
      _hasConflict = false;
      _dataVersion++;
      // A ticked value whose last item is gone would leave an empty list.
      if (_ticks.isNotEmpty) {
        final ids = {
          for (final f in valueFilters(_data!, chipFields, keep: _ticks)) f.id,
        };
        _ticks = {
          for (final MapEntry(key: field, value: values) in _ticks.entries)
            if (values.where((v) => ids.contains('$field=$v')).toSet()
                case final left when left.isNotEmpty)
              field: left,
        };
        _ticksVersion++;
      }
      // A value chip whose last item is gone would leave an empty list.
      if (chipFields.isNotEmpty &&
          !quickFilters.any((f) => f.id == _quickFilter?.id)) {
        _quickFilter = null;
      }
    } catch (error) {
      _loadError = error;
      // Nobody asks about that refused save any more: later edits must not
      // wait for an answer. Each is refused, and asked about, by itself.
      _hasConflict = false;
    } finally {
      notifyListeners();
      _nextTurn();
    }
  }

  /// Undo outlives a reload (a scan ends right after most edits): [edit] of a
  /// row of [before] as an edit of the same row in [now], which puts back only
  /// the cells it changed. Null when the row is gone or changed since.
  _Edit? _editIn(TableData now, TableData before, _Edit edit) {
    if (edit.row >= before.rowPaths.length ||
        !listEquals(
          [for (final column in before.columns) column.name],
          [for (final column in now.columns) column.name],
        )) {
      return null;
    }
    final path = before.rowPaths[edit.row];
    if (path.isEmpty) return null;
    final cells = [
      for (var i = 0; i < edit.previous.length; i++)
        if (edit.previous[i] != edit.values[i]) i,
    ];
    var places = [
      for (var at = 0; at < now.rowPaths.length; at++)
        if (now.rowPaths[at] == path &&
            // The old value: read before the edit was in the page.
            cells.every(
              (i) =>
                  now.rows[at][i] == edit.values[i] ||
                  now.rows[at][i] == edit.previous[i],
            ))
          at,
    ];
    if (places.length > 1) {
      // Several rows of one page: the one that reads the same.
      places = [
        for (final at in places)
          if (listEquals(now.rows[at], edit.values)) at,
      ];
    }
    if (places.length != 1) return null;
    final previous = List.of(now.rows[places.single]);
    final values = List.of(previous);
    for (final i in cells) {
      previous[i] = edit.previous[i];
      values[i] = edit.values[i];
    }
    return (row: places.single, previous: previous, values: values);
  }

  Future<void> reload() => load();

  /// A scan ended: an open table shows what it found, unless an edit waits.
  void notesChanged() {
    if (!_busy && _pendingChanges == null) unawaited(load());
  }

  /// Reads the table again and drops what open record sheets hold unsaved.
  Future<void> discardEdits() {
    _discards++;
    return load();
  }

  /// How often the unsaved edits were thrown away, see [discardEdits].
  int get discards => _discards;
  int _discards = 0;

  /// Record sheets and panels on screen: each keeps the unsaved values of its
  /// row through a reload by itself.
  final openRecords = <OpenRecord>{};

  /// The screen that asks about a refused save; null when none is there to.
  Object? conflictScreen;

  /// The place of [row] of [before] in the table as it is now; null when it is
  /// gone. A file has no paths: there the row that reads the same counts, then
  /// one at the same place with the same first cell.
  int? rowAfter(TableData before, int row) {
    final now = _data;
    if (now == null || row < 0 || row >= before.rows.length) return null;
    if (identical(now, before)) return row;
    final old = before.rows[row];
    final path = row < before.rowPaths.length ? before.rowPaths[row] : '';
    if (path.isNotEmpty) {
      final places = [
        for (var i = 0; i < now.rowPaths.length; i++)
          if (now.rowPaths[i] == path) i,
      ];
      if (places.length < 2) return places.firstOrNull;
      final same = places.where((i) => listEquals(now.rows[i], old));
      if (same.length == 1) return same.single;
      return places.contains(row) ? row : null;
    }
    if (row < now.rows.length && listEquals(now.rows[row], old)) return row;
    final same = [
      for (var i = 0; i < now.rows.length; i++)
        if (listEquals(now.rows[i], old)) i,
    ];
    if (same.length == 1) return same.single;
    return row < now.rows.length &&
            old.isNotEmpty &&
            now.rows[row].firstOrNull == old.first
        ? row
        : null;
  }

  /// [values] typed over [row] of [before], as values of the same row now: the
  /// typed cells, and the rest as the table has it. [row] is null when the row
  /// is gone; [theirs] are the typed cells that changed in the table too.
  ({int? row, List<String> values, List<int> theirs}) typedAfter(
    TableData before,
    int row,
    List<String> values,
  ) {
    final now = _data!;
    final at = rowAfter(before, row);
    final typed = List.filled(now.columns.length, '');
    final theirs = <int>[];
    for (var i = 0; i < now.columns.length; i++) {
      final from = before.columns.indexWhere(
        (column) => column.name == now.columns[i].name,
      );
      final mine = from >= 0 && from < values.length ? values[from] : '';
      if (at == null) {
        typed[i] = mine;
        continue;
      }
      final stored = now.rows[at][i];
      final old = from < 0 || row >= before.rows.length
          ? stored
          : before.rows[row][from];
      final changed = from >= 0 && mine != old;
      typed[i] = changed ? mine : stored;
      if (changed && stored != old && stored != mine) theirs.add(i);
    }
    return (row: at, values: typed, theirs: theirs);
  }

  /// Names the typed cells that another writer changed too ([typedAfter]),
  /// with what the table has now. Null when there are none.
  String? theirsNotice(int? row, List<int> theirs) {
    final data = _data;
    if (data == null || row == null || theirs.isEmpty) return null;
    return [
      'Changed on the other device too:',
      for (final i in theirs)
        '${data.columns[i].label ?? data.columns[i].name} is '
            '"${data.rows[row][i]}"',
    ].join(' ');
  }

  DatabaseView get view => _view;

  ({String field, String id, String? title})? _linksTo;

  /// Shows only the rows whose [field] links to the note with [id], until the
  /// user changes the view. Not saved with any view. [title] is the linked
  /// note's title, for the chip that shows the filter.
  void showLinksTo(String field, String id, {String? title}) {
    _linksTo = (field: field, id: id, title: title);
    _setFilter(FilterCondition(field, FilterOp.linksTo, id));
  }

  /// The links-to filter set by [showLinksTo], while it is still part of the
  /// working view.
  ({String field, String id, String? title})? get linksToPreset {
    final f = _view.filter;
    final p = _linksTo;
    return p != null &&
            f is FilterCondition &&
            f.op == FilterOp.linksTo &&
            f.field == p.field &&
            f.value == p.id
        ? p
        : null;
  }

  /// Removes the links-to filter and keeps the rest of the view.
  void clearLinksTo() {
    if (linksToPreset == null) return;
    _linksTo = null;
    _setFilter(null);
  }

  void _setFilter(RowFilter? filter) {
    final v = _view;
    _view = DatabaseView(
      id: v.id,
      name: v.name,
      layout: v.layout,
      filter: filter,
      sort: v.sort,
      group: v.group,
      fields: v.fields,
      widths: v.widths,
      extra: v.extra,
    );
    notifyListeners();
  }

  void setView(DatabaseView view) {
    if (jsonEncode(_view.toJson()) == jsonEncode(view.toJson())) return;
    _view = view;
    _quickFilter = null;
    notifyListeners();
  }

  String get search => _search;

  void setSearch(String text) {
    if (_search == text) return;
    _search = text;
    notifyListeners();
  }

  Set<String> _searchHits = const {};

  /// Paths of notes whose text holds the search words: their rows are found
  /// even when no cell has the words.
  void setSearchHits(Set<String> paths) {
    if (setEquals(_searchHits, paths)) return;
    _searchHits = paths;
    _hitsVersion++;
    notifyListeners();
  }

  int _hitsVersion = 0;

  _Key get _key => (
    _dataVersion,
    _view,
    '$_search\u0000${_quickFilter?.field}\u0000${_quickFilter?.label}\u0000$_hitsVersion\u0000$_ticksVersion',
  );

  List<int> get rows {
    final data = _data;
    if (data == null) return const [];
    final key = _key;
    if (_rowsKey != key) {
      _rows = queryRows(
        data,
        search: _search,
        filter: _view.filter,
        sort: _view.sort,
      );
      if (_searchHits.isNotEmpty && _search.trim().isNotEmpty) {
        final found = _rows.toSet();
        _rows = [
          for (final row in queryRows(
            data,
            filter: _view.filter,
            sort: _view.sort,
          ))
            if (found.contains(row) ||
                row < data.rowPaths.length &&
                    _searchHits.contains(data.rowPaths[row]))
              row,
        ];
      }
      final quick = _quickFilter;
      if (quick != null) {
        final keep = quickFilterRows(data, quick, _clock()).toSet();
        _rows = [
          for (final row in _rows)
            if (keep.contains(row)) row,
        ];
      }
      for (final MapEntry(key: field, value: values) in _ticks.entries) {
        final keep = {
          for (final value in values)
            ...quickFilterRows(
              data,
              QuickFilter.value(field, value, 0),
              _clock(),
            ),
        };
        _rows = [
          for (final row in _rows)
            if (keep.contains(row)) row,
        ];
      }
      _queryComputations++;
      _rowsKey = key;
    }
    return _rows;
  }

  List<RowGroup> get groups {
    final data = _data;
    if (data == null || _view.group == null) return const [];
    final key = _key;
    if (_groupsKey != key) {
      _groups = groupRows(data, _recordRows(data), _view.group!);
      _groupsKey = key;
    }
    return _groups;
  }

  /// The groups of the view's group field for the Board: every option of a
  /// select field is a group even when it has no row, and "No value" is last.
  /// Empty when the view has no group field.
  List<RowGroup> get boardGroups {
    final data = _data;
    if (data == null || _view.group == null) return const [];
    final key = _key;
    if (_boardKey != key) {
      _boardGroups = groupRows(
        data,
        _recordRows(data),
        _view.group!,
        allOptions: true,
      );
      _boardKey = key;
    }
    return _boardGroups;
  }

  // Header and footer rows of a note table are not records: never grouped.
  List<int> _recordRows(TableData data) => [
    for (final row in rows)
      if (!data.fixedRows.containsKey(row)) row,
  ];

  int get queryComputations => _queryComputations;

  /// [sourceColumn] holds Typst source, see [TableChanges.sourceColumn].
  Future<SaveResult> commitRow(
    int row,
    List<String> values, {
    int? sourceColumn,
  }) async {
    final data = _data;
    if (data == null ||
        row < 0 ||
        row >= data.rows.length ||
        values.length != data.columns.length) {
      return SaveResult.failed;
    }
    // Columns or rows that move under the edit: it cannot wait for them.
    if (_reshaping) return SaveResult.failed;
    if (data.readOnly || data.isLocked(row)) return SaveResult.readOnly;
    if (sourceColumn == null && listEquals(values, data.rows[row])) {
      return SaveResult.saved;
    }
    if (_busy ||
        _turns.isNotEmpty ||
        (_hasConflict && conflictScreen != null)) {
      return _commitInTurn(data, row, values, sourceColumn);
    }
    return _commit(data, row, values, List.of(data.rows[row]), sourceColumn);
  }

  /// An edit made while another write runs: shown at once, written after it.
  /// It waits for the answer to a conflict too, because the table is read
  /// again then.
  Future<SaveResult> _commitInTurn(
    TableData data,
    int row,
    List<String> values,
    int? sourceColumn,
  ) async {
    final discards = _discards;
    final seen = data.rows[row];
    final edit = (row: row, previous: seen, values: List.of(values));
    final before = TableData(
      title: data.title,
      columns: List.of(data.columns),
      rows: List.of(data.rows),
      rowPaths: List.of(data.rowPaths),
    );
    _show(data, row, values);
    _waiting.add(edit);
    while (_busy || (_hasConflict && !_disposed)) {
      final turn = Completer<void>();
      _turns.add(turn);
      await turn.future;
    }
    try {
      // It went into the copy.
      if (!_waiting.remove(edit)) return SaveResult.saved;
      if (_discards != discards) return SaveResult.changedOnDisk;
      final now = _data!;
      if (identical(now, data)) {
        // A cell that no longer shows the typed value was put back by the
        // write before this one.
        final shown = now.rows[row];
        final previous = [
          for (var i = 0; i < shown.length; i++)
            shown[i] == values[i] ? seen[i] : shown[i],
        ];
        final typed = [
          for (var i = 0; i < shown.length; i++)
            values[i] == seen[i] ? previous[i] : values[i],
        ];
        if (_hasConflict) {
          _show(now, row, previous);
          return SaveResult.failed;
        }
        return await _commit(now, row, typed, previous, sourceColumn);
      }
      _show(data, row, seen);
      final after = typedAfter(before, row, values);
      final at = after.row;
      // Another writer changed the same cell: that is for the user to see.
      if (at == null || after.theirs.isNotEmpty) return SaveResult.failed;
      if (now.readOnly || now.isLocked(at)) return SaveResult.readOnly;
      final column = sourceColumn == null
          ? -1
          : now.columns.indexWhere(
              (c) => c.name == before.columns[sourceColumn].name,
            );
      if (column < 0 && listEquals(after.values, now.rows[at])) {
        return SaveResult.saved;
      }
      return await _commit(
        now,
        at,
        after.values,
        List.of(now.rows[at]),
        column < 0 ? null : column,
      );
    } finally {
      _nextTurn();
    }
  }

  /// Edits that wait for the write before them, the oldest first.
  final _turns = <Completer<void>>[];

  /// What those edits changed, in the same order.
  final _waiting = <_Edit>[];

  void _nextTurn() {
    if (_turns.isEmpty || _busy || (_hasConflict && !_disposed)) return;
    _turns.removeAt(0).complete();
  }

  bool _disposed = false;

  /// Waiting edits are still written after this.
  @override
  void dispose() {
    _disposed = true;
    super.dispose();
    _nextTurn();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  Future<SaveResult> _commit(
    TableData data,
    int row,
    List<String> values,
    List<String> previous,
    int? sourceColumn,
  ) async {
    final savedValues = List<String>.of(values);
    // Shown at once: on a slow phone the note write takes over a second.
    _show(data, row, savedValues);
    final changes = TableChanges(
      edited: {row: savedValues},
      sourceColumn: sourceColumn,
    );
    final result = await _save(changes, () {
      final edit = (row: row, previous: previous, values: savedValues);
      // Rows read again during the write can stand in another order.
      final now = _data;
      final shown = now == null || identical(now, data)
          ? edit
          : _editIn(now, data, edit);
      if (shown != null) _undoStack.add(shown);
    });
    if (result != SaveResult.saved) _show(data, row, previous);
    return result;
  }

  /// Puts [values] in [row] of [data], and on screen if that data still is.
  void _show(TableData data, int row, List<String> values) {
    if (row >= data.rows.length) return;
    data.rows[row] = List.of(values);
    if (!identical(_data, data)) return;
    _dataVersion++;
    notifyListeners();
  }

  TableChanges? get pendingChanges => _pendingChanges;

  Future<SaveResult> addRow(List<String> values) async {
    final data = _data;
    if (data == null || _locked || values.length != data.columns.length) {
      return SaveResult.failed;
    }
    if (data.readOnly) return SaveResult.readOnly;
    if (values.every((value) => value.isEmpty)) return SaveResult.saved;
    final row = List<String>.of(values);
    return _save(
      TableChanges(added: [row]),
      () => _afterStructural(data, () => data.rows.add(List.of(row))),
    );
  }

  Future<SaveResult> deleteRow(int row) async {
    final data = _data;
    if (data == null || _locked || row < 0 || row >= data.rows.length) {
      return SaveResult.failed;
    }
    if (data.readOnly || !data.canDeleteRows || data.isLocked(row)) {
      return SaveResult.readOnly;
    }
    return _save(
      TableChanges(deleted: {row}),
      () => _afterStructural(data, () {
        data.rows.removeAt(row);
        if (row < data.rowPaths.length) data.rowPaths.removeAt(row);
        final locks = Map<int, String>.of(data.lockedRows);
        data.lockedRows.clear();
        for (final entry in locks.entries) {
          if (entry.key != row) {
            data.lockedRows[entry.key > row ? entry.key - 1 : entry.key] =
                entry.value;
          }
        }
        _undoStack.clear();
      }),
    );
  }

  Future<SaveResult> renameColumn(int index, String name) async {
    final data = _data;
    if (data == null || _locked || index < 0 || index >= data.columns.length) {
      return SaveResult.failed;
    }
    if (data.readOnly || data.fixedColumns) return SaveResult.readOnly;
    name = name.trim();
    final old = data.columns[index];
    if (name.isEmpty ||
        data.columns.asMap().entries.any(
          (e) => e.key != index && e.value.name == name,
        )) {
      return SaveResult.failed;
    }
    if (name == old.name) return SaveResult.saved;
    final header = data.columns.map((c) => c.name).toList()..[index] = name;
    final rows = data.rows.map(List<String>.of).toList();
    return _save(TableChanges(header: header, allRows: rows), () async {
      data.columns[index] = _column(old, name, old.type);
      data.rows
        ..clear()
        ..addAll(rows);
      _undoStack.clear();
      final settings = source.settings;
      final oldName = old.name;
      if (settings.types.containsKey(oldName) ||
          settings.options.containsKey(oldName) ||
          settings.listColumns.contains(oldName) ||
          settings.sortColumn == oldName ||
          settings.filters.containsKey(oldName)) {
        Map<String, T> rename<T>(Map<String, T> map) => {
          for (final entry in map.entries)
            (entry.key == oldName ? name : entry.key): entry.value,
        };
        // The file is already renamed: a failing sidecar write must not turn
        // the saved rename into a failure.
        try {
          await source.saveSettings(
            TableSettings(
              types: rename(settings.types),
              options: rename(settings.options),
              listColumns: [
                for (final value in settings.listColumns)
                  value == oldName ? name : value,
              ],
              sortColumn: settings.sortColumn == oldName
                  ? name
                  : settings.sortColumn,
              sortAscending: settings.sortAscending,
              filters: rename(settings.filters),
              views: settings.views,
            ),
          );
        } catch (error, stack) {
          _log('save the column settings', error, stack);
        }
      }
    });
  }

  Future<SaveResult> addColumn(String name) async {
    final data = _data;
    if (data == null || _locked) return SaveResult.failed;
    if (data.readOnly || data.fixedColumns) return SaveResult.readOnly;
    name = name.trim();
    if (name.isEmpty || data.columns.any((c) => c.name == name)) {
      return SaveResult.failed;
    }
    final header = [...data.columns.map((c) => c.name), name];
    final rows = _paddedRows(data);
    for (final row in rows) {
      row.insert(data.columns.length, '');
    }
    return _save(
      TableChanges(
        header: header,
        allRows: rows,
        addedColumn: data.columns.length,
      ),
      () => _afterStructural(data, () {
        data.columns.add(TableColumn(name, ColumnType.text));
        data.rows
          ..clear()
          ..addAll(rows);
        _undoStack.clear();
      }),
    );
  }

  Future<SaveResult> deleteColumn(int index) async {
    final data = _data;
    if (data == null || _locked || index < 0 || index >= data.columns.length) {
      return SaveResult.failed;
    }
    if (data.readOnly || data.fixedColumns) return SaveResult.readOnly;
    if (data.columns.length == 1) return SaveResult.failed;
    final header = data.columns.map((c) => c.name).toList()..removeAt(index);
    final rows = _paddedRows(data);
    for (final row in rows) {
      row.removeAt(index);
    }
    return _save(
      TableChanges(header: header, allRows: rows, deletedColumn: index),
      () => _afterStructural(data, () {
        data.columns.removeAt(index);
        data.rows
          ..clear()
          ..addAll(rows);
        _undoStack.clear();
      }),
    );
  }

  /// Indexes of merges, fixed rows and rich sources shift with a structural
  /// change, so a table that has them is read again instead of patched.
  FutureOr<void> _afterStructural(TableData data, void Function() patch) {
    if (data.merges.isEmpty &&
        data.fixedRows.isEmpty &&
        data.richSources.isEmpty) {
      patch();
      return null;
    }
    return load();
  }

  List<List<String>> _paddedRows(TableData data) => [
    for (final row in data.rows)
      [...row, for (var i = row.length; i < data.columns.length; i++) ''],
  ];

  TableColumn _column(TableColumn old, String name, ColumnType type) =>
      TableColumn(
        name,
        type,
        options: old.options,
        readOnly: old.readOnly,
        label: old.label,
        multiple: old.multiple,
        range: old.range,
      );

  Future<bool> setColumnType(int index, ColumnType type) async {
    final data = _data;
    if (data == null ||
        _locked ||
        data.readOnly ||
        data.fixedColumns ||
        index < 0 ||
        index >= data.columns.length) {
      return false;
    }
    _busy = true;
    try {
      final old = data.columns[index];
      final settings = source.settings;
      await source.saveSettings(
        settings.copyWith(types: {...settings.types, old.name: type}),
      );
      data.columns[index] = _column(old, old.name, type);
      _dataVersion++;
      return true;
    } catch (error, stack) {
      _log('change the column type', error, stack);
      return false;
    } finally {
      _busy = false;
      notifyListeners();
      _nextTurn();
    }
  }

  /// Saves the table with the refused changes, and the edits that wait behind
  /// them, as a new one. This table's own Undo ends there.
  Future<String?> saveCopy() async {
    final changes = _pendingChanges;
    if (changes == null) return null;
    final waiting = List.of(_waiting);
    final edited = {
      for (final entry in changes.edited.entries)
        entry.key: List.of(entry.value),
    };
    for (final edit in waiting) {
      final row = edited[edit.row] ??= List.of(edit.previous);
      for (var i = 0; i < row.length; i++) {
        if (edit.values[i] != edit.previous[i]) row[i] = edit.values[i];
      }
    }
    try {
      final path = await source.saveCopy(
        waiting.isEmpty
            ? changes
            : TableChanges(
                edited: edited,
                added: changes.added,
                deleted: changes.deleted,
                header: changes.header,
                allRows: changes.allRows,
                addedColumn: changes.addedColumn,
                deletedColumn: changes.deletedColumn,
              ),
      );
      if (path != null && identical(_pendingChanges, changes)) {
        waiting.forEach(_waiting.remove);
        _undoStack.clear();
        for (final record in openRecords) {
          record.copied(edited);
        }
        clearConflict();
      }
      return path;
    } catch (error, stack) {
      _log('save a copy of the table', error, stack);
      return null;
    }
  }

  bool get canUndo => _undoStack.isNotEmpty;

  Future<SaveResult> undo() async {
    if (_undoStack.isEmpty || _busy) return SaveResult.failed;
    final (:row, previous: values, values: _) = _undoStack.last;
    final data = _data;
    if (data == null || row < 0 || row >= data.rows.length) {
      return SaveResult.failed;
    }
    if (data.readOnly || data.isLocked(row)) return SaveResult.readOnly;
    final current = List<String>.of(data.rows[row]);
    _show(data, row, values);
    final result = await _save(
      TableChanges(edited: {row: List.of(values)}),
      () {
        _undoStack.removeLast();
      },
    );
    if (result != SaveResult.saved) _show(data, row, current);
    return result;
  }

  Future<SaveResult> _save(
    TableChanges changes,
    FutureOr<void> Function() onSaved,
  ) async {
    _busy = true;
    _reshaping = changes.deleted.isNotEmpty || changes.allRows != null;
    _refusal = null;
    SaveResult result;
    try {
      result = await source.save(changes);
      if (result == SaveResult.failed && source is RefusingTableSource) {
        _refusal = (source as RefusingTableSource).lastRefusal;
      }
      if (result == SaveResult.saved) {
        _dataVersion++;
        await onSaved();
      } else if (result == SaveResult.changedOnDisk) {
        _hasConflict = true;
        _pendingChanges = changes;
      }
    } catch (error, stack) {
      _log('save the table', error, stack);
      result = SaveResult.failed;
    } finally {
      _busy = _reshaping = false;
      notifyListeners();
      _nextTurn();
    }
    return result;
  }

  /// Whether what was saved is in its file.
  Future<bool> written() async {
    final Object page = source;
    return page is! PageTableSource || await page.written();
  }

  bool get hasConflict => _hasConflict;

  void clearConflict() {
    if (!_hasConflict && _pendingChanges == null) return;
    _hasConflict = false;
    _pendingChanges = null;
    notifyListeners();
    _nextTurn();
  }

  static void _log(String doing, Object error, StackTrace stack) =>
      unawaited(AppLog.instance?.record(doing, error, stack));

  bool get busy => _busy;

  /// Rows and columns must stay in place while an edit is written or waits.
  bool get _locked => _busy || _turns.isNotEmpty;
}
