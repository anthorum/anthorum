import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/table/database_view_store.dart';
import 'package:anthorum_ui/table/display_sheet.dart';
import 'package:anthorum_ui/table/quick_filters.dart';
import 'package:anthorum_ui/table/table_grid.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/library_toolbar.dart';
import 'package:anthorum_ui/ds/record_card.dart';
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/table.dart';

final _now = DateTime.utc(2026, 12, 2);

class _Source implements TableSource {
  _Source({this.withAutomaticChips = true, this.withEmptyField = false});
  final bool withAutomaticChips;
  final bool withEmptyField;

  @override
  Future<TableData> load() async => TableData(
    title: 'People',
    columns: withEmptyField
        ? const [
            TableColumn('Name', ColumnType.text),
            TableColumn('Role', ColumnType.text),
          ]
        : withAutomaticChips
        ? const [
            TableColumn('Name', ColumnType.text),
            TableColumn(
              'organization',
              ColumnType.entity,
              label: 'Organization',
            ),
            TableColumn('Email', ColumnType.email),
          ]
        : const [TableColumn('Name', ColumnType.text)],
    rows: withEmptyField
        ? const [
            ['Ada', ''],
            ['Bo', 'Engineer'],
          ]
        : withAutomaticChips
        ? const [
            ['Ada', '', ''],
            ['Bo', '[[org|Northwind]]', 'bo@example.org'],
            ['Cal', '', 'cal@example.org'],
          ]
        : const [
            ['Ada'],
            ['Bo'],
          ],
    rowModified: withEmptyField
        ? const [null, null]
        : withAutomaticChips
        ? [
            _now.subtract(const Duration(days: 1)).millisecondsSinceEpoch,
            null,
            null,
          ]
        : const [null, null],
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

Future<DatabaseController> _controller({
  bool withAutomaticChips = true,
  bool withEmptyField = false,
}) async {
  final controller = DatabaseController(
    _Source(
      withAutomaticChips: withAutomaticChips,
      withEmptyField: withEmptyField,
    ),
    clock: () => _now,
  );
  await controller.load();
  addTearDown(controller.dispose);
  return controller;
}

Future<void> _pump(
  WidgetTester tester,
  DatabaseController controller, {
  DatabaseViewStore? store,
  ViewLayout layout = ViewLayout.cards,
  ValueChanged<DatabaseView>? onViewChanged,
  bool preset = false,
}) async {
  if (preset) controller.showLinksTo('organization', 'org');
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
          initialLayout: layout,
          onViewChanged: onViewChanged,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<_CountingStore> _store({bool saved = false}) async {
  final store = _CountingStore(_MemStorage(), 'people');
  await store.load();
  if (saved) {
    await store.save(
      const DatabaseViews([
        DatabaseView(id: 'all', name: 'All'),
        DatabaseView(id: 'saved', name: 'Saved view'),
      ]),
    );
  }
  store.writes = 0;
  return store;
}

void main() {
  testWidgets('a short chip row starts at the left edge and fills the screen', (
    tester,
  ) async {
    final controller = await _controller(withEmptyField: true);
    await _pump(tester, controller);

    final row = find.byKey(const Key('database-view-chips'));
    final all = find.byKey(const Key('database-chip-all'));
    expect(row, findsOneWidget);
    expect(all, findsOneWidget);
    expect(find.text('No role · 1'), findsOneWidget);
    expect(tester.getTopLeft(all).dx, lessThanOrEqualTo(kSpace16 + 1));
    expect(tester.getSize(row).width, tester.view.physicalSize.width);
  });

  testWidgets(
    'orders links-to, All, automatic chips, divider and saved views',
    (tester) async {
      final controller = await _controller();
      final store = await _store(saved: true);
      await _pump(tester, controller, store: store, preset: true);

      final row = find.byKey(const Key('database-view-chips'));
      final chips = [
        find.byKey(const Key('links-to-chip')),
        find.byKey(const Key('database-chip-all')),
        find.byKey(const Key('quick-chip-recent')),
        find.byKey(const Key('quick-chip-organization')),
        find.byKey(const Key('quick-chip-Email')),
        find.byKey(const Key('chips-divider')),
        find.byKey(const Key('database-chip-saved')),
      ];
      expect(row, findsOneWidget);
      for (final chip in chips) {
        expect(find.ancestor(of: chip, matching: row), findsOneWidget);
      }
      final centers = chips.map((chip) => tester.getCenter(chip).dx).toList();
      expect(centers, [...centers]..sort());
      expect(
        find.descendant(of: chips[1], matching: find.text('All · 3')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: chips[2], matching: find.text('Recent · 1')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: chips[3],
          matching: find.text('No organization · 2'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: chips[4], matching: find.text('No email · 1')),
        findsOneWidget,
      );
    },
  );

  test('no missing-field chips when someone else keeps every record', () async {
    final data = await _Source().load();
    expect(quickFilters(data, _now).map((f) => f.field), contains('Email'));
    final locked = TableData(
      title: data.title,
      columns: data.columns,
      rows: data.rows,
      rowModified: data.rowModified,
      lockedRows: {for (var i = 0; i < data.rows.length; i++) i: 'owner:bot'},
    );
    expect(quickFilters(locked, _now).map((f) => f.field), [null]);
  });

  testWidgets('a database opened on a saved view scrolls to its chip', (
    tester,
  ) async {
    final store = DatabaseViewStore(_MemStorage(), 'people');
    await store.load();
    await store.save(
      DatabaseViews([
        for (var i = 0; i < 9; i++)
          DatabaseView(id: 'v$i', name: 'A long saved view $i'),
      ]),
    );
    final controller = await _controller();
    controller.setView(store.views.views.last);
    await _pump(tester, controller, store: store);
    final chip = tester.getRect(find.byKey(const Key('database-chip-v8')));
    expect(chip.left, greaterThanOrEqualTo(0));
    expect(chip.right, lessThanOrEqualTo(800));
  });

  testWidgets('automatic chip filters records and toggles selection', (
    tester,
  ) async {
    final controller = await _controller();
    await _pump(tester, controller);
    final all = find.byKey(const Key('database-chip-all'));
    final missing = find.byKey(const Key('quick-chip-organization'));

    await tester.tap(missing);
    await tester.pumpAndSettle();
    expect(find.byType(RecordRow), findsNWidgets(2));
    expect(tester.widget<LibraryFilterChip>(missing).selected, isTrue);
    expect(tester.widget<LibraryFilterChip>(all).selected, isFalse);

    await tester.tap(missing);
    await tester.pumpAndSettle();
    expect(find.byType(RecordRow), findsNWidgets(3));
  });

  testWidgets('All and a saved view clear the automatic filter', (
    tester,
  ) async {
    final controller = await _controller();
    final store = await _store(saved: true);
    await _pump(tester, controller, store: store);
    await tester.tap(find.byKey(const Key('quick-chip-organization')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('database-chip-all')));
    await tester.pumpAndSettle();
    expect(controller.quickFilter, isNull);

    await tester.tap(find.byKey(const Key('quick-chip-organization')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('database-chip-saved')));
    await tester.tap(find.byKey(const Key('database-chip-saved')));
    await tester.pumpAndSettle();
    expect(controller.quickFilter, isNull);
  });

  // FR device pass 2026-12-03: All after a quick chip dropped the Board grouping.
  testWidgets('All after an automatic chip keeps the unsaved grouping', (
    tester,
  ) async {
    final controller = await _controller();
    final store = await _store(saved: true);
    await _pump(tester, controller, store: store, layout: ViewLayout.board);
    controller.setView(viewWith(controller.view, group: 'organization'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('quick-chip-organization')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('database-chip-all')));
    await tester.pumpAndSettle();
    expect(controller.quickFilter, isNull);
    expect(controller.view.group, 'organization');
    expect(find.text('Choose a field to group by'), findsNothing);
  });

  testWidgets('automatic chip taps do not change or write saved views', (
    tester,
  ) async {
    final controller = await _controller();
    final store = await _store(saved: true);
    final changed = <DatabaseView>[];
    await _pump(tester, controller, store: store, onViewChanged: changed.add);

    await tester.tap(find.byKey(const Key('quick-chip-organization')));
    await tester.pumpAndSettle();

    expect(changed, isEmpty);
    expect(store.writes, 0);
  });

  testWidgets(
    'shows with automatic chips alone and hides with no chips or views',
    (tester) async {
      await _pump(tester, await _controller());
      expect(find.byKey(const Key('database-view-chips')), findsOneWidget);
      expect(find.byKey(const Key('chips-divider')), findsNothing);

      await _pump(tester, await _controller(withAutomaticChips: false));
      expect(find.byKey(const Key('database-view-chips')), findsNothing);

      final savedOnly = await _store(saved: true);
      await _pump(
        tester,
        await _controller(withAutomaticChips: false),
        store: savedOnly,
      );
      expect(find.byKey(const Key('database-view-chips')), findsOneWidget);
      expect(find.byKey(const Key('chips-divider')), findsNothing);
    },
  );

  for (final layout in [ViewLayout.table, ViewLayout.board]) {
    testWidgets('$layout follows the automatic filter', (tester) async {
      final controller = await _controller();
      // A Board needs a group field; the link field has a "No value" column.
      controller.setView(
        const DatabaseView(id: 'all', name: 'All', group: 'organization'),
      );
      await _pump(tester, controller, layout: layout);
      await tester.tap(find.byKey(const Key('quick-chip-organization')));
      await tester.pumpAndSettle();

      if (layout == ViewLayout.table) {
        expect(find.byType(TableGrid), findsOneWidget);
        expect(find.text('Bo'), findsNothing);
      } else {
        expect(find.byKey(const Key('database-board')), findsOneWidget);
        expect(find.byType(RecordCard), findsNWidgets(2));
      }
    });
  }
}
