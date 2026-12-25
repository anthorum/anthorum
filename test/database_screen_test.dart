import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/database_controller.dart';
import 'package:anthorum/table/database_screen.dart';
import 'package:anthorum/table/database_view_store.dart';
import 'package:anthorum/table/table_grid.dart';
import 'package:anthorum/widgets/ds/app_empty_state.dart';
import 'package:anthorum/widgets/ds/app_search_field.dart';
import 'package:anthorum/widgets/ds/app_sheet.dart';
import 'package:anthorum/widgets/ds/record_card.dart';
import 'package:anthorum/widgets/loading.dart';
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/table.dart';
import 'support/choose_layout.dart';

class _Source implements TableSource {
  _Source({this.initial, this.failLoad = false});

  final TableData? initial;
  final bool failLoad;
  int loadCalls = 0;

  @override
  Future<TableData> load() async {
    loadCalls++;
    if (failLoad) throw StateError('load failed');
    return initial ?? _people();
  }

  @override
  Future<SaveResult> save(TableChanges changes) async => SaveResult.saved;
  @override
  Future<String?> saveCopy(TableChanges changes) async => null;
  @override
  TableSettings get settings => const TableSettings();
  @override
  Future<void> saveSettings(TableSettings settings) async {}
}

class _Storage extends Fake implements VaultStorage {
  String? text;
  int writes = 0;

  @override
  Future<bool> exists(String path) async => text != null;
  @override
  Future<String> readText(String path) async => text!;
  @override
  Future<void> createDirectory(String path) async {}
  @override
  Future<void> writeText(String path, String value) async {
    writes++;
    text = value;
  }
}

TableData _people({Map<int, String> lockedRows = const {}, String? notice}) =>
    TableData(
      title: 'People',
      columns: const [
        TableColumn('Name', ColumnType.text),
        TableColumn('Email', ColumnType.email),
        TableColumn(
          'Role',
          ColumnType.select,
          options: ['Engineer', 'Designer'],
        ),
        TableColumn('Organization', ColumnType.entity),
        TableColumn('Part of', ColumnType.entity, readOnly: true),
        TableColumn('Tags', ColumnType.text, readOnly: true),
      ],
      rows: const [
        ['Ana', 'ana@example.org', 'Engineer', 'Lab', 'Group A', 'tag'],
        ['Bo', 'bo@example.org', 'Designer', 'Lab', 'Group A', 'tag'],
        ['Cal', 'cal@example.org', 'Engineer', 'Lab', 'Group B', 'tag'],
        ['Dee', 'dee@example.org', '', 'Lab', 'Group B', 'tag'],
        ['Eli', 'eli@example.org', '', 'Lab', 'Group C', 'tag'],
        ['Flo', 'flo@example.org', '', 'Lab', 'Group C', 'tag'],
      ],
      lockedRows: lockedRows,
      notice: notice,
      fixedColumns: true,
    );

Future<({DatabaseController controller, _Source source})> _loaded({
  TableData? data,
  bool failLoad = false,
}) async {
  final source = _Source(initial: data, failLoad: failLoad);
  final controller = DatabaseController(source);
  await controller.load();
  return (controller: controller, source: source);
}

