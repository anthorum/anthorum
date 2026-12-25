import 'package:anthorum/widgets/ds/property_field.dart';
import 'package:anthorum_core/table.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// A value that changes elsewhere while its field is open here.
void main() {
  Future<void> show(WidgetTester tester, String value, List<String> written) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PropertyField(
              column: const TableColumn('Place', ColumnType.text),
              value: value,
              onChanged: written.add,
            ),
          ),
        ),
      );

  Future<void> leave(WidgetTester tester) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
  }

  testWidgets('leaving it untouched keeps the newer value', (tester) async {
    final written = <String>[];
    await show(tester, 'Shelf 1', written);
    await tester.tap(find.text('Shelf 1'));
    await tester.pumpAndSettle();
    await show(tester, 'Shelf 2', written);
    expect(find.widgetWithText(TextField, 'Shelf 2'), findsOneWidget);
    await leave(tester);
    expect(written, isEmpty);
    expect(find.text('Shelf 2'), findsOneWidget);
  });

  testWidgets('what the person typed is written', (tester) async {
    final written = <String>[];
    await show(tester, 'Shelf 1', written);
    await tester.tap(find.text('Shelf 1'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Room 9');
    await show(tester, 'Shelf 2', written);
    await leave(tester);
    expect(written, ['Room 9']);
  });
}
