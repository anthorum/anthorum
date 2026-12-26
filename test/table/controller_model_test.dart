import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_ui/table/database_controller.dart';

class _Source implements TableSource {
  _Source(this.data, {this.nextResult = SaveResult.saved, this.nextLoad});

  TableData data;
  SaveResult nextResult;
  TableData? nextLoad;
  int loadCalls = 0;
  final saves = <TableChanges>[];

  @override
  Future<TableData> load() async {
    loadCalls++;
    final loaded = nextLoad;
    if (loaded != null && loadCalls > 1) return loaded;
    return data;
  }

  @override
  Future<SaveResult> save(TableChanges changes) async {
    saves.add(changes);
    return nextResult;
  }

  @override
  Future<String?> saveCopy(TableChanges changes) async => null;

  @override
  TableSettings get settings => const TableSettings();

  @override
  Future<void> saveSettings(TableSettings settings) async {}
}

class _SlowSource extends _Source {
  _SlowSource(super.data, {super.nextLoad});

  final gate = Completer<void>();

  @override
  Future<SaveResult> save(TableChanges changes) async {
    await gate.future;
    return super.save(changes);
  }
}

class _RefusingSource extends _Source implements RefusingTableSource {
  _RefusingSource(super.data, {super.nextResult});

  @override
  String? lastRefusal = 'Nope';
}

TableData _data({
  List<List<String>> rows = const [
    ['a', 'b'],
  ],
  List<TableMerge> merges = const [],
  Map<int, String> fixedRows = const {},
  int namesRow = 0,
  Map<int, Map<int, String>> richSources = const {},
}) => TableData(
  title: 'T',
  columns: const [
    TableColumn('A', ColumnType.text),
    TableColumn('B', ColumnType.text),
  ],
  rows: rows.map(List<String>.of).toList(),
  merges: merges,
  fixedRows: fixedRows,
  namesRow: namesRow,
  richSources: richSources,
);

void main() {
  group('Undo after the list was read again', () {
    TableData pages(List<(String, List<String>)> rows) => TableData(
      title: 'T',
      columns: [
        const TableColumn('Name', ColumnType.text),
        const TableColumn('Status', ColumnType.text),
        const TableColumn('Changed', ColumnType.text),
      ],
      rows: [for (final (_, row) in rows) List.of(row)],
      rowPaths: [for (final (path, _) in rows) path],
    );

    Future<(DatabaseController, _Source)> edited(TableData later) async {
      final source = _Source(
        pages([
          ('a.typ', ['A', 'todo', '1']),
          ('b.typ', ['B', 'todo', '1']),
        ]),
        nextLoad: later,
      );
      final controller = DatabaseController(source);
      addTearDown(controller.dispose);
      await controller.load();
      await controller.commitRow(1, ['B', 'done', '1']);
      await controller.load();
      return (controller, source);
    }

    test('finds the row and puts back only the edited cell', () async {
      final (controller, source) = await edited(
        pages([
          ('new.typ', ['New', 'todo', '3']),
          ('b.typ', ['B', 'done', '2']),
          ('a.typ', ['A', 'todo', '1']),
        ]),
      );
      expect(await controller.undo(), SaveResult.saved);
      expect(source.saves.last.edited, {
        1: ['B', 'todo', '2'],
      });
      expect(controller.canUndo, isFalse);
    });

    test('holds when the rows are read again during the write', () async {
      final source = _SlowSource(
        pages([
          ('a.typ', ['A', 'todo', '1']),
          ('b.typ', ['B', 'todo', '1']),
        ]),
        nextLoad: pages([
          ('b.typ', ['B', 'done', '2']),
          ('a.typ', ['A', 'todo', '1']),
        ]),
      );
      final controller = DatabaseController(source);
      addTearDown(controller.dispose);
      await controller.load();
      final saved = controller.commitRow(1, ['B', 'done', '1']);
      await controller.load();
      source.gate.complete();
      expect(await saved, SaveResult.saved);
      expect(await controller.undo(), SaveResult.saved);
      expect(source.saves.last.edited, {
        0: ['B', 'todo', '2'],
      });
    });

    test('is gone when the cell changed since or the page went', () async {
      for (final later in [
        pages([
          ('b.typ', ['B', 'doing', '2']),
        ]),
        pages([
          ('a.typ', ['A', 'done', '1']),
        ]),
      ]) {
        final (controller, source) = await edited(later);
        expect(controller.canUndo, isFalse);
        expect(source.saves, hasLength(1));
      }
    });
  });

  test('load preserves the table model fields', () async {
    final source = _Source(
      _data(
        merges: const [TableMerge(row: 1, column: 0, rowSpan: 2, colSpan: 1)],
        fixedRows: const {2: 'Footer'},
        namesRow: 1,
        richSources: const {
          0: {1: '#strong[x]'},
        },
      ),
    );
    final controller = DatabaseController(source);

    await controller.load();

    expect(controller.data!.merges.single.row, 1);
    expect(controller.data!.merges.single.column, 0);
    expect(controller.data!.merges.single.rowSpan, 2);
    expect(controller.data!.merges.single.colSpan, 1);
    expect(controller.data!.fixedRows, {2: 'Footer'});
    expect(controller.data!.namesRow, 1);
    expect(controller.data!.richSources, {
      0: {1: '#strong[x]'},
    });
  });

  test('column changes name the added or deleted column', () async {
    final source = _Source(_data());
    final controller = DatabaseController(source);
    await controller.load();

    await controller.addColumn('N');
    final added = source.saves.single;
    expect(added.addedColumn, 2);
    expect(added.deletedColumn, isNull);
    expect(added.header, ['A', 'B', 'N']);
    expect(added.allRows, [
      ['a', 'b', ''],
    ]);

    await controller.deleteColumn(1);
    final deleted = source.saves.last;
    expect(deleted.deletedColumn, 1);
    expect(deleted.addedColumn, isNull);
    expect(deleted.header, ['A', 'N']);
    expect(deleted.allRows, [
      ['a', ''],
    ]);
  });

  test('refusal is exposed only for the most recent refused save', () async {
    final ordinary = DatabaseController(_Source(_data()));
    expect(ordinary.refusal, isNull);

    final source = _RefusingSource(_data(), nextResult: SaveResult.failed);
    final controller = DatabaseController(source);
    await controller.load();
    expect(await controller.commitRow(0, ['changed', 'b']), SaveResult.failed);
    expect(controller.refusal, 'Nope');

    source.nextResult = SaveResult.saved;
    expect(await controller.commitRow(0, ['changed', 'b']), SaveResult.saved);
    expect(controller.refusal, isNull);
  });

  test('addRow reloads when fixed layout rows are present', () async {
    final source = _Source(
      _data(fixedRows: const {2: 'Footer'}),
      nextLoad: _data(
        rows: const [
          ['a', 'b'],
          ['x', 'y'],
        ],
        fixedRows: const {2: 'Footer'},
      ),
    );
    final controller = DatabaseController(source);
    await controller.load();

    await controller.addRow(['x', 'y']);

    expect(controller.data!.rows.length, 2);
    expect(source.loadCalls, 2);
  });

  test('addRow does not reload without layout fields', () async {
    final source = _Source(_data());
    final controller = DatabaseController(source);
    await controller.load();

    await controller.addRow(['x', 'y']);

    expect(source.loadCalls, 1);
  });
}
