import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/database_controller.dart';
import 'package:anthorum/table/display_sheet.dart';
import 'package:anthorum/widgets/app_icons.dart';
import 'package:anthorum/widgets/ds/app_sheet.dart';
import 'package:anthorum_core/table.dart';

class _Source implements TableSource {
  @override
  Future<TableData> load() async => const TableData(
    title: 'People',
    columns: [
      TableColumn('Name', ColumnType.text),
      TableColumn('Organization', ColumnType.entity),
      TableColumn('Email', ColumnType.email),
      TableColumn('Role', ColumnType.select, options: ['Engineer', 'Designer']),
    ],
    rows: [
      ['Ada', '', '', 'Engineer'],
      ['Bo', '[[org|Northwind]]', 'bo@example.org', 'Designer'],
      ['Cal', '', '', ''],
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

Future<DatabaseController> _controller({bool filtered = false}) async {
  final controller = DatabaseController(_Source());
  await controller.load();
  if (filtered) {
    controller.setView(
      viewWith(
        controller.view,
        filter: const FilterCondition('Role', FilterOp.equals, 'Engineer'),
      ),
    );
  }
  addTearDown(controller.dispose);
  return controller;
}

Future<void> _pump(
  WidgetTester tester,
  DatabaseController controller, {
  ViewLayout layout = ViewLayout.cards,
  Future<bool> Function(Set<String>)? onQuickFilters,
}) async {
  tester.view.physicalSize = const Size(800, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDisplaySheet(
              context,
              controller: controller,
              layout: layout,
              onLayout: (_) {},
              onQuickFilters: onQuickFilters,
            ),
            child: const Text('Open display'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open display'));
  await tester.pumpAndSettle();
}

Finder _inSheetText(String text) =>
    find.descendant(of: find.byType(AppSheet), matching: find.text(text));

Finder _section(String text) => _inSheetText(text);

Finder _inSheetTextContaining(String text) => find.descendant(
  of: find.byType(AppSheet),
  matching: find.textContaining(text),
);

Finder _tileContaining(String text) => find.ancestor(
  of: _inSheetTextContaining(text),
  matching: find.byWidgetPredicate((widget) => widget is ListTile),
);

void _expectLeadingIcon(WidgetTester tester, String title, IconData icon) {
  final titleFinder = _inSheetTextContaining(title);
  final tile = find
      .ancestor(
        of: titleFinder,
        matching: find.byWidgetPredicate((widget) => widget is ListTile),
      )
      .first;
  expect(
    find.descendant(
      of: tile,
      matching: find.byWidgetPredicate(
        (widget) => widget is Icon && widget.icon == icon,
      ),
    ),
    findsOneWidget,
  );
}

void main() {
  testWidgets('Layout label is above layout switch and Fields', (tester) async {
    await _pump(tester, await _controller());
    final layout = _section('Layout');
    final toggle = find.descendant(
      of: find.byType(AppSheet),
      matching: find.byType(SegmentedButton<ViewLayout>),
    );
    expect(tester.getCenter(layout).dy, lessThan(tester.getCenter(toggle).dy));
    expect(
      tester.getCenter(toggle).dy,
      lessThan(tester.getCenter(_section('Fields')).dy),
    );
  });

  testWidgets('section labels use the compact muted label style', (
    tester,
  ) async {
    await _pump(tester, await _controller(), layout: ViewLayout.table);
    for (final label in [
      'Layout',
      'Fields',
      'Filter',
      'Sort and group',
      'Row height',
    ]) {
      final finder = _section(label);
      final text = tester.widget<Text>(finder);
      final theme = Theme.of(tester.element(finder));
      expect(
        text.style?.fontSize,
        theme.textTheme.labelMedium!.fontSize,
        reason: label,
      );
      expect(
        text.style?.color,
        theme.colorScheme.onSurfaceVariant,
        reason: label,
      );
    }
  });

  testWidgets('section dividers separate their labels and previous rows', (
    tester,
  ) async {
    await _pump(tester, await _controller());
    final sheet = find.byType(AppSheet);
    final fieldsDivider = find.descendant(
      of: sheet,
      matching: find.byKey(const Key('display-divider-fields')),
    );
    final filterDivider = find.descendant(
      of: sheet,
      matching: find.byKey(const Key('display-divider-filter')),
    );
    final sortDivider = find.descendant(
      of: sheet,
      matching: find.byKey(const Key('display-divider-sort')),
    );
    for (final divider in [fieldsDivider, filterDivider, sortDivider]) {
      expect(divider, findsOneWidget);
      expect(tester.widget(divider).runtimeType, Divider);
    }
    expect(find.byKey(const Key('display-divider-layout')), findsNothing);
    expect(
      tester.getCenter(fieldsDivider).dy,
      greaterThan(tester.getCenter(_inSheetText('Board')).dy),
    );
    expect(
      tester.getCenter(fieldsDivider).dy,
      lessThan(tester.getCenter(_section('Fields')).dy),
    );
    expect(
      tester.getCenter(filterDivider).dy,
      greaterThan(tester.getCenter(_inSheetText('Email')).dy),
    );
    expect(
      tester.getCenter(filterDivider).dy,
      lessThan(tester.getCenter(_section('Filter')).dy),
    );
    expect(
      tester.getCenter(sortDivider).dy,
      greaterThan(tester.getCenter(_inSheetText('Add filter')).dy),
    );
    expect(
      tester.getCenter(sortDivider).dy,
      lessThan(tester.getCenter(_section('Sort and group')).dy),
    );
  });

  testWidgets('Table row height and quick filters have section dividers', (
    tester,
  ) async {
    await _pump(
      tester,
      await _controller(),
      layout: ViewLayout.table,
      onQuickFilters: (_) async => true,
    );
    final rowDivider = find.byKey(const Key('display-divider-rows'));
    final quickDivider = find.byKey(const Key('display-divider-quick'));
    expect(rowDivider, findsOneWidget);
    expect(quickDivider, findsOneWidget);
    expect(tester.widget(rowDivider).runtimeType, Divider);
    expect(tester.widget(quickDivider).runtimeType, Divider);
    expect(
      tester.getCenter(rowDivider).dy,
      lessThan(tester.getCenter(_section('Row height')).dy),
    );
    expect(
      tester.getCenter(quickDivider).dy,
      greaterThan(tester.getCenter(_inSheetText('Group by: None')).dy),
    );
  });

  testWidgets('filter, sort and group rows have leading icons', (tester) async {
    await _pump(tester, await _controller(filtered: true));
    _expectLeadingIcon(tester, 'Role is Engineer', Icons.filter_list);
    _expectLeadingIcon(tester, 'Sort: ', Icons.sort);
    _expectLeadingIcon(tester, 'Group by: None', AppIcons.folder);
    expect(_tileContaining('Sort: '), findsOneWidget);
  });

  testWidgets('custom filter row has a filter icon', (tester) async {
    final controller = await _controller();
    controller.setView(
      viewWith(
        controller.view,
        filter: const FilterGroup([
          FilterCondition('Role', FilterOp.equals, 'Engineer'),
          FilterCondition('Role', FilterOp.equals, 'Designer'),
        ], any: true),
      ),
    );
    await _pump(tester, controller);
    _expectLeadingIcon(tester, 'Custom filter', Icons.filter_list);
  });

  testWidgets('switch spans sheet content and fields keep 48 dp targets', (
    tester,
  ) async {
    await _pump(tester, await _controller());
    final sheet = find.byType(AppSheet);
    final toggle = find.descendant(
      of: sheet,
      matching: find.byType(SegmentedButton<ViewLayout>),
    );
    final sheetRect = tester.getRect(sheet);
    final toggleRect = tester.getRect(toggle);
    expect(toggleRect.width, sheetRect.width - 32);
    expect(toggleRect.left, sheetRect.left + 16);
    expect(_inSheetText('Add filter'), findsOneWidget);
    final emailSwitch = find.descendant(
      of: sheet,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is SwitchListTile &&
            widget.title is Text &&
            (widget.title as Text).data == 'Email',
      ),
    );
    expect(emailSwitch, findsOneWidget);
    expect(tester.getSize(emailSwitch).height, greaterThanOrEqualTo(48));
  });
}
