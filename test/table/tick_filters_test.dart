// The drop-downs of ticks above a list: one for each chip field.
import 'package:anthorum_core/table.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/table/list_shell.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/load_only_source.dart';
import '../support/tick_filter.dart';

class _Source extends LoadOnlySource {
  List<List<String>> rows = [
    ['Ana', 'Engineer', 'Lisbon'],
    ['Bo', 'Designer', 'Porto'],
    ['Cal', 'Advisor', 'Lisbon'],
    ['Dee', 'Designer', 'Lisbon'],
  ];

  @override
  Future<TableData> load() async => TableData(
    title: 'People',
    columns: const [
      TableColumn('Name', ColumnType.text),
      TableColumn('Role', ColumnType.select, label: 'Job'),
      TableColumn('City', ColumnType.select),
    ],
    rows: rows,
  );
}

const _clear = Key('list-clear');

void main() {
  late _Source source;
  late DatabaseController controller;

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(800, 1200),
    List<String> fields = const ['Role', 'City'],
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    source = _Source();
    controller = DatabaseController(source, chipFields: fields);
    addTearDown(controller.dispose);
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DatabaseScreen(
            controller: controller,
            title: 'People',
            icon: Icons.people,
            list: ListShell(
              home: const DatabaseView(id: 'all', name: 'All'),
              openRow: (_) {},
              empty: (_) => const Text('None'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  List<String> shown() => [for (final i in controller.rows) source.rows[i][0]];

  testWidgets('a ticked value stays when six others become more common', (
    tester,
  ) async {
    await pump(tester);
    controller.setTicks('City', {'Porto'});
    source.rows = [
      ...source.rows,
      for (final city in ['A', 'B', 'C', 'D', 'E', 'F'])
        for (final name in ['x', 'y']) ['$city$name', 'Advisor', city],
    ];
    await controller.load();
    await tester.pumpAndSettle();
    expect(controller.ticks['City'], {'Porto'});
    expect(shown(), ['Bo']);
    // It is still offered, so it can be unticked.
    expect(controller.quickFilters.map((f) => f.id), contains('City=Porto'));
  });

  testWidgets('two values of one field keep the rows with either', (
    tester,
  ) async {
    await pump(tester);
    await toggleTick(tester, 'Role', 'Engineer');
    expect(shown(), ['Ana']);
    await toggleTick(tester, 'Role', 'Designer');
    expect(shown(), ['Ana', 'Bo', 'Dee']);
    expect(find.text('Cal'), findsNothing);
  });

  testWidgets('ticks in two fields keep the rows that match both', (
    tester,
  ) async {
    await pump(tester);
    await toggleTick(tester, 'Role', 'Designer');
    await toggleTick(tester, 'City', 'Lisbon');
    expect(shown(), ['Dee']);
    expect(find.text('Bo'), findsNothing);
    expect(find.text('Ana'), findsNothing);
  });

  testWidgets('Clear brings all rows back and ticks need no other button', (
    tester,
  ) async {
    await pump(tester);
    await toggleTick(tester, 'Role', 'Engineer');
    // Three drop-downs and the controls fit a phone only without it.
    expect(find.byKey(_clear), findsNothing);
    await clearTicks(tester, 'Role');
    expect(shown(), ['Ana', 'Bo', 'Cal', 'Dee']);
    expect(controller.ticks, isEmpty);
  });

  testWidgets('Clear filters takes a filter of the view and the ticks away, '
      'and keeps the grouping', (tester) async {
    await pump(tester);
    controller.setView(
      const DatabaseView(id: 'all', name: 'All', group: 'City'),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(_clear), findsNothing);
    controller.setView(
      const DatabaseView(
        id: 'all',
        name: 'All',
        group: 'City',
        filter: FilterCondition('City', FilterOp.anyOf, ['Porto']),
      ),
    );
    await tester.pumpAndSettle();
    await toggleTick(tester, 'Role', 'Designer');
    expect(shown(), ['Bo']);
    await tester.tap(find.byKey(_clear));
    await tester.pumpAndSettle();
    expect(shown(), hasLength(4));
    expect(controller.ticks, isEmpty);
    expect(find.byKey(_clear), findsNothing);
  });

  testWidgets('three ticked drop-downs fit a phone, also with large text, '
      'and nothing scrolls sideways', (tester) async {
    await pump(
      tester,
      size: const Size(360, 720),
      fields: const ['Role', 'City', 'Name'],
      textScale: 1.3,
    );
    controller
      ..setTicks('Role', {'Engineer', 'Designer', 'Advisor'})
      ..setTicks('City', {'Lisbon'})
      ..setTicks('Name', {'Ana', 'Bo', 'Cal', 'Dee'});
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final row = find.byKey(const Key('list-chips'));
    expect(
      find.descendant(of: row, matching: find.byType(Scrollable)),
      findsNothing,
    );
    final end = tester.getTopLeft(find.byKey(const Key('list-layout'))).dx;
    for (final field in ['Role', 'City', 'Name']) {
      final box = tester.getRect(tickChip(field));
      expect(box.left, greaterThanOrEqualTo(0), reason: field);
      expect(box.right, lessThanOrEqualTo(end), reason: field);
      expect(box.width, greaterThan(48), reason: '$field is still readable');
    }
  });

  testWidgets('a ticked value whose last row is gone is unticked', (
    tester,
  ) async {
    await pump(tester);
    await toggleTick(tester, 'Role', 'Engineer');
    await toggleTick(tester, 'Role', 'Designer');
    source.rows = source.rows.sublist(1);
    await controller.load();
    await tester.pumpAndSettle();
    expect(controller.ticks, {
      'Role': {'Designer'},
    });
    expect(shown(), ['Bo', 'Dee']);
    expect(await tickCounts(tester, 'Role'), {'Advisor': 1, 'Designer': 2});
  });

  testWidgets('a ticked value stays ticked when six others are commoner', (
    tester,
  ) async {
    await pump(tester);
    await toggleTick(tester, 'Role', 'Engineer');
    source.rows = [
      ['Ana', 'Engineer', 'Lisbon'],
      for (var i = 0; i < 14; i++) ['P$i', 'Role ${i % 7}', 'Porto'],
    ];
    await controller.load();
    await tester.pumpAndSettle();
    expect(shown(), ['Ana']);
    final items = await tickItems(tester, 'Role');
    expect(items, hasLength(7));
    expect(items.last, (value: 'Engineer', count: 1, ticked: true));
  });

  testWidgets('the drop-down keeps its name and says how many are ticked', (
    tester,
  ) async {
    await pump(tester);
    expect(tickLabel(tester, 'Role'), 'Job');
    await toggleTick(tester, 'Role', 'Engineer');
    expect(tickLabel(tester, 'Role'), 'Job · 1');
    await toggleTick(tester, 'Role', 'Designer');
    expect(tickLabel(tester, 'Role'), 'Job · 2');
    expect(tickLabel(tester, 'City'), 'City');
  });
}
