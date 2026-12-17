import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/table_grid.dart';
import 'package:anthorum/widgets/ds/ds.dart';
import 'package:anthorum_core/table.dart';

// W64.57: on a phone the pinned first column (long site names) took most of
// the screen and hid the other columns; it keeps at most 40 % now.
void main() {
  testWidgets('pinned first column keeps at most 40 % of a phone screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const data = TableData(
      title: 'Logins',
      columns: [
        TableColumn('name', ColumnType.text),
        TableColumn('username', ColumnType.text),
      ],
      rows: [
        ['accounts.example-very-long-host-name.com', 'someone'],
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: const Scaffold(
          body: TableGrid(data: data, order: [0]),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final second = tester.getTopLeft(find.text('someone'));
    expect(second.dx, lessThanOrEqualTo(360 * 0.4 + 24));
  });
}
