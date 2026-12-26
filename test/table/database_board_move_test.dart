import 'package:anthorum_ui/table/database_board.dart';
import 'package:anthorum_core/table.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('a screen reader moves a card without dragging it', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    String? moved;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DatabaseBoard(
            data: const TableData(
              title: 'Books',
              columns: [TableColumn('Title', ColumnType.text)],
              rows: [
                ['Dune'],
              ],
            ),
            groups: const [
              RowGroup('To read', [0]),
              RowGroup('Read', []),
            ],
            fields: const [],
            onOpen: (_) {},
            canMove: (_) => true,
            onMove: (row, from, to) => moved = '$row ${from.name} ${to.name}',
          ),
        ),
      ),
    );
    const action = CustomSemanticsAction(label: 'Move to Read');
    final card = find.semantics.byPredicate(
      (node) =>
          node.getSemanticsData().customSemanticsActionIds?.contains(
            CustomSemanticsAction.getIdentifier(action),
          ) ??
          false,
    );
    expect(card, findsOne);
    tester.semantics.customAction(card, action);
    expect(moved, '0 To read Read');
    handle.dispose();
  });
}
