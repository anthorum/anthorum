import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/table_grid.dart';
import 'package:anthorum/widgets/ds/ds.dart';
import 'package:anthorum_core/table.dart';

// W56.97: a select value has the same pill colour in the table as in the
// side panel and on cards (tertiary); a link stays neutral.
void main() {
  testWidgets('select and multi-select pills are tertiary, links neutral', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const data = TableData(
      title: 'People',
      columns: [
        TableColumn('Name', ColumnType.text),
        TableColumn('role', ColumnType.select, label: 'Role'),
        TableColumn('tags', ColumnType.multiSelect, label: 'Tags'),
        TableColumn('organization', ColumnType.entity, label: 'Organization'),
      ],
      rows: [
        ['Mara Voss', 'Engineer', 'lab, field', '[[o1|Northwind Labs]]'],
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Scaffold(
          body: TableGrid(data: data, order: const [0]),
        ),
      ),
    );
    await tester.pumpAndSettle();

    PropertyPillTone tone(String label) => tester
        .widget<PropertyPill>(
          find.ancestor(
            of: find.text(label),
            matching: find.byType(PropertyPill),
          ),
        )
        .tone;
    expect(tone('Engineer'), PropertyPillTone.tertiary);
    expect(tone('lab'), PropertyPillTone.tertiary);
    expect(tone('field'), PropertyPillTone.tertiary);
    expect(tone('Northwind Labs'), PropertyPillTone.neutral);
  });
}
