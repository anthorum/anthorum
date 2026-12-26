import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/display_sheet.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_core/table.dart';

class _Source implements TableSource {
  @override
  Future<TableData> load() async => TableData(
    title: 'People',
    columns: const [TableColumn('Name', ColumnType.text)],
    rows: const [
      <String>['Ana'],
    ],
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

Finder _sheetText(String text) =>
    find.descendant(of: find.byType(AppSheet), matching: find.text(text));

Finder _groupRow() => find.ancestor(
  of: _sheetText('Group by: None'),
  matching: find.byType(ListTile),
);

Finder _groupRowTexts() =>
    find.descendant(of: _groupRow(), matching: find.byType(Text));

Future<void> _openSheet(
  WidgetTester tester,
  DatabaseController controller,
  ViewLayout layout,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDisplaySheet(
              context,
              controller: controller,
              layout: layout,
              onLayout: (_) {},
            ),
            child: const Text('Open display'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open display'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Group row has layout-specific notes', (tester) async {
    final controller = DatabaseController(_Source());
    await controller.load();
    addTearDown(controller.dispose);

    await _openSheet(tester, controller, ViewLayout.table);
    expect(_groupRowTexts(), findsOneWidget);
    expect(_sheetText('Groups show in Cards'), findsNothing);
    expect(_sheetText('Groups show in Cards and Board'), findsNothing);

    await tester.tap(_sheetText('Board'));
    await tester.pumpAndSettle();
    expect(_sheetText("The board's columns"), findsOneWidget);

    await tester.tap(_sheetText('Cards'));
    await tester.pumpAndSettle();
    expect(_groupRowTexts(), findsOneWidget);

    await tester.tap(_sheetText('Board'));
    await tester.pumpAndSettle();
    expect(_sheetText("The board's columns"), findsOneWidget);
    await tester.tap(_sheetText('Table'));
    await tester.pumpAndSettle();
    expect(_sheetText("The board's columns"), findsNothing);
  });
}
