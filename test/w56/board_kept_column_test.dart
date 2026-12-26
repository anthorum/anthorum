import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_board.dart';
import 'package:anthorum_core/table.dart';

const _name = TableColumn('Name', ColumnType.text);
const _org = TableColumn('Organization', ColumnType.entity);
const _data = TableData(
  title: 'People',
  columns: [_name, _org],
  rows: [
    ['Ana', 'x'],
    ['Bo', 'y'],
  ],
);

Widget _board(List<RowGroup> groups, {String field = 'Organization'}) =>
    MaterialApp(
      home: Scaffold(
        body: DatabaseBoard(
          data: _data,
          groups: groups,
          groupField: field,
          fields: const [_name],
          onOpen: (_) {},
        ),
      ),
    );

void main() {
  testWidgets(
    'an emptied column stays with a count of 0 until the group field changes',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _board(const [
          RowGroup('X', [0], key: 'x'),
          RowGroup('Y', [1], key: 'y'),
        ]),
      );
      await tester.pumpWidget(
        _board(const [
          RowGroup('Y', [0, 1], key: 'y'),
        ]),
      );
      expect(find.byKey(const Key('board-column-x')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('board-count-x')),
          matching: find.text('0'),
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(
        _board(const [
          RowGroup('Y', [0, 1], key: 'y'),
        ], field: 'Other'),
      );
      expect(find.byKey(const Key('board-column-x')), findsNothing);
    },
  );
}
