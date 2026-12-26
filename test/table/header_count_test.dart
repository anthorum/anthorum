import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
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

Future<DatabaseController> _controller() async {
  final controller = DatabaseController(_Source(), clock: () => _now);
  await controller.load();
  addTearDown(controller.dispose);
  return controller;
}

Future<void> _pump(WidgetTester tester, DatabaseController controller) async {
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
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder get _count => find.byKey(const Key('database-count'));

String _countText(WidgetTester tester) => tester.widget<Text>(_count).data!;

void main() {
  testWidgets('count shows total when no filter narrows the rows', (
    tester,
  ) async {
    await _pump(tester, await _controller());
    expect(_countText(tester), ' · 3');
  });

  testWidgets('automatic organization chip count follows shown rows', (
    tester,
  ) async {
    await _pump(tester, await _controller());
    final chip = find.byKey(const Key('quick-chip-organization'));

    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(_countText(tester), ' · 2 of 3');

    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(_countText(tester), ' · 3');
  });

  testWidgets('search count follows shown rows and resets when cleared', (
    tester,
  ) async {
    await _pump(tester, await _controller());
    await tester.tap(find.byKey(const Key('database-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'ada');
    await tester.pumpAndSettle();
    expect(_countText(tester), ' · 1 of 3');

    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    expect(_countText(tester), ' · 3');
  });

  testWidgets('saved view count follows shown rows', (tester) async {
    final controller = await _controller();
    await _pump(tester, controller);
    controller.setView(
      const DatabaseView(
        id: 'f',
        name: 'F',
        filter: FilterCondition('Name', FilterOp.equals, 'Bo'),
      ),
    );
    await tester.pumpAndSettle();
    expect(_countText(tester), ' · 1 of 3');
  });

  testWidgets('links-to preset count follows shown rows', (tester) async {
    final controller = await _controller();
    controller.showLinksTo('organization', 'org');
    await _pump(tester, controller);
    expect(_countText(tester), ' · 1 of 3');
  });

  testWidgets('view count omits total when all or no rows match', (
    tester,
  ) async {
    final controller = await _controller();
    await _pump(tester, controller);

    controller.setView(
      const DatabaseView(
        id: 'all-matching',
        name: 'All matching',
        filter: FilterCondition('Name', FilterOp.isNotEmpty),
      ),
    );
    await tester.pumpAndSettle();
    expect(_countText(tester), ' · 3');

    controller.setView(
      const DatabaseView(
        id: 'none-matching',
        name: 'None matching',
        filter: FilterCondition('Name', FilterOp.equals, 'zz'),
      ),
    );
    await tester.pumpAndSettle();
    expect(_countText(tester), ' · 0 of 3');
  });

  testWidgets('count remains one line with the title medium variant style', (
    tester,
  ) async {
    await _pump(tester, await _controller());
    final count = tester.widget<Text>(_count);
    final theme = Theme.of(tester.element(_count));
    expect(count.maxLines, 1);
    expect(
      count.style,
      theme.textTheme.titleMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  });
}
