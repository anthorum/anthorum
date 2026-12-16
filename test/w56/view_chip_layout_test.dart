import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/database_controller.dart';
import 'package:anthorum/table/database_screen.dart';
import 'package:anthorum/table/database_view_store.dart';
import 'package:anthorum/table/table_grid.dart';
import 'package:anthorum/widgets/ds/record_card.dart';
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/table.dart';

class _Source implements TableSource {
  @override
  Future<TableData> load() async => const TableData(
    title: 'People',
    columns: [
      TableColumn('Name', ColumnType.text),
      TableColumn('Role', ColumnType.select, options: ['Engineer', 'Designer']),
      TableColumn('Organization', ColumnType.entity),
    ],
    rows: [
      ['Ana', 'Engineer', ''],
      ['Bo', 'Designer', '[[org|Northwind]]'],
      ['Cal', '', ''],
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

class _MemStorage extends Fake implements VaultStorage {
  final files = <String, String>{};
  @override
  Future<bool> exists(String path) async => files.containsKey(path);
  @override
  Future<String> readText(String path) async => files[path]!;
  @override
  Future<void> createDirectory(String path) async {}
  @override
  Future<void> writeText(String path, String value) async => files[path] = value;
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
  ViewLayout layout = ViewLayout.cards,
  DatabaseViewStore? store,
}) async {
  tester.view.physicalSize = const Size(800, 3000);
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
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _chooseLayout(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Future<void> _tapChip(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('All clears a quick filter while keeping Board and all records', (
    tester,
  ) async {
    final controller = await _controller();
    controller.setView(
      const DatabaseView(id: 'all', name: 'All', group: 'Role'),
    );
    await _pump(tester, controller);
    await _chooseLayout(tester, 'Board');
    expect(find.byKey(const Key('database-board')), findsOneWidget);

    await _tapChip(tester, 'quick-chip-Organization');
    expect(controller.quickFilter, isNotNull);
    expect(find.byType(RecordCard), findsNWidgets(2));
    await _tapChip(tester, 'database-chip-all');

    expect(find.byKey(const Key('database-board')), findsOneWidget);
    expect(controller.quickFilter, isNull);
    expect(find.byType(RecordCard), findsNWidgets(3));
  });

  testWidgets('All clears a quick filter while keeping Table', (tester) async {
    final controller = await _controller();
    await _pump(tester, controller);
    await _chooseLayout(tester, 'Table');
    await _tapChip(tester, 'quick-chip-Organization');
    await _tapChip(tester, 'database-chip-all');

    expect(find.byType(TableGrid), findsOneWidget);
    expect(
      tester.widget<SegmentedButton<ViewLayout>>(
        find.byType(SegmentedButton<ViewLayout>),
      ).selected,
      {ViewLayout.table},
    );
    expect(controller.quickFilter, isNull);
  });

  testWidgets('a saved view supplies its layout and All supplies its own', (
    tester,
  ) async {
    final storage = _MemStorage();
    await storage.writeText(
      DatabaseViewStore.pathFor('people'),
      '{"schema":1,"views":[{"id":"all","name":"All"},'
      '{"id":"lab","name":"Lab","layout":"board","group":"Role"}]}',
    );
    final store = DatabaseViewStore(storage, 'people');
    await store.load();
    final controller = await _controller();
    await _pump(tester, controller, store: store);

    await _tapChip(tester, 'database-chip-lab');
    expect(find.byKey(const Key('database-board')), findsOneWidget);
    await _tapChip(tester, 'database-chip-all');
    expect(find.byKey(const Key('database-board')), findsNothing);
    expect(
      tester.widget<SegmentedButton<ViewLayout>>(
        find.byType(SegmentedButton<ViewLayout>),
      ).selected,
      {ViewLayout.cards},
    );
  });

  testWidgets('tapping All without a quick filter keeps Board', (tester) async {
    final controller = await _controller();
    controller.setView(
      const DatabaseView(id: 'all', name: 'All', group: 'Role'),
    );
    await _pump(tester, controller, layout: ViewLayout.board);
    expect(find.byKey(const Key('database-board')), findsOneWidget);
    await _tapChip(tester, 'database-chip-all');
    expect(find.byKey(const Key('database-board')), findsOneWidget);
  });
}
