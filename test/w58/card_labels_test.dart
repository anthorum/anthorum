import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/database_controller.dart';
import 'package:anthorum/table/database_screen.dart';
import 'package:anthorum/widgets/ds/record_card.dart';
import 'package:anthorum_core/table.dart';

const _columns = [
  TableColumn('Name', ColumnType.text),
  TableColumn('Qty', ColumnType.text),
];

class _Source implements TableSource {
  @override
  Future<TableData> load() async => TableData(
    title: 'Inventory',
    columns: _columns,
    rows: const [
      ['Team A', 'Team B'],
      ['apples', '3'],
      ['Total', '8'],
    ],
    fixedRows: const {0: 'Header', 2: 'Footer'},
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

void main() {
  testWidgets('a record card label is above its title in labelSmall style', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: RecordCard(label: 'Footer', title: 'Total', fields: []),
        ),
      ),
    );

    final label = find.byKey(const Key('record-card-label'));
    final labelWidget = tester.widget<Text>(label);
    final theme = Theme.of(tester.element(label));
    expect(find.text('Footer'), findsOneWidget);
    expect(
      tester.getTopLeft(label).dy,
      lessThan(tester.getTopLeft(find.text('Total')).dy),
    );
    expect(labelWidget.style?.fontSize, theme.textTheme.labelSmall?.fontSize);
    expect(labelWidget.style?.color, theme.colorScheme.onSurfaceVariant);
  });

  testWidgets('an unlabeled card has no label and keeps its height', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              SizedBox(
                key: Key('without-label'),
                child: RecordCard(title: 'One', fields: []),
              ),
              SizedBox(
                key: Key('with-null-label'),
                child: RecordCard(label: null, title: 'Two', fields: []),
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.byKey(const Key('record-card-label')), findsNothing);
    expect(
      tester.getSize(find.byKey(const Key('without-label'))).height,
      tester.getSize(find.byKey(const Key('with-null-label'))).height,
    );
  });

  testWidgets('fixed header and footer rows label only their cards', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = DatabaseController(_Source());
    await controller.load();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DatabaseScreen(
            controller: controller,
            title: 'Inventory',
            icon: Icons.table_chart,
            initialLayout: ViewLayout.cards,
            onNew: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byKey(const Key('record-card-0')),
        matching: find.text('Header'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('record-card-2')),
        matching: find.text('Footer'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('record-card-1')),
        matching: find.byKey(const Key('record-card-label')),
      ),
      findsNothing,
    );
  });
}
