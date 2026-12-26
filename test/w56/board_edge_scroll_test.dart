import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_board.dart';
import 'package:anthorum_core/table.dart';

const _name = TableColumn('Name', ColumnType.text);
const _groupField = TableColumn(
  'Group',
  ColumnType.select,
  options: ['Group 0', 'Group 1', 'Group 2', 'Group 3', 'Group 4', 'Group 5'],
);

final _groups = [
  for (var i = 0; i < 6; i++) RowGroup('Group $i', [if (i == 0) 0], key: 'g$i'),
];

Finder _column(int index) =>
    find.byKey(Key('board-column-g$index'), skipOffstage: false);

Finder _card() => find.byKey(const Key('board-card-g0-0'));

/// Where the first column starts, also when it is far out of view and not
/// laid out any more.
double _firstColumnX(WidgetTester tester) => -tester
    .widget<ListView>(find.byKey(const Key('database-board')))
    .controller!
    .offset;

Future<void> _pumpBoard(
  WidgetTester tester, {
  List<(int, String)>? moves,
}) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final recordedMoves = moves ?? <(int, String)>[];
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DatabaseBoard(
          data: const TableData(
            title: 'Board',
            columns: [_name, _groupField],
            rows: [
              ['Card', 'Group 0'],
            ],
          ),
          groups: _groups,
          fields: const [_name, _groupField],
          onOpen: (_) {},
          canMove: (_) => true,
          onMove: (row, _, to) => recordedMoves.add((row, to.key)),
        ),
      ),
    ),
  );
}

Future<TestGesture> _startDrag(WidgetTester tester) async {
  final gesture = await tester.startGesture(
    tester.getCenter(_card()),
    kind: PointerDeviceKind.touch,
  );
  await tester.pump(const Duration(milliseconds: 600));
  return gesture;
}

void main() {
  testWidgets('held at the right edge scrolls to the last column', (
    tester,
  ) async {
    await _pumpBoard(tester);
    final gesture = await _startDrag(tester);
    await gesture.moveTo(const Offset(390, 400));
    await tester.pump();
    final startX = _firstColumnX(tester);

    await tester.pump(const Duration(seconds: 1));
    expect(_firstColumnX(tester), lessThan(startX));
    await tester.pump(const Duration(seconds: 8));
    expect(tester.getTopLeft(_column(5)).dx, lessThan(400));
    await gesture.up();
    await tester.pump();
  });

  testWidgets('moving back to the middle stops edge scrolling', (tester) async {
    await _pumpBoard(tester);
    final gesture = await _startDrag(tester);
    await gesture.moveTo(const Offset(390, 400));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await gesture.moveTo(const Offset(200, 400));
    await tester.pump();
    final stoppedX = _firstColumnX(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(_firstColumnX(tester), stoppedX);
    await gesture.up();
    await tester.pump();
  });

  testWidgets('held at the left edge scrolls back', (tester) async {
    await _pumpBoard(tester);
    final gesture = await _startDrag(tester);
    await gesture.moveTo(const Offset(390, 400));
    await tester.pump();
    await tester.pump(const Duration(seconds: 8));
    final rightX = _firstColumnX(tester);
    await gesture.moveTo(const Offset(10, 400));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(_firstColumnX(tester), greaterThan(rightX));
    await gesture.up();
    await tester.pump();
  });

  testWidgets(
    'release stops scrolling and drops on a formerly offscreen column',
    (tester) async {
      final moves = <(int, String)>[];
      await _pumpBoard(tester, moves: moves);
      final gesture = await _startDrag(tester);
      await gesture.moveTo(const Offset(390, 400));
      await tester.pump();
      await tester.pump(const Duration(seconds: 8));
      final last = _column(5);
      expect(tester.getTopLeft(last).dx, lessThan(400));
      await gesture.moveTo(tester.getCenter(last));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      expect(moves, [(0, 'g5')]);
      final releasedX = _firstColumnX(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(_firstColumnX(tester), releasedX);
    },
  );

  testWidgets('an idle pointer near an edge does not scroll', (tester) async {
    await _pumpBoard(tester);
    final startX = _firstColumnX(tester);
    final gesture = await tester.startGesture(
      const Offset(390, 400),
      kind: PointerDeviceKind.touch,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(_firstColumnX(tester), startX);
    await gesture.up();
    await tester.pump();
  });

  testWidgets('removing the board while held at the edge leaves no timer', (
    tester,
  ) async {
    await _pumpBoard(tester);
    final gesture = await _startDrag(tester);
    await gesture.moveTo(const Offset(390, 400));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await gesture.up();
    await tester.pump(const Duration(seconds: 2));
  });
}
