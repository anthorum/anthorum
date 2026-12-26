// W58.15b: the differences the render compare found against the approved frames.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/table/quick_filters.dart';
import 'package:anthorum_core/table.dart';

const _reason =
    "This row holds a merged cell: edit the table's source to delete it.";

class _Source implements TableSource, RefusingTableSource {
  String? _refusal;
  final saved = <TableChanges>[];

  @override
  String? get lastRefusal => _refusal;

  @override
  Future<TableData> load() async => TableData(
    title: 'Roster',
    columns: const [
      TableColumn('Name', ColumnType.text),
      TableColumn('Role', ColumnType.text),
    ],
    rows: const [
      ['Team A', 'Team B'],
      ['Mara', 'Engineer'],
      ['Ines', 'Designer'],
      ['Total', '2'],
    ],
    fixedRows: const {0: 'Header', 3: 'Footer'},
    namesRow: 1,
    richSources: const {
      2: {1: '#strong[Desi]gner'},
    },
  );

  @override
  Future<SaveResult> save(TableChanges changes) async {
    saved.add(changes);
    _refusal = changes.deleted.isEmpty ? null : _reason;
    return changes.deleted.isEmpty ? SaveResult.saved : SaveResult.failed;
  }

  @override
  Future<String?> saveCopy(TableChanges changes) async => null;

  @override
  TableSettings get settings => const TableSettings();

  @override
  Future<void> saveSettings(TableSettings settings) async {}
}

