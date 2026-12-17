import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/database_board.dart';
import 'package:anthorum/widgets/ds/record_card.dart';
import 'package:anthorum_core/table.dart';

const _title = TableColumn('title', ColumnType.text);
const _status = TableColumn('status', ColumnType.text);
const _owner = TableColumn('owner', ColumnType.text);
const _data = TableData(
  title: 'Tasks',
  columns: [_title, _status, _owner],
  rows: [
    ['First task', 'Ready', 'Ada'],
    ['Second task', 'Doing', 'Lin'],
  ],
);

void main() {
  Future<void> pumpBoard(
    WidgetTester tester, {
    TableData data = _data,
    required List<RowGroup>? groups,
    List<TableColumn> fields = const [_owner, _status],
    ValueChanged<int>? onOpen,
    VoidCallback? onChooseGroup,
  }) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DatabaseBoard(
            data: data,
            groups: groups,
            fields: fields,
            onOpen: onOpen ?? (_) {},
            onChooseGroup: onChooseGroup,
          ),
        ),
      ),
    );
  }

  testWidgets('columns follow group order, show headings, counts and width', (
    tester,
  ) async {
    await pumpBoard(
      tester,
      groups: const [
        RowGroup('Active', [0, 1], key: 'doing'),
        RowGroup('', [], key: 'empty'),
      ],
    );

    expect(find.byKey(const Key('database-board')), findsOneWidget);
    final first = find.byKey(const Key('board-column-doing'));
    final second = find.byKey(const Key('board-column-empty'));
    expect(first, findsOneWidget);
    expect(second, findsOneWidget);
    expect(tester.getTopLeft(first).dx, lessThan(tester.getTopLeft(second).dx));
    expect(tester.getSize(first).width, 260);
    expect(tester.getSize(second).width, 260);
    expect(
      find.descendant(of: first, matching: find.text('Active')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: second, matching: find.text('No value')),
      findsOneWidget,
    );
    final count = find.byKey(const Key('board-count-doing'));
    final emptyCount = find.byKey(const Key('board-count-empty'));
    expect(
      find.descendant(of: count, matching: find.text('2'), matchRoot: true),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: emptyCount,
        matching: find.text('0'),
        matchRoot: true,
      ),
      findsOneWidget,
    );
  });

  testWidgets('cards show their row and selected fields in every group', (
    tester,
  ) async {
    await pumpBoard(
      tester,
      groups: const [
        RowGroup('One', [0, 1], key: 'one'),
        RowGroup('Two', [0], key: 'two'),
      ],
    );
    for (final key in ['board-card-one-0', 'board-card-two-0']) {
      final card = tester.widget<RecordCard>(find.byKey(Key(key)));
      expect(card.title, 'First task');
      expect(card.fields.map((field) => field.column.name), [
        'owner',
        'status',
      ]);
      expect(card.fields.map((field) => field.value), ['Ada', 'Ready']);
    }
    final second = tester.widget<RecordCard>(
      find.byKey(const Key('board-card-one-1')),
    );
    expect(second.title, 'Second task');
    expect(second.fields.map((field) => field.value), ['Lin', 'Doing']);
  });

  testWidgets('tapping a card opens its row', (tester) async {
    int? opened;
    await pumpBoard(
      tester,
      groups: const [
        RowGroup('One', [0, 1], key: 'one'),
      ],
      onOpen: (row) => opened = row,
    );
    await tester.tap(find.byKey(const Key('board-card-one-1')));
    expect(opened, 1);
  });

  testWidgets('board scrolls horizontally to the last group', (tester) async {
    await pumpBoard(
      tester,
      groups: [for (var i = 0; i < 6; i++) RowGroup('Group $i', [], key: '$i')],
    );
    final lastHeading = find.text('Group 5');
    expect(lastHeading.hitTestable(), findsNothing);
    await tester.drag(
      find.byKey(const Key('database-board')),
      const Offset(-1600, 0),
    );
    await tester.pumpAndSettle();
    expect(lastHeading.hitTestable(), findsOneWidget);
  });

  testWidgets('large groups build fewer than 60 cards', (tester) async {
    final data = TableData(
      title: 'Tasks',
      columns: const [_title],
      rows: [
        for (var i = 0; i < 500; i++) ['Task $i'],
      ],
    );
    await pumpBoard(
      tester,
      data: data,
      groups: [
        RowGroup('All', [for (var i = 0; i < 500; i++) i]),
      ],
      fields: const [],
    );
    expect(find.byType(RecordCard), findsWidgets);
    expect(
      tester.widgetList<RecordCard>(find.byType(RecordCard)).length,
      lessThan(60),
    );
  });

  testWidgets('no group offers a group field choice', (tester) async {
    var choices = 0;
    await pumpBoard(tester, groups: null, onChooseGroup: () => choices++);
    expect(find.byKey(const Key('database-board')), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith('board-column-'),
      ),
      findsNothing,
    );
    expect(find.text('Choose a field to group by'), findsOneWidget);
    await tester.tap(find.text('Group by…'));
    expect(choices, 1);
  });

  testWidgets('empty board group button is tonal and calls its callback', (
    tester,
  ) async {
    var choices = 0;
    await pumpBoard(tester, groups: null, onChooseGroup: () => choices++);

    final button = find.widgetWithText(FilledButton, 'Group by…');
    expect(button, findsOneWidget);
    expect(find.text('Group by'), findsNothing);
    final theme = Theme.of(tester.element(button));
    final material = find.descendant(
      of: button,
      matching: find.byType(Material),
    ).first;
    final color = tester.widget<Material>(material).color;
    expect(color, theme.colorScheme.secondaryContainer);
    expect(color, isNot(theme.colorScheme.primary));

    await tester.tap(button);
    expect(choices, 1);
  });

  testWidgets('no group omits the button without a callback', (tester) async {
    await pumpBoard(tester, groups: null);
    expect(find.text('Choose a field to group by'), findsOneWidget);
    expect(find.text('Group by…'), findsNothing);
  });
}
