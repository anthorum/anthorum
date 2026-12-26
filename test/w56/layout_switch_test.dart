import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/table/database_view_store.dart';
import 'package:anthorum_ui/table/display_sheet.dart';
import 'package:anthorum_ui/table/table_grid.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/table.dart';
import '../support/choose_layout.dart';

class _Source implements TableSource {
  @override
  Future<TableData> load() async => const TableData(
    title: 'People',
    columns: [
      TableColumn('Name', ColumnType.text),
      TableColumn(
        'Role',
        ColumnType.select,
        options: ['Engineer', 'Designer', 'Advisor'],
      ),
      TableColumn('Note', ColumnType.text),
    ],
    rows: [
      ['Ana', 'Engineer', 'n1'],
      ['Bo', 'Designer', 'n2'],
      ['Cal', '', 'n3'],
    ],
  );
  @override
  Future<SaveResult> save(TableChanges changes) async => SaveResult.saved;
  @override
  Future<String?> saveCopy(TableChanges changes) async => null;
  @override
  TableSettings get settings => const TableSettings();
  @override
  Future<void> saveSettings(TableSettings settings) async {}
}

// Real file I/O never completes under the test's fake clock.
class _MemStorage extends Fake implements VaultStorage {
  final files = <String, String>{};
  @override
  Future<bool> exists(String path) async => files.containsKey(path);
  @override
  Future<String> readText(String path) async => files[path]!;
  @override
  Future<void> createDirectory(String path) async {}
  @override
  Future<void> writeText(String path, String value) async =>
      files[path] = value;
}

Future<DatabaseController> _controller() async {
  final controller = DatabaseController(_Source());
  await controller.load();
  addTearDown(controller.dispose);
  return controller;
}

