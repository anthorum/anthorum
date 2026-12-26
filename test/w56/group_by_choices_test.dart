import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/table/display_sheet.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_core/table.dart';

import '../support/filter_editor.dart';

class _Source implements TableSource {
  const _Source({this.onlyTitle = false});

  final bool onlyTitle;

  @override
  Future<TableData> load() async => TableData(
    title: 'People',
    columns: [
      const TableColumn('Name', ColumnType.text),
      if (!onlyTitle) ...[
        const TableColumn(
          'Role',
          ColumnType.select,
          options: ['Engineer', 'Designer', 'Advisor'],
        ),
        const TableColumn('Note', ColumnType.text),
      ],
    ],
    rows: [
      if (onlyTitle)
        ['Ana']
      else ...[
        ['Ana', 'Engineer', 'n1'],
        ['Bo', 'Designer', 'n2'],
        ['Cal', '', 'n3'],
      ],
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

Future<DatabaseController> _controller({bool onlyTitle = false}) async {
  final controller = DatabaseController(_Source(onlyTitle: onlyTitle));
  await controller.load();
  addTearDown(controller.dispose);
  return controller;
}

Future<void> _pump(
  WidgetTester tester,
  DatabaseController controller, {
  ViewLayout? layout,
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

Future<void> _tapText(WidgetTester tester, String text) async {
  await tester.tap(find.text(text).last);
  await tester.pumpAndSettle();
}

Future<void> _openDisplay(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('database-more')));
  await tester.pumpAndSettle();
  await _tapText(tester, 'Display…');
}

Finder _inLastSheet(String text) =>
    find.descendant(of: find.byType(AppSheet).last, matching: find.text(text));

List<String> _choiceTitles(WidgetTester tester) => [
  for (final tile in tester.widgetList<ListTile>(
    find.descendant(
      of: find.byType(AppSheet).last,
      matching: find.byType(ListTile),
    ),
  ))
    (tile.title! as Text).data!,
];

void main() {
  testWidgets('Display group choices omit the title column', (tester) async {
    await _pump(tester, await _controller());
    await _openDisplay(tester);
    await _tapText(tester, 'Group by: None');

    expect(menuLabels(tester), ['None', 'Role', 'Note']);
    expect(_inLastSheet('Name'), findsNothing);
  });

  testWidgets('Board group choices omit the title column', (tester) async {
    await _pump(tester, await _controller(), layout: ViewLayout.board);
    await _tapText(tester, 'Group by…');

    expect(_choiceTitles(tester), ['None', 'Role', 'Note']);
    expect(_inLastSheet('Name'), findsNothing);
  });

  testWidgets('selection maps correctly after skipping the title column', (
    tester,
  ) async {
    final controller = await _controller();
    await _pump(tester, controller);

    await _openDisplay(tester);
    await _tapText(tester, 'Group by: None');
    await _tapText(tester, 'Note');
    expect(controller.view.group, 'Note');

    await _tapText(tester, 'Group by: Note');
    await _tapText(tester, 'Role');
    expect(controller.view.group, 'Role');

    await _tapText(tester, 'Group by: Role');
    await _tapText(tester, 'None');
    expect(controller.view.group, isNull);
  });

  testWidgets('a saved title group has no selected choice and can be cleared', (
    tester,
  ) async {
    final controller = await _controller();
    controller.setView(viewWith(controller.view, group: 'Name'));
    await _pump(tester, controller);

    await _openDisplay(tester);
    expect(find.text('Group by: Name'), findsOneWidget);
    expect(find.text('Ana'), findsOneWidget);
    expect(find.text('Bo'), findsOneWidget);
    await _tapText(tester, 'Group by: Name');

    final items = tester.widgetList<MenuItemButton>(
      find.byType(MenuItemButton),
    );
    expect(items, isNotEmpty);
    expect(items.every((item) => item.trailingIcon == null), isTrue);
    await _tapText(tester, 'None');
    expect(controller.view.group, isNull);

    // The mark follows a choice that is offered.
    await _tapText(tester, 'Group by: None');
    expect(
      tester.widget<MenuItemButton>(menuItem('None')).trailingIcon,
      isNotNull,
    );
  });

  testWidgets('a title-only table offers None as its only group choice', (
    tester,
  ) async {
    await _pump(tester, await _controller(onlyTitle: true));
    await _openDisplay(tester);
    await _tapText(tester, 'Group by: None');

    expect(menuLabels(tester), ['None']);
    expect(_inLastSheet('Name'), findsNothing);
  });
}
