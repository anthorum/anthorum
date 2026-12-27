import 'package:anthorum_core/table.dart';

import '../rich_editor.dart';
import 'package:anthorum_ui/table/database_controller.dart'
    show PageTableSource;

class NoteTableSource
    implements TableSource, RefusingTableSource, PageTableSource {
  NoteTableSource({
    required this.controller,
    required this.blockId,
    required this.notePath,
    this.writePage,
  });

  /// Writes the page the table stands in; false when its file was not written.
  /// [save] only changes the editor's text.
  final Future<bool> Function()? writePage;

  @override
  Future<bool> written() async => await writePage?.call() ?? true;

  final AnthorumEditingController controller;
  final String blockId;
  final String notePath;
  String? _loadedSource;
  TableData? _data;
  TypstTableModel? _model;
  String? _refusal;
  TableSettings _settings = const TableSettings();

  @override
  String? get lastRefusal => _refusal;

  @override
  Future<TableData> load() async {
    final source = controller.protectedSource(blockId);
    _loadedSource = source;
    final title = notePath.split('/').last.replaceFirst(RegExp(r'\.typ$'), '');
    final loaded = loadTypstTable(source);
    final model = _model = loaded.model;
    if (model == null) {
      return _data = TableData(
        title: title,
        columns: const [],
        rows: const [],
        readOnly: true,
        notice: loaded.reason,
      );
    }
    final grid = model.grid;
    final text = model.table.source;
    String body(PlacedCell cell) {
      final range = cell.child?.body;
      return range == null ? '' : text.substring(range.start, range.end);
    }

    PlacedCell? covering(int row, int column) {
      for (final cell in grid.cells) {
        if (cell.child != null &&
            cell.row <= row &&
            row < cell.row + cell.rowSpan &&
            cell.column <= column &&
            column < cell.column + cell.colSpan) {
          return cell;
        }
      }
      return null;
    }

    String shown(int row, int column) {
      final cell = covering(row, column);
      return cell == null ? '' : typstCellText(body(cell)).text;
    }

    bool allIn(int row, TypstGroup group) {
      final starting = grid.cells.where((c) => c.row == row).toList();
      return starting.isNotEmpty && starting.every((c) => c.group == group);
    }

    final rows = <List<String>>[];
    final fixedRows = <int, String>{};
    final rich = <int, Map<int, String>>{};
    for (var gridRow = 0; gridRow < grid.rows; gridRow++) {
      if (gridRow == grid.namesRow) continue;
      final index = rows.length;
      rows.add([for (var c = 0; c < grid.columns; c++) shown(gridRow, c)]);
      if (allIn(gridRow, TypstGroup.header)) fixedRows[index] = 'Header';
      if (allIn(gridRow, TypstGroup.footer)) fixedRows[index] = 'Footer';
      for (final cell in grid.cells) {
        if (cell.row == gridRow &&
            cell.child != null &&
            !typstCellText(body(cell)).plain) {
          (rich[index] ??= {})[cell.column] = body(cell);
        }
      }
    }
    final merges = [
      for (final cell in grid.cells)
        if (cell.child != null && (cell.rowSpan > 1 || cell.colSpan > 1))
          TableMerge(
            row: cell.row,
            column: cell.column,
            rowSpan: cell.rowSpan,
            colSpan: cell.colSpan,
          ),
    ];
    final folderLocked = tableReadOnlyPath(notePath);
    return _data = TableData(
      title: title,
      columns: [
        for (var c = 0; c < grid.columns; c++)
          TableColumn(shown(grid.namesRow, c), ColumnType.text),
      ],
      rows: rows,
      readOnly: folderLocked,
      notice: folderLocked
          ? 'Tables in ${notePath.split('/').first}/ are read-only.'
          : keepsFileOrder(
              TableData(
                title: title,
                columns: const [],
                rows: const [],
                merges: merges,
                fixedRows: fixedRows,
                namesRow: grid.namesRow,
              ),
            )
          ? 'Sort and filter are off: a cell in this table spans rows.'
          : null,
      merges: merges,
      fixedRows: fixedRows,
      namesRow: grid.namesRow,
      richSources: rich,
    );
  }

  @override
  Future<SaveResult> save(TableChanges changes) async {
    _refusal = null;
    final data = _data;
    if (data == null || data.readOnly) return SaveResult.readOnly;
    var model = _model;
    if (_loadedSource == null || model == null) return SaveResult.failed;
    String current;
    try {
      current = controller.protectedSource(blockId);
    } on StateError {
      return SaveResult.changedOnDisk;
    }
    if (current != _loadedSource) return SaveResult.changedOnDisk;

    var source = model.table.source;
    SaveResult refuse(String reason) {
      _refusal = reason;
      return SaveResult.failed;
    }

    // Applies one patch and reads the model again; null means it was refused.
    String? reason;
    bool apply(TypstPatch patch) {
      final next = patch.source;
      if (next == null) {
        reason = patch.reason;
        return false;
      }
      final loaded = loadTypstTable(next).model;
      if (loaded == null) {
        reason = 'The change could not be written: edit the table\'s source.';
        return false;
      }
      source = next;
      model = loaded;
      return true;
    }

    // Edited cells first: a cell patch moves no row or column, so the row
    // indexes of the other steps stay those of the loaded table. A slot that a
    // merged cell covers edits that cell once, the first changed slot wins.
    final patched = <(int, int)>{};
    for (final row in changes.edited.keys.toList()..sort()) {
      if (row < 0 || row >= data.rows.length) continue;
      final values = changes.edited[row]!;
      for (var c = 0; c < values.length && c < data.columns.length; c++) {
        final value = values[c];
        final rich = data.richSources[row]?[c];
        final typed = rich != null && c == changes.sourceColumn;
        if (value == rich || (value == data.rows[row][c] && !typed)) {
          continue;
        }
        final gridRow = data.gridRow(row);
        final cell = model!.grid.cells.firstWhere(
          (k) =>
              k.row <= gridRow &&
              gridRow < k.row + k.rowSpan &&
              k.column <= c &&
              c < k.column + k.colSpan,
        );
        if (!patched.add((cell.row, cell.column))) continue;
        // A cell with markup is edited as its Typst source (rich-cell editor).
        if (!apply(
          patchTypstCellText(model!, gridRow, c, value, asSource: rich != null),
        )) {
          return refuse(reason!);
        }
      }
    }
    for (final row
        in changes.deleted.toList()..sort((a, b) => b.compareTo(a))) {
      if (row < 0 || row >= data.rows.length) continue;
      if (!apply(deleteTypstRow(model!, data.gridRow(row)))) {
        return refuse(reason!);
      }
    }
    for (final values in changes.added) {
      if (!apply(addTypstRow(model!))) return refuse(reason!);
      final newRow = model!.grid.cells
          .where((k) => k.group != TypstGroup.footer)
          .map((k) => k.row)
          .reduce((a, b) => a > b ? a : b);
      for (var c = 0; c < values.length && c < model!.grid.columns; c++) {
        if (values[c].isEmpty) continue;
        if (!apply(patchTypstCellText(model!, newRow, c, values[c]))) {
          return refuse(reason!);
        }
      }
    }
    final header = changes.header;
    if (header != null) {
      final old = data.columns.length;
      if (header.length == old + 1) {
        if (changes.addedColumn != null && changes.addedColumn != old) {
          return refuse(
            'This column could not be added: edit the table\'s source.',
          );
        }
        if (!apply(addTypstColumn(model!, header.last))) return refuse(reason!);
      } else if (header.length == old - 1) {
        var index = changes.deletedColumn ?? 0;
        if (changes.deletedColumn == null) {
          while (index < header.length &&
              header[index] == data.columns[index].name) {
            index++;
          }
        }
        if (!apply(deleteTypstColumn(model!, index))) return refuse(reason!);
      } else if (header.length == old) {
        for (var c = 0; c < old; c++) {
          if (header[c] == data.columns[c].name) continue;
          if (!apply(patchTypstCellText(model!, data.namesRow, c, header[c]))) {
            return refuse(reason!);
          }
        }
      }
    }
    if (source != current) controller.replaceProtected(blockId, source);
    await load();
    return SaveResult.saved;
  }

  @override
  Future<String?> saveCopy(TableChanges changes) async => null;

  @override
  TableSettings get settings => _settings;

  @override
  Future<void> saveSettings(TableSettings settings) async {
    _settings = settings;
  }
}
