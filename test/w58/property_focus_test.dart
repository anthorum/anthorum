// W58.L1: with one field of the record sheet being edited, tapping "+ add" of
// another field moves the keyboard focus there (autofocus alone does not when
// another field already has the focus).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/ds/record_properties.dart';
import 'package:anthorum_core/table.dart';

void main() {
  testWidgets('a second "+ add" takes the focus and keeps the first value', (
    tester,
  ) async {
    final values = ['', '', ''];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => RecordProperties(
              columns: const [
                TableColumn('Item', ColumnType.text),
                TableColumn('Place', ColumnType.text),
                TableColumn('Count', ColumnType.text),
              ],
              values: values,
              includeFirst: true,
              onChanged: (i, text) => setState(() => values[i] = text),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('property-add')).first);
    await tester.pumpAndSettle();
    tester.testTextInput.enterText('Rope');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('property-add')).last);
    await tester.pumpAndSettle();
    tester.testTextInput.enterText('3');
    await tester.pumpAndSettle();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(values, ['Rope', '', '3']);
  });
}
