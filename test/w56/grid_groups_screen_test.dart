import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/table/display_sheet.dart';
import 'package:anthorum_ui/table/table_grid.dart';
import 'package:anthorum_core/table.dart';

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

Future<DatabaseController> _controller({bool grouped = false}) async {
  final controller = DatabaseController(_Source());
  await controller.load();
  addTearDown(controller.dispose);
  if (grouped) controller.setView(viewWith(controller.view, group: 'Role'));
  return controller;
}

Future<void> _pump(
  WidgetTester tester,
  DatabaseController controller, {
  ViewLayout layout = ViewLayout.table,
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
          initialLayout: layout,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _groupKeys() => find.byWidgetPredicate(
  (widget) =>
      widget.key is ValueKey<String> &&
      (widget.key! as ValueKey<String>).value.startsWith('grid-group-'),
);

void main() {
  testWidgets('Table passes the view groups to the grid', (tester) async {
    await _pump(tester, await _controller(grouped: true));

    final labels = ['Engineer · 1', 'Designer · 1', 'No value · 1'];
    for (var i = 0; i < labels.length; i++) {
      final header = find.byKey(Key('grid-group-$i'));
      expect(header, findsOneWidget);
      expect(
        find.descendant(of: header, matching: find.text(labels[i])),
        findsOneWidget,
      );
    }
    expect(tester.widget<TableGrid>(find.byType(TableGrid)).groups, isNotNull);
  });

  testWidgets('Table has no groups without a group field', (tester) async {
    await _pump(tester, await _controller());

    expect(_groupKeys(), findsNothing);
    expect(tester.widget<TableGrid>(find.byType(TableGrid)).groups, isNull);
  });

  testWidgets('Table groups reflect search results', (tester) async {
    await _pump(tester, await _controller(grouped: true));
    await tester.tap(find.byKey(const Key('database-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'ana');
    await tester.pumpAndSettle();

    expect(_groupKeys(), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('grid-group-0')),
        matching: find.text('Engineer · 1'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('Cards retains the grouped heading', (tester) async {
    await _pump(
      tester,
      await _controller(grouped: true),
      layout: ViewLayout.cards,
    );

    expect(find.text('Engineer · 1'), findsOneWidget);
    expect(find.byType(TableGrid), findsNothing);
  });

  testWidgets('Board shows the board instead of the grid', (tester) async {
    await _pump(
      tester,
      await _controller(grouped: true),
      layout: ViewLayout.board,
    );

    expect(find.byKey(const Key('database-board')), findsOneWidget);
    expect(find.byType(TableGrid), findsNothing);
  });

  testWidgets('tapping Bo opens the record', (tester) async {
    await _pump(tester, await _controller(grouped: true));
    await tester.tap(find.byKey(const Key('grid-cell-1-0')));
    await tester.pumpAndSettle();

    expect(find.text('Bo'), findsAtLeastNWidgets(2));
  });
}
