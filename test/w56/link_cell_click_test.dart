import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/database_controller.dart';
import 'package:anthorum/table/database_screen.dart';
import 'package:anthorum/table/table_grid.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart';

const _columns = [
  TableColumn('Name', ColumnType.text),
  TableColumn(
    'organization',
    ColumnType.entity,
    label: 'Organization',
    multiple: true,
  ),
  TableColumn('boss', ColumnType.entity, label: 'Boss'),
];
const _rows = [
  ['Mara', '[[o1|Acme]]', ''],
  ['Teo', '', '[[p1|Ana]]'],
];
const _panel = Key('record-side-panel');
Finder _cell(int row, int column) => find.byKey(Key('grid-cell-$row-$column'));

class _Source implements TableSource {
  _Source({this.lockedRows = const {}, this.readOnly = false});
  final Map<int, String> lockedRows;
  final bool readOnly;
  final saves = <TableChanges>[];

  @override
  Future<TableData> load() async => TableData(
    title: 'People',
    columns: _columns,
    rows: [for (final row in _rows) List.of(row)],
    rowPaths: const ['mara.typ', 'teo.typ'],
    lockedRows: lockedRows,
    readOnly: readOnly,
    fixedColumns: true,
  );
  @override
  Future<SaveResult> save(TableChanges changes) async {
    saves.add(changes);
    return SaveResult.saved;
  }

  @override
  Future<String?> saveCopy(TableChanges changes) async => null;
  @override
  TableSettings get settings => const TableSettings();
  @override
  Future<void> saveSettings(TableSettings settings) async {}
}

class _Picker {
  final calls =
      <({String column, String cell, Rect? anchor, String? rowPath})>[];
  NoteRef? result = const NoteRef(
    id: 'o2',
    path: 'beta.typ',
    title: 'Beta, Inc.',
    outgoingLinks: [],
  );
  Future<NoteRef?> call(
    BuildContext context,
    TableColumn column,
    String cell, {
    Rect? anchor,
    String? rowPath,
    bool allowCreate = true,
  }) async {
    calls.add((
      column: column.name,
      cell: cell,
      anchor: anchor,
      rowPath: rowPath,
    ));
    return result;
  }
}

Future<({_Source source, DatabaseController controller, _Picker picker})> _open(
  WidgetTester tester, {
  bool withPicker = true,
  bool readOnly = false,
  Map<int, String> lockedRows = const {},
}) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final source = _Source(readOnly: readOnly, lockedRows: lockedRows);
  final controller = DatabaseController(source);
  await controller.load();
  final picker = _Picker();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DatabaseScreen(
          controller: controller,
          title: 'People',
          icon: Icons.people,
          initialLayout: ViewLayout.table,
          onNew: () {},
          pickRelation: withPicker ? picker.call : null,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (source: source, controller: controller, picker: picker);
}

Future<void> _click(
  WidgetTester tester,
  int row,
  int column, {
  PointerDeviceKind kind = PointerDeviceKind.mouse,
}) async {
  await tester.tap(_cell(row, column), kind: kind);
  await tester.pumpAndSettle();
}

void main() {
  group('cellEditableInPlace', () {
    final data = TableData(title: 'T', columns: _columns, rows: _rows);
    test('link fields are editable only on editable rows and tables', () {
      expect(cellEditableInPlace(data, 0, 1), isTrue);
      expect(
        cellEditableInPlace(
          TableData(title: 'T', columns: _columns, rows: _rows, readOnly: true),
          0,
          1,
        ),
        isFalse,
      );
      expect(
        cellEditableInPlace(
          TableData(
            title: 'T',
            columns: _columns,
            rows: _rows,
            lockedRows: const {0: 'lock'},
          ),
          0,
          1,
        ),
        isFalse,
      );
      expect(
        cellEditableInPlace(
          TableData(
            title: 'T',
            columns: [
              ..._columns.take(1),
              const TableColumn(
                'organization',
                ColumnType.entity,
                readOnly: true,
              ),
              _columns[2],
            ],
            rows: _rows,
          ),
          0,
          1,
        ),
        isFalse,
      );
    });
  });

  testWidgets('mouse click picks and appends a link at the cell anchor', (
    tester,
  ) async {
    final opened = await _open(tester);
    final anchor = tester.getRect(_cell(0, 1));
    await _click(tester, 0, 1);
    expect(opened.picker.calls, hasLength(1));
    expect(opened.picker.calls.single.column, 'organization');
    expect(opened.picker.calls.single.cell, '[[o1|Acme]]');
    expect(opened.picker.calls.single.anchor, anchor);
    expect(opened.picker.calls.single.rowPath, 'mara.typ');
    expect(opened.source.saves.single.edited[0], [
      'Mara',
      '[[o1|Acme]], [[o2|Beta, Inc.]]',
      '',
    ]);
    expect(find.text('Saved 1 change'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byKey(_panel), findsNothing);
  });

  testWidgets('mouse click replaces a single link', (tester) async {
    final opened = await _open(tester);
    await _click(tester, 1, 2);
    expect(opened.source.saves.single.edited[1], [
      'Teo',
      '',
      '[[o2|Beta, Inc.]]',
    ]);
  });

  testWidgets('null picker result does not save', (tester) async {
    final opened = await _open(tester);
    opened.picker.result = null;
    await _click(tester, 0, 1);
    expect(opened.source.saves, isEmpty);
  });

  testWidgets('without picker a mouse click opens the side panel', (
    tester,
  ) async {
    await _open(tester, withPicker: false);
    await _click(tester, 0, 1);
    expect(find.byKey(_panel), findsOneWidget);
  });

  for (final withPicker in [true, false]) {
    testWidgets('touch opens the record (picker: $withPicker)', (tester) async {
      await _open(tester, withPicker: withPicker);
      await _click(tester, 0, 1, kind: PointerDeviceKind.touch);
      expect(find.byKey(_panel), findsOneWidget);
    });
  }

  testWidgets('side panel receives picker capability', (tester) async {
    await _open(tester);
    await _click(tester, 0, 0);
    expect(find.byKey(const Key('link-add-organization')), findsOneWidget);
  });

  testWidgets('side panel has no add link without picker', (tester) async {
    await _open(tester, withPicker: false);
    await _click(tester, 0, 0);
    expect(find.byKey(const Key('link-add-organization')), findsNothing);
  });

  testWidgets('empty editable link cell shows add hint', (tester) async {
    await _open(tester);
    expect(
      find.descendant(of: _cell(1, 1), matching: find.text('+ add')),
      findsOneWidget,
    );
  });
}
