import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_board.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_core/table.dart';

const _title = TableColumn('title', ColumnType.text);
const _owner = TableColumn('owner', ColumnType.text);
final _data = TableData(
  title: 'Tasks',
  columns: const [_title, _owner],
  rows: [
    for (var i = 0; i < 14; i++) ['Task $i', 'Ada'],
  ],
);

void main() {
  testWidgets('board columns end under their last card and scroll inside', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DatabaseBoard(
            data: _data,
            groups: [
              const RowGroup('Short', [0], key: 'short'),
              RowGroup('Long', [for (var i = 1; i < 14; i++) i], key: 'long'),
              const RowGroup('', [], key: 'empty'),
            ],
            fields: const [_owner],
            onOpen: (_) {},
          ),
        ),
      ),
    );

    final board = find.byKey(const Key('database-board'));
    final short = find.byKey(const Key('board-column-short'));
    final long = find.byKey(const Key('board-column-long'));
    final empty = find.byKey(
      const Key('board-column-empty'),
      skipOffstage: false,
    );
    final shortCard = find.byKey(const Key('board-card-short-0'));
    expect(tester.getSize(board), const Size(400, 800));

    expect(tester.getSize(short).height, lessThan(300));
    expect(
      tester.getBottomLeft(short).dy - tester.getBottomLeft(shortCard).dy,
      lessThanOrEqualTo(kSpace16),
    );
    expect(tester.getSize(empty).height, lessThanOrEqualTo(64));
    expect(tester.getSize(long).height, greaterThan(500));
    expect(tester.getBottomLeft(long).dy, lessThanOrEqualTo(736));

    final longList = find.descendant(of: long, matching: find.byType(ListView));
    // The column's centre is off screen at 400 wide: drag at its visible edge.
    await tester.dragFrom(
      tester.getTopLeft(longList) + const Offset(40, 200),
      const Offset(0, -2000),
    );
    await tester.pumpAndSettle();
    final lastCard = find.byKey(const Key('board-card-long-13'));
    expect(lastCard, findsOneWidget);
    expect(
      tester.getBottomLeft(lastCard).dy,
      lessThanOrEqualTo(tester.getBottomLeft(long).dy),
    );
  });
}
