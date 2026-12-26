import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/table_grid.dart';
import 'package:anthorum_core/table.dart';

const _data = TableData(
  title: 'People',
  columns: [
    TableColumn('Name', ColumnType.text),
    TableColumn('Role', ColumnType.select, options: ['Engineer', 'Designer']),
  ],
  rows: [
    ['Ana', 'Engineer'],
    ['Bo', 'Designer'],
    ['Cal', ''],
    ['Dee', 'Engineer'],
  ],
);

void _setScreenSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _showGrid(
  WidgetTester tester, {
  List<int> order = const [0, 1, 2, 3],
  List<RowGroup>? groups,
  void Function(int, int)? onCellTap,
  void Function(int, int, Rect)? onCellClick,
}) async {
  _setScreenSize(tester);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: TableGrid(
          data: _data,
          order: order,
          groups: groups,
          onCellTap: onCellTap,
          onCellClick: onCellClick,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _cell(int row, int column) => find.byKey(Key('grid-cell-$row-$column'));
Finder _group(int index) => find.byKey(Key('grid-group-$index'));

void main() {
  final groups = groupRows(_data, [0, 1, 2, 3], 'Role');

  testWidgets('null groups keep the ordered rows without group headers', (
    tester,
  ) async {
    await _showGrid(tester, order: [0, 3, 1, 2]);

    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith('grid-group-'),
      ),
      findsNothing,
    );
    expect(_cell(0, 0), findsOneWidget);
    expect(_cell(3, 0), findsOneWidget);
    expect(_cell(1, 0), findsOneWidget);
    expect(_cell(2, 0), findsOneWidget);
  });

  testWidgets('groups render headers and their rows in group order', (
    tester,
  ) async {
    await _showGrid(tester, order: [0, 3, 1, 2], groups: groups);

    expect(_group(0), findsOneWidget);
    expect(_group(1), findsOneWidget);
    expect(_group(2), findsOneWidget);
    expect(
      find.descendant(of: _group(0), matching: find.text('Engineer · 2')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _group(1), matching: find.text('Designer · 1')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _group(2), matching: find.text('No value · 1')),
      findsOneWidget,
    );

    final ordered = [
      find.byKey(const Key('grid-header-Name')),
      _group(0),
      _cell(0, 0),
      _cell(3, 0),
      _group(1),
      _cell(1, 0),
      _group(2),
      _cell(2, 0),
    ];
    for (var index = 0; index < ordered.length - 1; index++) {
      expect(
        tester.getTopLeft(ordered[index]).dy,
        lessThan(tester.getTopLeft(ordered[index + 1]).dy),
      );
    }
  });

  testWidgets('group headers have data row height', (tester) async {
    await _showGrid(tester, groups: groups);

    expect(
      tester.getTopLeft(_cell(0, 0)).dy - tester.getTopLeft(_group(0)).dy,
      closeTo(
        tester.getTopLeft(_cell(3, 0)).dy - tester.getTopLeft(_cell(0, 0)).dy,
        0.01,
      ),
    );
  });

  testWidgets('data taps use row index and group headers are inert', (
    tester,
  ) async {
    final taps = <(int, int)>[];
    await _showGrid(
      tester,
      order: [0, 3, 1, 2],
      groups: groups,
      onCellTap: (row, column) => taps.add((row, column)),
    );

    await tester.tap(_cell(3, 0));
    expect(taps, [(3, 0)]);
    await tester.tap(_group(0));
    expect(taps, [(3, 0)]);
  });

  testWidgets('a row in multiple groups appears more than once', (
    tester,
  ) async {
    await _showGrid(
      tester,
      groups: const [
        RowGroup('A', [0, 1]),
        RowGroup('B', [1]),
      ],
    );

    expect(_cell(1, 0), findsNWidgets(2));
  });

  // W56.L11: a record shown in two groups edits that one record from either
  // copy, and the in-place editor anchors at the copy that was clicked.
  testWidgets(
    'the second copy of a row edits the same record at its own place',
    (tester) async {
      final taps = <(int, int)>[];
      final clicks = <(int, int, Rect)>[];
      await _showGrid(
        tester,
        groups: const [
          RowGroup('A', [0, 1]),
          RowGroup('B', [1, 2]),
        ],
        onCellTap: (row, column) => taps.add((row, column)),
        onCellClick: (row, column, rect) => clicks.add((row, column, rect)),
      );
      final copies = _cell(1, 1);
      expect(copies, findsNWidgets(2));
      final second = copies.at(1);
      expect(
        tester.getTopLeft(second).dy,
        greaterThan(tester.getTopLeft(copies.at(0)).dy),
      );

      await tester.tap(second, kind: PointerDeviceKind.mouse);
      expect(clicks.single.$1, 1);
      expect(clicks.single.$2, 1);
      expect(clicks.single.$3.top, closeTo(tester.getTopLeft(second).dy, 0.01));

      await tester.tap(second);
      expect(taps, [(1, 1)]);
    },
  );

  testWidgets('empty groups do not render headers', (tester) async {
    await _showGrid(
      tester,
      groups: const [
        RowGroup('A', [0]),
        RowGroup('Empty', []),
      ],
    );

    expect(_group(0), findsOneWidget);
    expect(_group(1), findsNothing);
  });
}
