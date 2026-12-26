import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/table/database_view_store.dart';
import 'package:anthorum_ui/ds/record_card.dart';
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/table.dart';

final _now = DateTime.utc(2026, 12, 2);

class _Source implements TableSource {
  @override
  Future<TableData> load() async => TableData(
    title: 'People',
    columns: const [
      TableColumn('Name', ColumnType.text),
      TableColumn('organization', ColumnType.entity, label: 'Organization'),
      TableColumn('Email', ColumnType.email),
    ],
    rows: const [
      ['Ada', '', ''],
      ['Bo', '[[org|Northwind]]', 'bo@example.org'],
      ['Cal', '', 'cal@example.org'],
    ],
    rowModified: [
      _now.subtract(const Duration(days: 1)).millisecondsSinceEpoch,
      null,
      null,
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
  Future<void> writeText(String path, String value) async =>
      files[path] = value;
}

class _CountingStore extends DatabaseViewStore {
  _CountingStore(super.storage, super.name);
  int writes = 0;
  @override
  Future<ViewSaveResult> save(DatabaseViews next) {
    writes++;
    return super.save(next);
  }
}

Future<DatabaseController> _controller() async {
  final controller = DatabaseController(_Source(), clock: () => _now);
  await controller.load();
  addTearDown(controller.dispose);
  return controller;
}

Future<void> _pump(
  WidgetTester tester,
  DatabaseController controller, {
  DatabaseViewStore? store,
}) async {
  tester.view.physicalSize = const Size(800, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DatabaseScreen(
          controller: controller,
          title: 'People',
          icon: Icons.people,
          store: store,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openDisplay(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('database-more')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Display…'));
  await tester.pumpAndSettle();
}

Future<void> _closeSheet(WidgetTester tester) async {
  await tester.tapAt(const Offset(400, 5)); // the sheet's barrier
  await tester.pumpAndSettle();
}

Future<_CountingStore> _store(_MemStorage storage) async {
  final store = _CountingStore(storage, 'people');
  await store.load();
  return store;
}

void main() {
  testWidgets(
    'quick chip visibility is saved and restored from the views file',
    (tester) async {
      final storage = _MemStorage();
      final store = await _store(storage);
      final controller = await _controller();
      await _pump(tester, controller, store: store);

      final recent = find.byKey(const Key('quick-chip-recent'));
      final organization = find.byKey(const Key('quick-chip-organization'));
      final email = find.byKey(const Key('quick-chip-Email'));
      expect(recent, findsOneWidget);
      expect(organization, findsOneWidget);
      expect(email, findsOneWidget);

      final viewsBefore = jsonEncode([
        for (final view in store.views.views) view.toJson(),
      ]);
      await _openDisplay(tester);
      final emailSwitch = find.byKey(const Key('quick-switch-Email'));
      expect(emailSwitch, findsOneWidget);
      await tester.tap(emailSwitch);
      await tester.pumpAndSettle();
      await _closeSheet(tester);

      expect(find.byKey(const Key('quick-chip-Email')), findsNothing);
      expect(find.byKey(const Key('quick-chip-recent')), findsOneWidget);
      expect(find.byKey(const Key('quick-chip-organization')), findsOneWidget);
      final text = storage.files[DatabaseViewStore.pathFor('people')]!;
      expect(text, contains('"hiddenQuickFilters":["Email"]'));
      expect(text, contains('"schema":1'));
      expect(
        jsonEncode([for (final view in store.views.views) view.toJson()]),
        viewsBefore,
      );

      final reloadedStore = await _store(storage);
      await _pump(tester, await _controller(), store: reloadedStore);
      expect(find.byKey(const Key('quick-chip-Email')), findsNothing);
      await _openDisplay(tester);
      expect(
        tester
            .widget<SwitchListTile>(find.byKey(const Key('quick-switch-Email')))
            .value,
        isFalse,
      );
      await tester.tap(find.byKey(const Key('quick-switch-Email')));
      await tester.pumpAndSettle();
      await _closeSheet(tester);
      expect(find.byKey(const Key('quick-chip-Email')), findsOneWidget);
      expect(
        jsonDecode(storage.files[DatabaseViewStore.pathFor('people')]!),
        isNot(contains('hiddenQuickFilters')),
      );
    },
  );

  testWidgets('hiding selected chip clears its filter and shows every record', (
    tester,
  ) async {
    final storage = _MemStorage();
    final store = await _store(storage);
    final controller = await _controller();
    await _pump(tester, controller, store: store);
    await tester.tap(find.byKey(const Key('quick-chip-Email')));
    await tester.pumpAndSettle();
    expect(controller.quickFilter, isNotNull);
    await _openDisplay(tester);
    final emailSwitch = find.byKey(const Key('quick-switch-Email'));
    expect(emailSwitch, findsOneWidget);
    await tester.tap(emailSwitch);
    await tester.pumpAndSettle();
    await _closeSheet(tester);
    expect(controller.quickFilter, isNull);
    expect(find.byType(RecordRow), findsNWidgets(3));
  });

  testWidgets(
    'hiding every quick chip removes the chip row without views or preset',
    (tester) async {
      final storage = _MemStorage();
      final store = await _store(storage);
      await _pump(tester, await _controller(), store: store);
      for (final id in ['recent', 'organization', 'Email']) {
        await _openDisplay(tester);
        final quickSwitch = find.byKey(Key('quick-switch-$id'));
        expect(quickSwitch, findsOneWidget);
        await tester.tap(quickSwitch);
        await tester.pumpAndSettle();
        await _closeSheet(tester);
      }
      expect(find.byKey(const Key('database-view-chips')), findsNothing);
    },
  );

  testWidgets(
    'blocked views file restores the switch and leaves chip visible',
    (tester) async {
      final storage = _MemStorage()
        ..files[DatabaseViewStore.pathFor('people')] =
            '{"schema":2,"views":[]}';
      final store = await _store(storage);
      final controller = await _controller();
      await _pump(tester, controller, store: store);
      await _openDisplay(tester);
      final emailSwitch = find.byKey(const Key('quick-switch-Email'));
      expect(emailSwitch, findsOneWidget);
      await tester.tap(emailSwitch);
      await tester.pumpAndSettle();
      await _closeSheet(tester);
      expect(find.text('Views file is unreadable. Not saved.'), findsOneWidget);
      expect(find.byKey(const Key('quick-chip-Email')), findsOneWidget);
      await _openDisplay(tester);
      expect(
        tester
            .widget<SwitchListTile>(find.byKey(const Key('quick-switch-Email')))
            .value,
        isTrue,
      );
    },
  );

  testWidgets(
    'without a view store the display sheet omits quick filter settings',
    (tester) async {
      await _pump(tester, await _controller());
      await _openDisplay(tester);
      expect(find.text('Quick filters'), findsNothing);
    },
  );
}