Future<DatabaseController> _mount(
  WidgetTester tester,
  Size size,
  ViewLayout layout, {
  _Source? source,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final controller = DatabaseController(source ?? _Source());
  await controller.load();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DatabaseScreen(
          controller: controller,
          title: 'Roster',
          icon: Icons.table_chart,
          initialLayout: layout,
          onNew: () {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  testWidgets('the count leaves out header and footer rows', (tester) async {
    await _mount(tester, const Size(400, 800), ViewLayout.cards);
    expect(
      tester.widget<Text>(find.byKey(const Key('database-count'))).data,
      ' · 2',
    );
  });

  testWidgets('header and footer rows are shaded like the names row', (
    tester,
  ) async {
    await _mount(tester, const Size(1280, 800), ViewLayout.table);
    Color? fill(String key) =>
        (tester
                    .widget<DecoratedBox>(
                      find
                          .ancestor(
                            of: find.byKey(Key(key)),
                            matching: find.byType(DecoratedBox),
                          )
                          .first,
                    )
                    .decoration
                as BoxDecoration)
            .color;
    final high = Theme.of(
      tester.element(find.byKey(const Key('grid-header-Name'))),
    ).colorScheme.surfaceContainerHigh;
    expect(fill('grid-header-Name'), high);
    expect(fill('grid-cell-0-0'), high);
    expect(fill('grid-cell-3-0'), high);
    expect(fill('grid-cell-2-0'), isNull);
  });

  testWidgets('a refused row delete closes the sheet and says why', (
    tester,
  ) async {
    await _mount(tester, const Size(400, 800), ViewLayout.cards);
    await tester.tap(find.byKey(const Key('record-card-2')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Delete row'));
    await tester.tap(find.text('Delete row'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete row'), findsNothing);
    expect(find.text(_reason), findsOneWidget);
  });

  test('quick filters leave out header and footer rows', () {
    TableData table(
      List<List<String>> rows, {
      List<TableMerge> merges = const [],
    }) => TableData(
      title: 'Roster',
      columns: const [
        TableColumn('Name', ColumnType.text),
        TableColumn('Role', ColumnType.text),
      ],
      rows: rows,
      fixedRows: const {0: 'Header', 3: 'Footer'},
      namesRow: 1,
      merges: merges,
    );
    final now = DateTime(2026, 12, 3);
    final one = quickFilters(
      table([
        ['Team', ''],
        ['Mara', ''],
        ['Ines', 'Designer'],
        ['Total', ''],
      ]),
      now,
    );
    expect([for (final f in one) '${f.label} · ${f.count}'], ['No role · 1']);
    expect(
      quickFilterRows(
        table([
          ['Team', ''],
          ['Mara', ''],
          ['Ines', 'Designer'],
          ['Total', ''],
        ]),
        one.single,
        now,
      ),
      [1],
    );
    // Only the footer is empty: no chip.
    expect(
      quickFilters(
        table([
          ['Team', 'X'],
          ['Mara', 'Engineer'],
          ['Ines', 'Designer'],
          ['Total', ''],
        ]),
        now,
      ),
      isEmpty,
    );
    // A body cell spans rows: filters are off, so there are no chips.
    expect(
      quickFilters(
        table(
          [
            ['Team', 'X'],
            ['Mara', ''],
            ['Ines', 'Designer'],
            ['Total', ''],
          ],
          merges: const [TableMerge(row: 2, column: 0, rowSpan: 2, colSpan: 1)],
        ),
        now,
      ),
      isEmpty,
    );
  });

  testWidgets('a rich cell opens its Typst source from the record sheet', (
    tester,
  ) async {
    final source = _Source();
    await _mount(
      tester,
      const Size(400, 800),
      ViewLayout.cards,
      source: source,
    );
    await tester.tap(find.byKey(const Key('record-card-2')));
    await tester.pumpAndSettle();
    // The rich value is not a plain text field the user could type over.
    expect(
      find.descendant(
        of: find.byType(TextField),
        matching: find.text('Designer'),
      ),
      findsNothing,
    );
    await tester.tap(find.text('Designer').last);
    await tester.pumpAndSettle();
    expect(find.text('Edit as Typst'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('rich-cell-field')))
          .controller!
          .text,
      '#strong[Desi]gner',
    );
    await tester.enterText(
      find.byKey(const Key('rich-cell-field')),
      '#strong[Desi]gners',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Edit as Typst'), findsNothing);
    expect(source.saved.last.edited[2]?[1], '#strong[Desi]gners');
    // The sheet follows the reloaded table and stays open.
    expect(find.text('Delete row'), findsOneWidget);
  });

  testWidgets(
    'the Board leaves out header and footer rows; a merged group cell does not move',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = DatabaseController(_Board());
      await controller.load();
      controller.setView(
        const DatabaseView(
          id: 'all',
          name: 'All',
          layout: ViewLayout.board,
          group: 'Role',
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DatabaseScreen(
              controller: controller,
              title: 'Roster',
              icon: Icons.table_chart,
              initialLayout: ViewLayout.board,
              onNew: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Finder card(int row) => find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            RegExp(
              '^board-card-.*-$row\$',
            ).hasMatch((w.key! as ValueKey<String>).value),
      );
      expect(card(0), findsNothing); // header row
      expect(card(4), findsNothing); // footer row
      for (final row in [1, 2, 3]) {
        expect(card(row), findsOneWidget);
      }
      bool draggable(int row) => find
          .ancestor(
            of: card(row),
            matching: find.byWidgetPredicate((w) => w is LongPressDraggable),
          )
          .evaluate()
          .isNotEmpty;
      expect(draggable(1), isFalse); // Role spans rows 1 and 2
      expect(draggable(2), isFalse);
      expect(draggable(3), isTrue);
    },
  );
}

class _Board implements TableSource {
  @override
  Future<TableData> load() async => TableData(
    title: 'Roster',
    columns: const [
      TableColumn('Name', ColumnType.text),
      TableColumn('Role', ColumnType.text),
    ],
    rows: const [
      ['Team A', 'Team B'],
      ['Mara', 'Engineer'],
      ['Ines', 'Engineer'],
      ['Jun', 'Designer'],
      ['Total', '3'],
    ],
    fixedRows: const {0: 'Header', 4: 'Footer'},
    namesRow: 1,
    // Grid rows: 0 header, 1 names, 2 Mara, 3 Ines: Role spans Mara and Ines.
    merges: const [TableMerge(row: 2, column: 1, rowSpan: 2, colSpan: 1)],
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
