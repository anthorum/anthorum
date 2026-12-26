import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/table/database_view_store.dart';
import 'package:anthorum/table/table_entry.dart';
import 'package:anthorum_ui/table/table_grid.dart';
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/table.dart';

class _Source implements TableSource {
  _Source({this.fixed = true});
  final bool fixed;
  final settingsSaved = <TableSettings>[];

  @override
  Future<TableData> load() async => TableData(
    title: 'People',
    columns: const [
      TableColumn('Name', ColumnType.text),
      TableColumn('Email', ColumnType.email),
    ],
    rows: [
      ['Mara', 'mara@x.org'],
      ['Teo', 'teo@x.org'],
    ],
    fixedColumns: fixed,
  );
  @override
  Future<SaveResult> save(TableChanges changes) async => SaveResult.saved;
  @override
  Future<String?> saveCopy(TableChanges changes) async => null;
  @override
  TableSettings get settings => const TableSettings();
  @override
  Future<void> saveSettings(TableSettings settings) async =>
      settingsSaved.add(settings);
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

Future<DatabaseController> _controller(_Source source) async {
  final controller = DatabaseController(source);
  await controller.load();
  addTearDown(controller.dispose);
  return controller;
}

Future<void> _pump(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: screen)));
  await tester.pumpAndSettle();
}

Future<void> _openDisplay(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('database-more')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Display…'));
  await tester.pumpAndSettle();
}

int _lines(WidgetTester tester) =>
    tester.widget<TableGrid>(find.byType(TableGrid)).rowLines;

Future<DatabaseViewStore> _store(Object? rowLines) async {
  final storage = _MemStorage();
  storage.files[DatabaseViewStore.pathFor('people')] = jsonEncode({
    'schema': 1,
    'views': [
      {'id': 'all', 'name': 'All'},
      {'id': 'v', 'name': 'V', 'layout': 'table', 'rowLines': rowLines},
    ],
  });
  final store = DatabaseViewStore(storage, 'people');
  await store.load();
  return store;
}

void main() {
  Widget screen(
    DatabaseController c, {
    DatabaseViewStore? store,
    bool table = true,
  }) => DatabaseScreen(
    controller: c,
    title: 'People',
    icon: Icons.people,
    store: store,
    initialLayout: table ? ViewLayout.table : ViewLayout.cards,
  );

  testWidgets('the sheet shows the choice in Table', (tester) async {
    final c = await _controller(_Source());
    await _pump(tester, screen(c));
    await _openDisplay(tester);
    final control = tester.widget<SegmentedButton<int>>(
      find.byKey(const Key('display-row-lines')),
    );
    expect(control.selected, {1});
    expect(find.text('1 line'), findsOneWidget);
    expect(find.text('3 lines'), findsOneWidget);
  });

  testWidgets('the sheet has no row height in Cards', (tester) async {
    final cards = await _controller(_Source());
    await _pump(tester, screen(cards, table: false));
    await _openDisplay(tester);
    expect(find.byKey(const Key('display-row-lines')), findsNothing);
  });

  testWidgets('picking 2 lines reaches the grid and a saved view', (
    tester,
  ) async {
    final c = await _controller(_Source());
    final storage = _MemStorage();
    final store = DatabaseViewStore(storage, 'people');
    await store.load();
    await _pump(tester, screen(c, store: store));
    await _openDisplay(tester);
    await tester.tap(find.text('2 lines'));
    await tester.pumpAndSettle();
    expect(_lines(tester), 2);
    await tester.tap(find.text('Save as view'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final saved =
        jsonDecode(storage.files[DatabaseViewStore.pathFor('people')]!) as Map;
    expect((saved['views'] as List).last['rowLines'], 2);
  });

  for (final (stored, expected) in [(3, 3), (7, 1), ('x', 1)]) {
    testWidgets('a view with rowLines $stored opens with $expected', (
      tester,
    ) async {
      final c = await _controller(_Source());
      await _pump(tester, screen(c, store: await _store(stored)));
      expect(_lines(tester), 1);
      await tester.tap(find.byKey(const Key('database-chip-v')));
      await tester.pumpAndSettle();
      expect(_lines(tester), expected);
    });
  }

  testWidgets('a file table keeps the choice for the screen, not the file', (
    tester,
  ) async {
    final source = _Source(fixed: false);
    await _pump(tester, TableHost(source: source, desktop: true));
    expect(_lines(tester), 1);
    await _openDisplay(tester);
    await tester.tap(find.text('3 lines'));
    await tester.pumpAndSettle();
    expect(_lines(tester), 3);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(source.settingsSaved, isEmpty);
  });
}
