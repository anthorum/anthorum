import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/database_controller.dart';
import 'package:anthorum/table/database_screen.dart';
import 'package:anthorum/table/record_peek.dart';
import 'package:anthorum_core/table.dart';

const _columns = [
  TableColumn('Name', ColumnType.text),
  TableColumn('Email', ColumnType.email),
  TableColumn('Role', ColumnType.select, options: ['Engineer', 'Designer']),
];
const _rows = [
  ['Mara', 'mara@example.org', 'Engineer'],
  ['Teo', 'teo@example.org', 'Designer'],
  ['Ines', 'ines@example.org', 'Engineer'],
];

class _Source implements TableSource {
  @override
  Future<TableData> load() async => TableData(
    title: 'People',
    columns: _columns,
    rows: _rows,
    rowPaths: const ['mara.typ', 'teo.typ', 'ines.typ'],
    fixedColumns: true,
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

final _panel = find.byKey(const Key('record-side-panel'));
void _expectPanelHasNoNavigation() {
  expect(
    find.descendant(of: _panel, matching: find.byTooltip('Previous record')),
    findsNothing,
  );
  expect(
    find.descendant(of: _panel, matching: find.byTooltip('Next record')),
    findsNothing,
  );
}

void main() {
  testWidgets(
    'side panel omits navigation before and after showing another row',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = DatabaseController(_Source());
      await controller.load();
      final key = GlobalKey<RecordSidePanelState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => RecordSidePanel(
                key: key,
                controller: controller,
                row: 0,
                snackContext: context,
                onClose: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(_panel, findsOneWidget);
      expect(find.byKey(const Key('record-side-close')), findsOneWidget);
      _expectPanelHasNoNavigation();

      await key.currentState!.show(1);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: _panel, matching: find.text('Teo')),
        findsOneWidget,
      );
      _expectPanelHasNoNavigation();
    },
  );

  testWidgets('record peek sheet retains previous and next navigation', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = DatabaseController(_Source());
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showRecordPeek(context, controller: controller, row: 1),
              child: const Text('Open record'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open record'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Previous record'), findsOneWidget);
    expect(find.byTooltip('Next record'), findsOneWidget);
  });

  testWidgets('tapping a database cell opens a side panel without navigation', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = DatabaseController(_Source());
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DatabaseScreen(
            controller: controller,
            title: 'People',
            icon: Icons.people,
            initialLayout: ViewLayout.table,
            onNew: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('grid-cell-0-0')));
    await tester.pumpAndSettle();

    expect(_panel, findsOneWidget);
    _expectPanelHasNoNavigation();
  });
}
