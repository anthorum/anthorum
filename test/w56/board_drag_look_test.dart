import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_board.dart';
import 'package:anthorum_core/table.dart';

const _name = TableColumn('Name', ColumnType.text);
const _role = TableColumn(
  'Role',
  ColumnType.select,
  options: ['Engineer', 'Designer'],
);

const _data = TableData(
  title: 'People',
  columns: [_name, _role],
  rows: [
    ['Ana', 'Engineer'],
    ['Bo', 'Designer'],
    ['Cal', ''],
  ],
);

const _groups = [
  RowGroup('Engineer', [0], key: 'Engineer'),
  RowGroup('Designer', [1], key: 'Designer'),
  RowGroup('', [2], key: ''),
];

Future<void> _pumpBoard(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DatabaseBoard(
          data: _data,
          groups: _groups,
          fields: const [_role],
          onOpen: (_) {},
          canMove: (_) => true,
          onMove: (_, _, _) {},
        ),
      ),
    ),
  );
}

Finder _card(String group, int row) =>
    find.byKey(Key('board-card-$group-$row'));
Finder _column(String group) => find.byKey(Key('board-column-$group'));
Finder _feedback() => find.byKey(const Key('board-drag-feedback'));

Opacity? _nearestOpacity(WidgetTester tester, Finder finder) {
  final element = tester.element(finder);
  Opacity? opacity;
  element.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is Opacity) {
      opacity = widget;
      return false;
    }
    return true;
  });
  return opacity;
}

DecoratedBox _columnDecoration(WidgetTester tester, Finder column) =>
    tester.widget<DecoratedBox>(
      find.descendant(of: column, matching: find.byType(DecoratedBox)).first,
    );

void main() {
  testWidgets('held board card feedback is tilted', (tester) async {
    await _pumpBoard(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(_card('Engineer', 0)),
      kind: PointerDeviceKind.touch,
    );
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(tester.getCenter(_column('Designer')));
    await tester.pump();

    final feedback = _feedback();
    final transform = find.descendant(
      of: feedback,
      matching: find.byType(Transform),
      matchRoot: true,
    );
    expect(transform, findsOneWidget);
    final matrix = tester.widget<Transform>(transform).transform;
    expect(matrix.storage[1], closeTo(-0.03, 0.001));
    expect(matrix.storage[0], greaterThan(0.99));

    await gesture.up();
  });

  testWidgets('held source card stays as a translucent ghost', (tester) async {
    await _pumpBoard(tester);
    final source = _card('Engineer', 0);
    expect(_nearestOpacity(tester, source), isNull);

    final gesture = await tester.startGesture(
      tester.getCenter(source),
      kind: PointerDeviceKind.touch,
    );
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(tester.getCenter(_column('Designer')));
    await tester.pump();

    expect(source, findsOneWidget);
    expect(_nearestOpacity(tester, source)?.opacity, 0.4);
    expect(find.text('Ana'), findsNWidgets(2));
    await gesture.up();
  });

  testWidgets('held board card has zero source and raised feedback elevation', (
    tester,
  ) async {
    await _pumpBoard(tester);
    // The card's Material wraps the keyed RecordCard.
    final sourceMaterial = find
        .ancestor(of: _card('Engineer', 0), matching: find.byType(Material))
        .first;
    expect(tester.widget<Material>(sourceMaterial).elevation, 0);
    final gesture = await tester.startGesture(
      tester.getCenter(_card('Engineer', 0)),
      kind: PointerDeviceKind.touch,
    );
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(tester.getCenter(_column('Designer')));
    await tester.pump();

    final feedbackMaterial = find.descendant(
      of: _feedback(),
      matching: find.byType(Material),
    );
    expect(tester.widget<Material>(feedbackMaterial).elevation, 8);
    await gesture.up();
  });

  testWidgets('target column highlights without inserting a slot', (
    tester,
  ) async {
    await _pumpBoard(tester);
    final targetHeightBefore = tester.getSize(_column('Designer')).height;
    final gesture = await tester.startGesture(
      tester.getCenter(_card('Engineer', 0)),
      kind: PointerDeviceKind.touch,
    );
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(tester.getCenter(_column('Designer')));
    await tester.pump();

    final theme = Theme.of(tester.element(_column('Designer')));
    expect(
      _columnDecoration(tester, _column('Designer')).decoration,
      isA<BoxDecoration>().having(
        (decoration) => decoration.color,
        'color',
        theme.colorScheme.primaryContainer,
      ),
    );
    expect(
      _columnDecoration(tester, _column('Engineer')).decoration,
      isA<BoxDecoration>().having(
        (decoration) => decoration.color,
        'color',
        theme.colorScheme.surfaceContainerHigh,
      ),
    );
    expect(tester.getSize(_column('Designer')).height, targetHeightBefore);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(_feedback(), findsNothing);
    expect(
      _columnDecoration(tester, _column('Designer')).decoration,
      isA<BoxDecoration>().having(
        (decoration) => decoration.color,
        'color',
        theme.colorScheme.surfaceContainerHigh,
      ),
    );
  });
}
