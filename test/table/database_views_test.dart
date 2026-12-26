import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/table/database_view_store.dart';
import 'package:anthorum_ui/table/display_sheet.dart';
import 'package:anthorum_ui/table/table_grid.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/field_type_icons.dart';
import 'package:anthorum_ui/ds/record_card.dart';
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/table.dart';

import '../support/filter_editor.dart';
import '../support/unnamed.dart';

class _Source implements TableSource {
  _Source({this.checkbox = false});
  final bool checkbox;

  @override
  Future<TableData> load() async => TableData(
    title: 'People',
    columns: [
      const TableColumn('Name', ColumnType.text),
      const TableColumn('Email', ColumnType.email),
      const TableColumn(
        'Role',
        ColumnType.select,
        options: ['Engineer', 'Designer'],
      ),
      const TableColumn('Age', ColumnType.number),
      if (checkbox) const TableColumn('Active', ColumnType.checkbox),
    ],
    rows: [
      for (final row in const [
        ['Ana', 'ana@example.org', 'Engineer', '25'],
        ['Bo', 'bo@example.org', 'Designer', '30'],
        ['Cal', 'cal@example.org', 'Engineer', '40'],
        ['Dee', 'dee@example.org', '', '35'],
        ['Eli', 'eli@example.org', '', '9'],
        ['Flo', 'flo@example.org', '', '50'],
      ])
        [...row, if (checkbox) row.first == 'Ana' ? 'true' : 'false'],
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

class _Dates extends _Source {
  @override
  Future<TableData> load() async => const TableData(
    title: 'Errands',
    columns: [
      TableColumn('Name', ColumnType.text),
      TableColumn('Due', ColumnType.date),
    ],
    rows: [
      ['Water plants', '2026-12-05'],
      ['Buy lamp', '2026-12-20'],
    ],
  );
}

class _OutcomeStore extends DatabaseViewStore {
  _OutcomeStore(VaultStorage storage, this.result) : super(storage, 'people');
  final ViewSaveResult result;
  int reloads = 0;
  @override
  Future<DatabaseViews> load() {
    reloads++;
    return super.load();
  }

  @override
  Object? get problem => result == ViewSaveResult.blocked
      ? const FileSystemException('unreadable')
      : null;

  @override
  Future<ViewSaveResult> save(DatabaseViews next) async => result;
}

Future<DatabaseController> _controller({bool checkbox = false}) async {
  final controller = DatabaseController(_Source(checkbox: checkbox));
  await controller.load();
  addTearDown(controller.dispose);
  return controller;
}

// Real file I/O never completes under the test's fake clock, so the store
// runs on an in-memory storage with the same file semantics.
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

Future<_MemStorage> _storage() async => _MemStorage();

Future<void> _pump(
  WidgetTester tester,
  DatabaseController controller, {
  DatabaseViewStore? store,
  ViewLayout layout = ViewLayout.cards,
  ValueChanged<ViewLayout>? onLayout,
  Future<void> Function(DatabaseView)? onSave,
}) async {
  tester.view.physicalSize = const Size(800, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            Builder(
              builder: (context) => TextButton(
                onPressed: () => showDisplaySheet(
                  context,
                  controller: controller,
                  layout: layout,
                  onLayout: onLayout ?? (_) {},
                  onSaveAsView: onSave,
                ),
                child: const Text('Open display'),
              ),
            ),
            Expanded(
              child: DatabaseScreen(
                controller: controller,
                title: 'People',
                icon: Icons.people,
                store: store,
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Future<void> _open(WidgetTester tester) => _tap(tester, 'Open display');

Future<void> _openScreenDisplay(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('database-more')));
  await tester.pumpAndSettle();
  await _tap(tester, 'Display…');
}

Future<void> _saveName(WidgetTester tester, String name) async {
  await _tap(tester, 'Save as view');
  await tester.enterText(
    find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    ),
    name,
  );
  await _tap(tester, 'Save');
}

Finder _sheetText(String text) =>
    find.descendant(of: find.byType(AppSheet), matching: find.text(text));

void main() {
  testWidgets('display content, fields, layout and optional save', (
    tester,
  ) async {
    final controller = await _controller();
    ViewLayout? selected;
    await _pump(
      tester,
      controller,
      layout: ViewLayout.cards,
      onLayout: (value) => selected = value,
      onSave: (_) async {},
    );
    await _open(tester);
    expect(_sheetText('Display'), findsOneWidget);
    final segmented = tester.widget<SegmentedButton<ViewLayout>>(
      find.descendant(
        of: find.byType(AppSheet),
        matching: find.byType(SegmentedButton<ViewLayout>),
      ),
    );
    expect(segmented.selected, {ViewLayout.cards});
    expect(segmented.segments.map((s) => (s.label as Text).data), [
      'Cards',
      'Table',
      'Board',
    ]);
    expect(_sheetText('Board'), findsOneWidget);
    expect(_sheetText('Fields'), findsOneWidget);
    expect(_sheetText('Name'), findsNothing);
    for (final entry in {
      'Email': ColumnType.email,
      'Role': ColumnType.select,
      'Age': ColumnType.number,
    }.entries) {
      final row = find.ancestor(
        of: _sheetText(entry.key),
        matching: find.byType(SwitchListTile),
      );
      expect(row, findsOneWidget);
      expect(tester.widget<SwitchListTile>(row).value, isTrue);
      expect(
        find.descendant(
          of: row,
          matching: find.byIcon(fieldTypeIcon(entry.value)),
        ),
        findsOneWidget,
      );
    }
    expect(_sheetText('Filter'), findsOneWidget);
    expect(_sheetText('Add filter'), findsOneWidget);
    expect(_sheetText('Sort and group'), findsOneWidget);
    expect(_sheetText('Sort: none'), findsOneWidget);
    expect(_sheetText('Group by: None'), findsOneWidget);
    expect(
      find.ancestor(
        of: _sheetText('Save as view'),
        matching: find.byType(FilledButton),
      ),
      findsOneWidget,
    );
    await _tap(tester, 'Table');
    expect(selected, ViewLayout.table);
    await tester.tap(_sheetText('Email'));
    await tester.pumpAndSettle();
    expect(controller.view.fields, ['Role', 'Age']);
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    final row = tester.widget<RecordRow>(
      find.byKey(const Key('record-card-0')),
    );
    final data = controller.data!;
    expect(
      row.line,
      [
        for (final name in ['Role', 'Age'])
          data.rows[0][data.columns.indexWhere((c) => c.name == name)],
      ].where((v) => v.isNotEmpty).join(' · '),
    );
  });

  testWidgets('save button is absent without callback', (tester) async {
    final controller = await _controller();
    await _pump(tester, controller);
    await _open(tester);
    expect(_sheetText('Save as view'), findsNothing);
  });

  testWidgets('select filter can be added and removed', (tester) async {
    final controller = await _controller();
    await _pump(tester, controller);
    await _open(tester);
    await startFilter(tester, 'Role', 'is any of');
    await tapFilterChip(tester, 'Engineer');
    await tapShown(tester, filterDone);
    expect(filterField, findsNothing);
    expect(_sheetText('Role is Engineer'), findsOneWidget);
    expect(controller.rows, [0, 2]);
    final row = find.ancestor(
      of: _sheetText('Role is Engineer'),
      matching: find.byType(ListTile),
    );
    await tester.tap(
      find.descendant(of: row, matching: find.byIcon(AppIcons.close)),
    );
    await tester.pumpAndSettle();
    expect(controller.rows, [0, 1, 2, 3, 4, 5]);
    expect(_sheetText('Role is Engineer'), findsNothing);
  });

  testWidgets('number filter compares numerically', (tester) async {
    final controller = await _controller();
    await _pump(tester, controller);
    await _open(tester);
    await startFilter(tester, 'Age', '>');
    await tester.enterText(filterValue, '30');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(controller.rows, [2, 3, 5]);
  });

  testWidgets('checkbox filter requires no value', (tester) async {
    final controller = await _controller(checkbox: true);
    await _pump(tester, controller);
    await _open(tester);
    await startFilter(tester, 'Active', 'is checked');
    expect(controller.rows, [0]);
    expect(_sheetText('Active is checked'), findsOneWidget);
    expect(filterValue, findsNothing);
  });

  testWidgets('two values filter the rows while the sheet stays open', (
    tester,
  ) async {
    final controller = await _controller();
    await _pump(tester, controller);
    await _open(tester);
    await startFilter(tester, 'Role', 'is any of');
    await tapFilterChip(tester, 'Designer');
    expect(controller.rows, [1]);
    await tapFilterChip(tester, 'Engineer');
    expect(controller.rows, [0, 1, 2]);
    expect(_sheetText('Role is any of Engineer, Designer'), findsOneWidget);
    expect(find.byType(AppSheet), findsOneWidget);
    expect(filterField, findsOneWidget);
    // Taking both off again leaves no filter behind.
    await tapFilterChip(tester, 'Designer');
    await tapFilterChip(tester, 'Engineer');
    expect(controller.view.filter, isNull);
    expect(_sheetText('New filter'), findsOneWidget);
  });

  testWidgets('an incomplete condition changes nothing', (tester) async {
    final controller = await _controller();
    await _pump(tester, controller);
    await _open(tester);
    await tapShown(tester, find.text('Add filter').last);
    expect(controller.view.filter, isNull);
    await chooseInMenu(tester, filterField, 'Role');
    expect(controller.view.filter, isNull);
    await chooseInMenu(tester, filterField, 'Age');
    await chooseInMenu(tester, filterCondition, '>');
    await tester.enterText(filterValue, 'old');
    await tester.pumpAndSettle();
    expect(find.text('Not a number'), findsOneWidget);
    expect(controller.view.filter, isNull);
    expect(controller.rows, [0, 1, 2, 3, 4, 5]);
    await tapShown(tester, filterDone);
    expect(controller.view.filter, isNull);
    expect(_sheetText('New filter'), findsNothing);
  });

  testWidgets('editing a filter replaces it in its place', (tester) async {
    final controller = await _controller();
    const age = FilterCondition('Age', FilterOp.gt, 20);
    controller.setView(
      const DatabaseView(
        id: 'all',
        name: 'All',
        filter: FilterGroup([
          FilterCondition('Role', FilterOp.anyOf, ['Engineer']),
          age,
        ]),
      ),
    );
    await _pump(tester, controller);
    await _open(tester);
    await tapShown(tester, _sheetText('Role is Engineer'));
    await tapFilterChip(tester, 'Designer');
    await tapFilterChip(tester, 'Engineer');
    expect(
      controller.view.filter!.toJson(),
      const FilterGroup([
        FilterCondition('Role', FilterOp.anyOf, ['Designer']),
        age,
      ]).toJson(),
    );
    expect(controller.rows, [1]);

    // Another field starts over; the filter from before holds until then.
    await chooseInMenu(tester, filterField, 'Name');
    await tester.enterText(filterValue, 'a');
    await tester.pumpAndSettle();
    expect(
      controller.view.filter!.toJson(),
      const FilterGroup([
        FilterCondition('Name', FilterOp.contains, 'a'),
        age,
      ]).toJson(),
    );
    await tester.enterText(filterValue, '');
    await tester.pumpAndSettle();
    await tapShown(tester, filterDone);
    expect(_sheetText('Role is Engineer'), findsOneWidget);
    expect(controller.rows, [0, 2]);
  });

  testWidgets('removing an earlier filter keeps the edited one in place', (
    tester,
  ) async {
    final controller = await _controller();
    controller.setView(
      const DatabaseView(
        id: 'all',
        name: 'All',
        filter: FilterGroup([
          FilterCondition('Age', FilterOp.gt, 20),
          FilterCondition('Role', FilterOp.anyOf, ['Engineer']),
        ]),
      ),
    );
    await _pump(tester, controller);
    await _open(tester);
    await tapShown(tester, _sheetText('Role is Engineer'));
    await tapShown(tester, find.byTooltip('Remove filter').first);
    await tapFilterChip(tester, 'Designer');
    expect(
      controller.view.filter!.toJson(),
      const FilterCondition('Role', FilterOp.anyOf, [
        'Engineer',
        'Designer',
      ]).toJson(),
    );
  });

  testWidgets(
    'every tap target of the filter is 48 high',
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.macOS,
    }),
    (tester) async {
      final controller = await _controller();
      controller.setView(
        const DatabaseView(id: 'all', name: 'All', sort: [SortKey('Age')]),
      );
      await _pump(tester, controller);
      await _open(tester);
      void expectTall(Finder targets) {
        expect(targets, findsWidgets);
        for (final element in targets.evaluate()) {
          expect(
            element.size!.height,
            greaterThanOrEqualTo(kMinTapTarget),
            reason: '${element.widget}',
          );
        }
      }

      Finder inSheet(Finder matching) =>
          find.descendant(of: find.byType(AppSheet), matching: matching);
      await startFilter(tester, 'Role', 'is any of');
      expectTall(inSheet(find.byType(FilterChip)));
      expectTall(inSheet(find.byType(ListTile)));
      // The Close button of a desktop sheet belongs to AppSheet.
      for (final tooltip in ['Remove filter', 'Sort descending']) {
        expectTall(
          find.byWidgetPredicate(
            (w) => w is IconButton && w.tooltip == tooltip,
          ),
        );
      }
      expectTall(filterField);
      expectTall(filterCondition);
      expectTall(filterDone);
      expectTall(find.widgetWithText(TextButton, 'Add filter'));
      await tapShown(tester, filterField);
      expectTall(find.byType(MenuItemButton));
      await tapShown(tester, menuItem('Age'));
      expectTall(filterValue);
    },
  );

  testWidgets('a date is picked from a button', (tester) async {
    final controller = DatabaseController(_Dates());
    await controller.load();
    addTearDown(controller.dispose);
    controller.setView(
      const DatabaseView(
        id: 'all',
        name: 'All',
        filter: FilterCondition('Due', FilterOp.before, '2026-12-10'),
      ),
    );
    await _pump(tester, controller);
    await _open(tester);
    await tapShown(tester, _sheetText('Due is before 2026-12-10'));
    // The date stays when only the condition changes.
    await chooseInMenu(tester, filterCondition, 'is after');
    expect(controller.rows, [1]);
    await tapShown(tester, filterValue);
    await _tap(tester, '4');
    await _tap(tester, 'OK');
    expect(
      controller.view.filter!.toJson(),
      const FilterCondition('Due', FilterOp.after, '2026-12-04').toJson(),
    );
    expect(controller.rows, [0, 1]);
  });

  for (final filter in <RowFilter>[
    const FilterGroup([
      FilterCondition('Role', FilterOp.equals, 'Engineer'),
    ], any: true),
    const FilterGroup([
      FilterGroup([FilterCondition('Age', FilterOp.gt, 30)]),
    ]),
  ]) {
    testWidgets('complex filter is displayed as custom: ${filter.toJson()}', (
      tester,
    ) async {
      final controller = await _controller();
      controller.setView(
        DatabaseView(id: 'complex', name: 'Complex', filter: filter),
      );
      await _pump(tester, controller);
      await _open(tester);
      expect(_sheetText('Custom filter'), findsOneWidget);
      expect(_sheetText('Add filter'), findsNothing);
      final row = find.ancestor(
        of: _sheetText('Custom filter'),
        matching: find.byType(ListTile),
      );
      await tester.tap(
        find.descendant(of: row, matching: find.byIcon(AppIcons.close)),
      );
      await tester.pumpAndSettle();
      expect(controller.view.filter, isNull);
    });
  }

  testWidgets('sort and group can be chosen and group cleared', (tester) async {
    final controller = await _controller();
    await _pump(tester, controller);
    await _open(tester);
    await _tap(tester, 'Sort: none');
    expect(find.text('None'), findsWidgets);
    expect(find.byTooltip('Sort descending'), findsNothing);
    await tapShown(tester, menuItem('Age'));
    expect(_sheetText('Sort: Age, 1 to 9'), findsOneWidget);
    await tapShown(tester, find.byTooltip('Sort descending'));
    expect(find.byTooltip('Sort ascending'), findsOneWidget);
    expect(controller.view.sort.map((s) => s.toJson()).toList(), [
      const SortKey('Age', ascending: false).toJson(),
    ]);
    expect(_sheetText('Sort: Age, 9 to 1'), findsOneWidget);
    await _tap(tester, 'Group by: None');
    await _tap(tester, 'Role');
    expect(controller.view.group, 'Role');
    expect(_sheetText('Group by: Role'), findsOneWidget);
    await _tap(tester, 'Group by: Role');
    await _tap(tester, 'None');
    expect(controller.view.group, isNull);
  });

  testWidgets('the Group row has no note in the Table layout', (tester) async {
    final controller = await _controller();
    await _pump(tester, controller, layout: ViewLayout.table);
    await _open(tester);
    expect(_sheetText('Groups show in Cards and Board'), findsNothing);
    await _tap(tester, 'Cards');
    expect(_sheetText('Groups show in Cards and Board'), findsNothing);
  });

  testWidgets(
    'save dialog copies current configuration and layout with a fresh id',
    (tester) async {
      final controller = await _controller();
      controller.setView(
        const DatabaseView(
          id: 'all',
          name: 'All',
          filter: FilterCondition('Role', FilterOp.anyOf, ['Engineer']),
          sort: [SortKey('Age', ascending: false)],
          group: 'Role',
          fields: ['Age'],
        ),
      );
      final saved = <DatabaseView>[];
      await _pump(
        tester,
        controller,
        layout: ViewLayout.table,
        onSave: (v) async => saved.add(v),
      );
      await _open(tester);
      await _tap(tester, 'Save as view');
      final dialog = find.byType(AlertDialog);
      final field = tester.widget<TextField>(
        find.descendant(of: dialog, matching: find.byType(TextField)),
      );
      expect(field.controller!.text, 'View 2');
      expect(field.decoration!.border, kFieldBorder);
      final buttons = tester
          .widgetList<ButtonStyleButton>(
            find.descendant(
              of: dialog,
              matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
            ),
          )
          .toList();
      expect((buttons.first.child as Text).data, 'Cancel');
      expect(
        find.descendant(of: dialog, matching: find.byType(FilledButton)),
        findsOneWidget,
      );
      await tester.enterText(
        find.descendant(of: dialog, matching: find.byType(TextField)),
        'Engineers',
      );
      await _tap(tester, 'Save');
      expect(saved, hasLength(1));
      expect(saved.single.id, isNot('all'));
      final expected = controller.view.toJson()..remove('id');
      expected['name'] = 'Engineers';
      expected['layout'] = 'table';
      expect(saved.single.toJson()..remove('id'), expected);
    },
  );

  testWidgets('a screen reader has a name for each view and each cell', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final storage = await _storage();
    await storage.writeText(
      DatabaseViewStore.pathFor('people'),
      '{"schema":1,"views":[{"id":"all","name":"All"},'
      '{"id":"team","name":"Team","layout":"table"}]}',
    );
    final store = DatabaseViewStore(storage, 'people');
    await store.load();
    await _pump(tester, await _controller(checkbox: true), store: store);
    await tester.tap(find.byKey(const Key('database-chip-team')));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('^Role: no value')), findsNWidgets(3));
    expect(find.bySemanticsLabel('Active: yes'), findsOneWidget);
    expect(find.bySemanticsLabel('Active: no'), findsNWidgets(5));
    expect(unnamed(tester), isEmpty);
    semantics.dispose();
  });

  testWidgets(
    'screen saves, renames and deletes views while preserving unknown keys',
    (tester) async {
      final controller = await _controller();
      final storage = await _storage();
      await storage.createDirectory('_system/databases');
      final path = DatabaseViewStore.pathFor('people');
      await storage.writeText(
        path,
        '{"schema":1,"future":42,"views":[{"id":"all","name":"All","color":"blue"}]}',
      );
      final store = DatabaseViewStore(storage, 'people');
      await store.load();
      await _pump(tester, controller, store: store);
      await _openScreenDisplay(tester);
      await _saveName(tester, 'Engineers');
      final saved = DatabaseViews.parse(await storage.readText(path));
      expect(saved.extra['future'], 42);
      expect(saved.views.first.extra['color'], 'blue');
      expect(saved.views.map((v) => v.name), ['All', 'Engineers']);
      expect(saved.views.last.id, isNot('all'));
      expect(controller.view.id, saved.views.last.id);
      expect(find.text('Engineers'), findsOneWidget);
      await tester.longPress(
        find.byKey(Key('database-chip-${saved.views.last.id}')),
      );
      await tester.pumpAndSettle();
      await _tap(tester, 'Rename');
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'Team',
      );
      await _tap(tester, 'Save');
      expect(
        DatabaseViews.parse(await storage.readText(path)).views.last.name,
        'Team',
      );
      // A right click opens the same menu.
      await tester.tap(
        find.byKey(Key('database-chip-${saved.views.last.id}')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await _tap(tester, 'Delete');
      final dialog = find.byType(AlertDialog);
      final buttons = tester
          .widgetList<ButtonStyleButton>(
            find.descendant(
              of: dialog,
              matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
            ),
          )
          .toList();
      expect((buttons.first.child as Text).data, 'Cancel');
      await _tap(tester, 'Delete');
      expect(
        DatabaseViews.parse(
          await storage.readText(path),
        ).views.map((v) => v.name),
        ['All'],
      );
      expect(controller.view.id, 'all');
      // The deleted view's chip is gone; the row stays for the automatic chips.
      expect(
        find.byKey(Key('database-chip-${saved.views.last.id}')),
        findsNothing,
      );
    },
  );

  testWidgets('selecting saved views applies layout, including the board', (
    tester,
  ) async {
    final controller = await _controller();
    final store = DatabaseViewStore(await _storage(), 'people');
    await store.load();
    expect(
      await store.save(
        const DatabaseViews([
          DatabaseView(id: 'all', name: 'All'),
          DatabaseView(id: 'table', name: 'Grid', layout: ViewLayout.table),
          DatabaseView(
            id: 'board',
            name: 'Board view',
            layout: ViewLayout.board,
          ),
        ]),
      ),
      ViewSaveResult.saved,
    );
    await _pump(tester, controller, store: store);
    await _tap(tester, 'Grid');
    expect(find.byType(TableGrid), findsOneWidget);
    await _tap(tester, 'Board view');
    expect(find.byKey(const Key('database-board')), findsOneWidget);
    expect(find.byType(TableGrid), findsNothing);
  });

  for (final entry in <ViewSaveResult, String>{
    ViewSaveResult.blocked:
        'Views not saved. A file could not be read or saved. Try again.',
    ViewSaveResult.changedOnDisk: 'Views changed on another device. Reloaded.',
    ViewSaveResult.failed: 'Could not save views.',
  }.entries) {
    testWidgets('save outcome ${entry.key} shows its message', (tester) async {
      final controller = await _controller();
      final store = _OutcomeStore(await _storage(), entry.key);
      await store.load();
      final before = store.reloads;
      await _pump(tester, controller, store: store);
      await _openScreenDisplay(tester);
      await _saveName(tester, 'Engineers');
      expect(find.text(entry.value), findsOneWidget);
      if (entry.key == ViewSaveResult.changedOnDisk) {
        expect(store.reloads, greaterThan(before));
      }
    });
  }
}
