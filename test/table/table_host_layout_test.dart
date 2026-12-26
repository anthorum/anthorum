import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/table_entry.dart';
import 'package:anthorum_ui/table/table_grid.dart';
import 'package:anthorum_core/table.dart';
import '../support/choose_layout.dart';
import '../support/load_only_source.dart';

class _Source extends LoadOnlySource {
  @override
  Future<TableData> load() async => TableData(
    title: 'People',
    columns: const [TableColumn('Name', ColumnType.text)],
    rows: const [
      <String>['Mara'],
    ],
  );
}

void main() {
  testWidgets('a phone TableHost opens in Table layout', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(home: TableHost(source: _Source(), desktop: false)),
    );
    await tester.pumpAndSettle();

    expect(await chosenLayout(tester), ViewLayout.table);
    expect(find.byType(TableGrid), findsOneWidget);
  });
}
