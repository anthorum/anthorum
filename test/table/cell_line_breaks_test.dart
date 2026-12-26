import 'package:anthorum_ui/ds/property_field.dart';
import 'package:anthorum_ui/table/cell_editor.dart';
import 'package:anthorum_core/table.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Typing in a value with line breaks keeps them, in a record and in the grid.
void main() {
  const column = TableColumn('comment', ColumnType.text, label: 'Comment');

  Future<void> addLetter(WidgetTester tester, Key field) async {
    final text = tester.widget<TextField>(find.byKey(field)).controller!.text;
    await tester.enterText(find.byKey(field), '$text!');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }

  testWidgets('a record field', (tester) async {
    String? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PropertyField(
            column: column,
            value: 'one\ntwo',
            onChanged: (value) => saved = value,
          ),
        ),
      ),
    );
    await tester.tap(find.text('one\ntwo'));
    await tester.pumpAndSettle();
    await addLetter(tester, const Key('property-edit'));
    expect(saved, 'one\ntwo!');
  });

  testWidgets('a grid cell', (tester) async {
    String? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => saved = await editCellInPlace(
              context,
              cell: const Rect.fromLTWH(20, 20, 160, 48),
              column: column,
              value: 'one\ntwo',
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await addLetter(tester, const Key('cell-edit'));
    expect(saved, 'one\ntwo!');
  });
}
