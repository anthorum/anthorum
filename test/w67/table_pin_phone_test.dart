import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/display_sheet.dart';
import 'package:anthorum/table/table_grid.dart';
import 'package:anthorum/widgets/ds/ds.dart';
import 'package:anthorum_core/table.dart';

const _data = TableData(
  title: 'T',
  columns: [
    TableColumn('name', ColumnType.text),
    TableColumn('role', ColumnType.text),
  ],
  rows: [
    ['a', 'b'],
  ],
);

Future<void> _grid(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: anthorumTheme(Brightness.light),
      home: Scaffold(
        body: TableGrid(data: _data, order: const [0]),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('unset pin option: off below 600 dp, on from 600 dp (W67.C-27)', () {
    const view = DatabaseView(id: 'all', name: 'All');
    expect(effectivePin(view, 360), isFalse);
    expect(effectivePin(view, 599), isFalse);
    expect(effectivePin(view, 600), isTrue);
    expect(effectivePin(view, 1200), isTrue);
  });

  test('a stored pin option wins over the width', () {
    final on = viewWith(
      const DatabaseView(id: 'all', name: 'All'),
      pinned: true,
    );
    final off = viewWith(
      const DatabaseView(id: 'all', name: 'All'),
      pinned: false,
    );
    expect(effectivePin(on, 360), isTrue);
    expect(effectivePin(off, 1200), isFalse);
  });

  testWidgets('a pinned grid still shows the first column name', (
    tester,
  ) async {
    await _grid(tester);
    final corner = find.byKey(const Key('grid-header-name'));
    expect(
      find.descendant(of: corner, matching: find.text('name')),
      findsOneWidget,
    );
    expect(find.text('role'), findsOneWidget);
  });
}
