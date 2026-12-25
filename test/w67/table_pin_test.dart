import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/table_grid.dart';
import 'package:anthorum/widgets/ds/ds.dart';
import 'package:anthorum_core/table.dart';

TableData _data() => TableData(
  title: 'T',
  columns: [for (var c = 0; c < 8; c++) TableColumn('c$c', ColumnType.text)],
  rows: [
    for (var r = 0; r < 40; r++) [for (var c = 0; c < 8; c++) 'v$r-$c'],
  ],
);

Future<void> _show(WidgetTester tester, {required bool pinned}) async {
  tester.view.physicalSize = const Size(360, 400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: anthorumTheme(Brightness.light),
      home: Scaffold(
        body: TableGrid(
          data: _data(),
          order: [for (var r = 0; r < 40; r++) r],
          pinned: pinned,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Offset? _at(WidgetTester tester, String key) {
  final finder = find.byKey(Key(key));
  return tester.any(finder) ? tester.getTopLeft(finder) : null;
}

Future<(Offset?, Offset?)> _scrolled(WidgetTester tester) async {
  await tester.drag(
    find.byKey(const Key('grid-cell-6-2')),
    const Offset(-250, 0),
  );
  await tester.pumpAndSettle();
  await tester.drag(
    find.byKey(const Key('grid-cell-6-3')),
    const Offset(0, -150),
  );
  await tester.pumpAndSettle();
  return (_at(tester, 'grid-header-c3'), _at(tester, 'grid-cell-6-0'));
}

void main() {
  testWidgets('pinned:true keeps header row and first column (W67.C-24)', (
    tester,
  ) async {
    await _show(tester, pinned: true);
    final header = _at(tester, 'grid-header-c3')!;
    final first = _at(tester, 'grid-cell-6-0')!;
    final (headerAfter, firstAfter) = await _scrolled(tester);
    expect(headerAfter, isNotNull);
    expect(headerAfter!.dy, header.dy);
    expect(firstAfter, isNotNull);
    expect(firstAfter!.dx, first.dx);
  });

  testWidgets('pinned:false scrolls both away', (tester) async {
    await _show(tester, pinned: false);
    final header = _at(tester, 'grid-header-c3')!;
    final first = _at(tester, 'grid-cell-6-0')!;
    final (headerAfter, firstAfter) = await _scrolled(tester);
    expect(headerAfter == null || headerAfter.dy < header.dy, isTrue);
    expect(firstAfter == null || firstAfter.dx < first.dx, isTrue);
  });
}