Future<void> _pump(
  WidgetTester tester,
  DatabaseController controller, {
  DatabaseViewStore? store,
  VoidCallback? onNew,
}) async {
  // Cards are tall and the list is lazy: a tall surface builds all six.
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
          store: store,
          onNew: onNew,
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('header has title, kind icon, search and more', (tester) async {
    final state = await _loaded();
    await _pump(tester, state.controller);
    expect(find.byKey(const Key('database-title')), findsOneWidget);
    // Title and count are two texts since W55.T97 (the count is never cut).
    expect(find.text('People'), findsOneWidget);
    expect(find.text(' · 6'), findsOneWidget);
    expect(find.byKey(const Key('database-search')), findsOneWidget);
    expect(find.byKey(const Key('database-more')), findsOneWidget);
    expect(find.byTooltip('Search'), findsOneWidget);
    expect(find.byTooltip('More'), findsOneWidget);
    // The header's icon; every row's avatar shows the kind's icon too.
    final kindIcon = find.byWidgetPredicate(
      (w) => w is Icon && w.icon == Icons.people && w.size == null,
    );
    expect(kindIcon, findsOneWidget);
    expect(
      tester.widget<Icon>(kindIcon).color,
      Theme.of(tester.element(kindIcon)).colorScheme.primary,
    );
  });

  testWidgets('a row shows two filled fields; the record has all and + add', (
    tester,
  ) async {
    final state = await _loaded();
    await _pump(tester, state.controller);
    expect(find.byType(RecordRow), findsNWidgets(6));
    expect(find.byKey(const Key('record-card-0')), findsOneWidget);
    expect(find.text('Tags'), findsNothing);
    expect(find.text('+ add'), findsNothing);
    expect(find.text('ana@example.org · Engineer'), findsOneWidget);
    // Dee has no role: the next filled field takes its place.
    expect(find.text('dee@example.org · Lab'), findsOneWidget);
    await tester.tap(find.byKey(const Key('record-card-3')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(AppSheet), matching: find.text('+ add')),
      findsWidgets,
    );
  });

  testWidgets('a view with fields uses exactly those fields', (tester) async {
    final state = await _loaded();
    state.controller.setView(
      const DatabaseView(
        id: 'compact',
        name: 'Compact',
        fields: ['Email', 'Part of'],
      ),
    );
    await _pump(tester, state.controller);
    final row = tester.widget<RecordRow>(
      find.byKey(const Key('record-card-0')),
    );
    expect(row.line, 'ana@example.org · Group A');
  });

  testWidgets('screen has one vertical scrollable', (tester) async {
    final state = await _loaded();
    await _pump(tester, state.controller);
    expect(
      find.byWidgetPredicate((w) => w is Scrollable && w.axis == Axis.vertical),
      findsOneWidget,
    );
  });

  testWidgets('the Display sheet toggles Cards and Table without persisting', (
    tester,
  ) async {
    final state = await _loaded();
    await _pump(tester, state.controller);
    expect(find.byType(SegmentedButton<ViewLayout>), findsNothing);
    await openDisplayByIcon(tester);
    final segmented = tester.widget<SegmentedButton<ViewLayout>>(
      find.byType(SegmentedButton<ViewLayout>),
    );
    expect(
      segmented.segments
          .map((s) => s.label)
          .whereType<Text>()
          .map((t) => t.data),
      ['Cards', 'Table', 'Board'],
    );
    expect(segmented.selected, {ViewLayout.cards});
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    await chooseLayout(tester, 'Table');
    expect(find.byType(TableGrid), findsOneWidget);
    expect(find.byType(RecordRow), findsNothing);
    await chooseLayout(tester, 'Cards');
    expect(find.byType(RecordRow), findsNWidgets(6));
  });

  testWidgets('view chips filter records without writing the view store', (
    tester,
  ) async {
    final state = await _loaded();
    final storage = _Storage();
    final store = DatabaseViewStore(storage, 'people');
    await store.load();
    final views = DatabaseViews([
      const DatabaseView(id: 'all', name: 'All'),
      const DatabaseView(
        id: 'engineers',
        name: 'Engineers',
        filter: FilterCondition('Role', FilterOp.equals, 'Engineer'),
      ),
    ]);
    await store.save(views);
    final before = storage.text;
    await _pump(tester, state.controller, store: store);
    expect(find.byKey(const Key('database-chip-all')), findsOneWidget);
    expect(find.text('All · 6'), findsOneWidget);
    expect(find.byKey(const Key('database-chip-engineers')), findsOneWidget);
    await tester.tap(find.byKey(const Key('database-chip-engineers')));
    await tester.pumpAndSettle();
    expect(state.controller.view.toJson(), views.views[1].toJson());
    expect(find.byType(RecordRow), findsNWidgets(2));
    expect(storage.text, before);
    expect(storage.writes, 1);
  });

  testWidgets('search opens, filters, clears and closes', (tester) async {
    final state = await _loaded();
    await _pump(tester, state.controller);
    await tester.tap(find.byKey(const Key('database-search')));
    await tester.pumpAndSettle();
    expect(find.byType(AppSearchField), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == 'Search records',
      ),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextField), 'ana');
    await tester.pumpAndSettle();
    expect(find.byType(RecordRow), findsOneWidget);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.byType(AppSearchField), findsOneWidget);
    expect(state.controller.search, '');
    await tester.tap(find.byKey(const Key('database-search')));
    await tester.pumpAndSettle();
    expect(find.byType(AppSearchField), findsNothing);
    expect(state.controller.search, '');
  });

  testWidgets('card tap opens the record peek; long press is inert', (
    tester,
  ) async {
    final state = await _loaded();
    await _pump(tester, state.controller);
    await tester.tap(find.byKey(const Key('record-card-0')));
    await tester.pumpAndSettle();
    expect(find.byType(AppSheet), findsOneWidget);
    expect(
      find.descendant(of: find.byType(AppSheet), matching: find.text('Ana')),
      findsOneWidget,
    );
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(const Key('record-card-0')));
    await tester.pumpAndSettle();
    expect(find.byType(AppSheet), findsNothing);
  });

  testWidgets('group headers follow controller group order', (tester) async {
    final state = await _loaded();
    state.controller.setView(
      const DatabaseView(id: 'role', name: 'Role', group: 'Role'),
    );
    await _pump(tester, state.controller);
    expect(find.text('Engineer · 2'), findsOneWidget);
    expect(find.text('Designer · 1'), findsOneWidget);
    expect(find.text('No value · 3'), findsOneWidget);
  });

  testWidgets('locked rows show lock and notice banner', (tester) async {
    const notice =
        'Installed pack: Lab storage. These rows are read-only; the pack updates them.';
    final state = await _loaded(
      data: _people(lockedRows: const {2: 'pack'}, notice: notice),
    );
    await _pump(tester, state.controller);
    expect(find.text(notice), findsOneWidget);
    // Read-only columns draw their own lock, so check the flag per card.
    expect(
      [
        for (var i = 0; i < 6; i++)
          tester.widget<RecordRow>(find.byKey(Key('record-card-$i'))).locked,
      ],
      [false, false, true, false, false, false],
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('record-card-2')),
        matching: find.byIcon(Icons.lock),
      ),
      findsWidgets,
    );
  });

  testWidgets('only the locked row has a lock, one of it', (tester) async {
    final state = await _loaded(data: _people(lockedRows: const {2: 'pack'}));
    await _pump(tester, state.controller);

    for (var i = 0; i < 6; i++) {
      expect(
        find.descendant(
          of: find.byKey(Key('record-card-$i')),
          matching: find.byIcon(Icons.lock),
        ),
        i == 2 ? findsOneWidget : findsNothing,
      );
    }
  });

  testWidgets('loading, empty and failed states have the required content', (
    tester,
  ) async {
    final loading = DatabaseController(_Source());
    await _pump(tester, loading);
    expect(find.byType(LoadingIndicator), findsOneWidget);

    final empty = await _loaded(
      data: TableData(
        title: 'People',
        columns: _people().columns,
        rows: const [],
        fixedColumns: true,
      ),
    );
    await _pump(tester, empty.controller);
    expect(find.byType(AppEmptyState), findsOneWidget);
    expect(find.text('No records'), findsOneWidget);

    final failed = await _loaded(failLoad: true);
    await _pump(tester, failed.controller);
    expect(find.byType(AppEmptyState), findsOneWidget);
    expect(
      tester.widget<AppEmptyState>(find.byType(AppEmptyState)).error,
      isTrue,
    );
    expect(find.text('Retry'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(failed.source.loadCalls, 2);
  });

  testWidgets('New floats over the list and is absent without callback', (
    tester,
  ) async {
    final state = await _loaded();
    var calls = 0;
    await _pump(tester, state.controller, onNew: () => calls++);
    expect(find.byKey(const Key('database-new')), findsOneWidget);
    expect(find.text('New'), findsOneWidget);
    expect(find.byIcon(Icons.add), findsOneWidget);
    expect(
      find.ancestor(
        of: find.byKey(const Key('database-new')),
        matching: find.byType(Stack),
      ),
      findsWidgets,
    );
    await tester.tap(find.byKey(const Key('database-new')));
    expect(calls, 1);
    await _pump(tester, state.controller);
    expect(find.byKey(const Key('database-new')), findsNothing);
  });

  testWidgets('no saved views and no gaps: the chip row is not shown (T89)', (
    tester,
  ) async {
    // Every Role is filled, so no automatic "No role" chip turns up.
    final full = _people();
    final state = await _loaded(
      data: TableData(
        title: 'People',
        columns: full.columns,
        rows: [
          for (final r in full.rows) [r[0], r[1], 'Engineer', ...r.skip(3)],
        ],
        fixedColumns: true,
      ),
    );
    await _pump(tester, state.controller);
    expect(find.byKey(const Key('database-chip-all')), findsNothing);
    expect(find.text('All · 6'), findsNothing);
    final store = DatabaseViewStore(_Storage(), 'people');
    await store.load();
    await _pump(tester, state.controller, store: store);
    expect(find.byKey(const Key('database-chip-all')), findsNothing);
  });

  testWidgets('a save snack floats above New and both can be tapped (T84)', (
    tester,
  ) async {
    final state = await _loaded();
    var news = 0;
    await _pump(tester, state.controller, onNew: () => news++);
    await tester.tap(find.byKey(const Key('record-card-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ana@example.org').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('property-edit')), 'a@x.org');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    final snack = find.byType(SnackBar);
    expect(snack, findsOneWidget);
    final listTop = tester
        .getTopLeft(find.byKey(const Key('record-card-0')))
        .dy;
    expect(
      tester.getRect(find.text('Saved 1 change')).bottom,
      lessThanOrEqualTo(
        tester.getRect(find.byKey(const Key('database-new'))).top,
      ),
    );
    await tester.tap(find.byKey(const Key('database-new')));
    expect(news, 1);
    expect(
      tester.getTopLeft(find.byKey(const Key('record-card-0'))).dy,
      listTop,
    );
    await tester.tap(find.text('Undo'));
  });
}
