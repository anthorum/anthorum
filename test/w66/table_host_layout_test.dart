import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/table_entry.dart';
import 'package:anthorum/table/table_grid.dart';
import 'package:anthorum_core/table.dart';

class _Source implements TableSource {
  @override
  Future<TableData> load() async => TableData(
    title: 'People',
    columns: const [TableColumn('Name', ColumnType.text)],
    rows: const [<String>['Mara']],
  );

  @override
  Future<SaveResult> save(TableChanges changes) async => SaveResult.saved;

  @override
  Future<String?> saveCopy(TableChanges changes) async => null;

  @override
  TableSettings get settings => const TableSettings();

  @override
  Future<void> saveSettings(TableSettings settings) async {}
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

    final layout = tester.widget<SegmentedButton<ViewLayout>>(
      find.byWidgetPredicate(
        (widget) =>
            widget is SegmentedButton<ViewLayout> &&
            widget.segments.any((segment) => segment.value == ViewLayout.table),
      ),
    );
    expect(layout.selected, {ViewLayout.table});
    expect(find.byType(TableGrid), findsOneWidget);
  });
}
