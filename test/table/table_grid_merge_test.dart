import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:two_dimensional_scrollables/two_dimensional_scrollables.dart';
import 'package:anthorum_ui/table/table_grid.dart';
import 'package:anthorum_core/table.dart';

void main() {
  void setScreenSize(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> showGrid(
    WidgetTester tester,
    TableData data,
    List<int> order, {
    void Function(int, int)? onCellTap,
  }) async {
    setScreenSize(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TableGrid(data: data, order: order, onCellTap: onCellTap),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder cell(int row, int column) =>
      find.byKey(Key('grid-cell-$row-$column'));

  const data = TableData(
    title: 'Merges',
    columns: [
      TableColumn('Name', ColumnType.text),
      TableColumn('Role', ColumnType.text),
      TableColumn('Team', ColumnType.text),
    ],
    rows: [
      ['wide', 'wide', 'n'],
      ['r', 'p', 'q'],
      ['r', 'p2', 'q2'],
      ['Total', '6', ''],
    ],
    merges: [
      TableMerge(row: 1, column: 0, rowSpan: 1, colSpan: 2),
      TableMerge(row: 2, column: 0, rowSpan: 2, colSpan: 1),
    ],
    fixedRows: {3: 'Footer'},
    namesRow: 0,
  );

  testWidgets('merged cells span columns and rows and report their origin', (
    tester,
  ) async {
    (int, int)? tapped;
    await showGrid(
      tester,
      data,
      const [0, 1, 2, 3],
      onCellTap: (row, column) => tapped = (row, column),
    );

    expect(cell(0, 0), findsOneWidget);
    expect(cell(0, 1), findsNothing);
    expect(
      tester.getSize(cell(0, 0)).width,
      closeTo(
        tester.getSize(find.byKey(const Key('grid-header-Name'))).width +
            tester.getSize(find.byKey(const Key('grid-header-Role'))).width,
        0.01,
      ),
    );
    await tester.tap(cell(0, 0));
    expect(tapped, (0, 0));

    expect(cell(1, 0), findsOneWidget);
    expect(cell(2, 0), findsNothing);
    expect(
      tester.getSize(cell(1, 0)).height,
      closeTo(2 * tester.getSize(cell(1, 1)).height, 0.01),
    );
    await tester.tap(cell(1, 0));
    expect(tapped, (1, 0));
  });

  testWidgets('merges with nonadjacent displayed rows remain plain cells', (
    tester,
  ) async {
    await showGrid(tester, data, const [2, 1, 0, 3]);

    expect(cell(1, 0), findsOneWidget);
    expect(cell(2, 0), findsOneWidget);
    expect(
      tester.getSize(cell(1, 0)).height,
      closeTo(tester.getSize(cell(1, 1)).height, 0.01),
    );
    expect(
      tester.getSize(cell(2, 0)).height,
      closeTo(tester.getSize(cell(2, 1)).height, 0.01),
    );
  });

  testWidgets('an extra fixed header row and names row both stay pinned', (
    tester,
  ) async {
    final headerData = TableData(
      title: 'Header',
      columns: const [
        TableColumn('A', ColumnType.text),
        TableColumn('B', ColumnType.text),
      ],
      rows: [
        const ['G1', 'G2'],
        ...List.generate(40, (index) => ['row $index', 'value $index']),
      ],
      fixedRows: const {0: 'Header'},
      namesRow: 1,
    );
    await showGrid(tester, headerData, List.generate(41, (index) => index));

    final firstRow = cell(0, 0);
    final names = find.byKey(const Key('grid-header-A'));
    expect(firstRow, findsOneWidget);
    expect(names, findsOneWidget);
    expect(tester.getBottomLeft(firstRow).dy, tester.getTopLeft(names).dy);

    await tester.drag(find.byType(TableView), const Offset(0, -600));
    await tester.pumpAndSettle();

    expect(firstRow.hitTestable(), findsOneWidget);
    expect(names.hitTestable(), findsOneWidget);
    expect(cell(1, 0), findsNothing);
  });

  testWidgets('a grid without merges or fixed rows still draws plain cells', (
    tester,
  ) async {
    const plain = TableData(
      title: 'Plain',
      columns: [
        TableColumn('Name', ColumnType.text),
        TableColumn('Role', ColumnType.text),
      ],
      rows: [
        ['Ana', 'Writer'],
      ],
    );
    await showGrid(tester, plain, const [0]);

    expect(cell(0, 0), findsOneWidget);
    expect(cell(0, 1), findsOneWidget);
    expect(find.byKey(const Key('grid-header-Name')), findsOneWidget);
    expect(find.byKey(const Key('grid-header-Role')), findsOneWidget);
  });
}