Future<void> _pump(
  WidgetTester tester,
  DatabaseController controller, {
  ViewLayout? layout,
  DatabaseViewStore? store,
  ValueChanged<DatabaseView>? onViewChanged,
  Size size = const Size(800, 2000),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DatabaseScreen(
          controller: controller,
          title: 'People',
          icon: Icons.people,
          initialLayout: layout,
          store: store,
          onViewChanged: onViewChanged,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

DatabaseView _grouped(DatabaseController c) => viewWith(c.view, group: 'Role');

Future<void> _tapText(WidgetTester tester, String text) async {
  await tester.tap(find.text(text).last);
  await tester.pumpAndSettle();
}

Future<void> _openDisplay(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('database-more')));
  await tester.pumpAndSettle();
  await _tapText(tester, 'Display…');
}

Future<void> _closeSheet(WidgetTester tester) async {
  Navigator.of(tester.element(find.byType(BottomSheet))).pop();
  await tester.pumpAndSettle();
}

Finder _inSheet(String text) =>
    find.descendant(of: find.byType(AppSheet), matching: find.text(text));

void main() {
  testWidgets('the switch has Cards, Table, Board in this order', (
    tester,
  ) async {
    await _pump(tester, await _controller());
    expect(find.byType(SegmentedButton<ViewLayout>), findsNothing);
    await openDisplayByIcon(tester);
    final x = [
      for (final t in ['Cards', 'Table', 'Board'])
        tester.getCenter(_inSheet(t)).dx,
    ];
    expect(x[0], lessThan(x[1]));
    expect(x[1], lessThan(x[2]));
    expect(find.byType(SegmentedButton<ViewLayout>), findsOneWidget);
  });

  testWidgets('Board shows the board and no grid', (tester) async {
    await _pump(tester, await _controller(), layout: ViewLayout.table);
    expect(find.byType(TableGrid), findsOneWidget);
    await chooseLayout(tester, 'Board');
    expect(find.byKey(const Key('database-board')), findsOneWidget);
    expect(find.byType(TableGrid), findsNothing);
  });

  testWidgets('a grouped board has a column per option, No value last', (
    tester,
  ) async {
    final controller = await _controller();
    controller.setView(_grouped(controller));
    await _pump(
      tester,
      controller,
      layout: ViewLayout.board,
      // Wide enough for all four columns.
      size: const Size(1400, 2000),
    );
    final keys = ['Engineer', 'Designer', 'Advisor', ''];
    for (final k in keys) {
      expect(find.byKey(Key('board-column-$k')), findsOneWidget);
    }
    final x = [
      for (final k in keys)
        tester.getTopLeft(find.byKey(Key('board-column-$k'))).dx,
    ];
    expect(x, [...x]..sort());
    expect(
      find.descendant(
        of: find.byKey(const Key('board-count-Advisor')),
        matching: find.text('0'),
      ),
      findsOneWidget,
    );
    expect(find.text('No value'), findsOneWidget);
  });

  testWidgets('without a group field Group by opens the field list', (
    tester,
  ) async {
    final controller = await _controller();
    await _pump(tester, controller, layout: ViewLayout.board);
    expect(find.text('Choose a field to group by'), findsOneWidget);
    expect(find.byKey(const Key('board-column-Engineer')), findsNothing);
    await _tapText(tester, 'Group by…');
    // The same sheet as the Display sheet's "Group by" row.
    expect(_inSheet('None'), findsOneWidget);
    expect(_inSheet('Role'), findsOneWidget);
    await _tapText(tester, 'Role');
    expect(controller.view.group, 'Role');
    expect(find.byKey(const Key('board-column-Engineer')), findsOneWidget);
    expect(find.byKey(const Key('board-column-Advisor')), findsOneWidget);
  });

  testWidgets('initialLayout board opens the Board', (tester) async {
    await _pump(tester, await _controller(), layout: ViewLayout.board);
    expect(find.byKey(const Key('database-board')), findsOneWidget);
  });

  testWidgets('choosing a saved board view switches to the Board', (
    tester,
  ) async {
    final storage = _MemStorage();
    await storage.createDirectory('_system/databases');
    await storage.writeText(
      DatabaseViewStore.pathFor('people'),
      '{"schema":1,"views":[{"id":"all","name":"All"},'
      '{"id":"b","name":"By role","layout":"board","group":"Role"}]}',
    );
    final store = DatabaseViewStore(storage, 'people');
    await store.load();
    await _pump(tester, await _controller(), store: store);
    expect(find.byKey(const Key('database-board')), findsNothing);
    await tester.tap(find.byKey(const Key('database-chip-b')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('database-board')), findsOneWidget);
    expect(find.byKey(const Key('board-column-Engineer')), findsOneWidget);
    await tester.tap(find.byKey(const Key('database-chip-all')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('database-board')), findsNothing);
  });

  testWidgets('the Display sheet has the three segments and switches', (
    tester,
  ) async {
    await _pump(tester, await _controller());
    await _openDisplay(tester);
    for (final t in ['Cards', 'Table', 'Board']) {
      expect(_inSheet(t), findsOneWidget);
    }
    await tester.tap(_inSheet('Board'));
    await tester.pumpAndSettle();
    await _closeSheet(tester);
    expect(find.byKey(const Key('database-board')), findsOneWidget);
  });

  testWidgets('Save as view on the Board saves layout board', (tester) async {
    final storage = _MemStorage();
    final store = DatabaseViewStore(storage, 'people');
    await store.load();
    final controller = await _controller();
    await _pump(tester, controller, layout: ViewLayout.board, store: store);
    await _openDisplay(tester);
    await _tapText(tester, 'Save as view');
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Boardy',
    );
    await _tapText(tester, 'Save');
    expect(controller.view.layout, ViewLayout.board);
    expect(store.views.views.last.layout, ViewLayout.board);
  });

  testWidgets('onViewChanged from the Display sheet keeps the Board', (
    tester,
  ) async {
    final changed = <DatabaseView>[];
    final controller = await _controller();
    await _pump(
      tester,
      controller,
      layout: ViewLayout.board,
      onViewChanged: changed.add,
    );
    await _openDisplay(tester);
    await _tapText(tester, 'Group by: None');
    await _tapText(tester, 'Role');
    await _closeSheet(tester);
    expect(changed, isNotEmpty);
    expect(changed.last.layout, ViewLayout.board);
    expect(changed.last.group, 'Role');
  });

  testWidgets('a tap on a board card opens the record', (tester) async {
    final controller = await _controller();
    controller.setView(_grouped(controller));
    await _pump(tester, controller, layout: ViewLayout.board);
    await tester.tap(find.byKey(const Key('board-card-Engineer-0')));
    await tester.pumpAndSettle();
    expect(find.byType(AppSheet), findsOneWidget);
    expect(_inSheet('Ana'), findsWidgets);
  });

  testWidgets('three segments fit at 360 wide', (tester) async {
    await _pump(
      tester,
      await _controller(),
      layout: ViewLayout.board,
      size: const Size(360, 800),
    );
    await openDisplayByIcon(tester);
    expect(tester.takeException(), isNull);
    expect(_inSheet('Board'), findsOneWidget);
  });
}
