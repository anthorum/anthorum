import 'package:anthorum_ui/table/database_board.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/table/display_sheet.dart';
import 'package:anthorum_ui/ds/property_field.dart';
import 'package:anthorum_core/table.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/choose_layout.dart';
import '../support/filter_editor.dart';

const _count = 26000;

class _Source implements TableSource {
  @override
  Future<TableData> load() async => TableData(
    title: 'Notes',
    columns: [
      const TableColumn('Name', ColumnType.text),
      TableColumn(
        'aka',
        ColumnType.multiSelect,
        options: [for (var i = 0; i < _count; i++) 'Name $i'],
      ),
      const TableColumn('Day', ColumnType.date),
    ],
    rows: [
      for (var i = 0; i < _count; i++)
        [
          'Note $i',
          'Name $i',
          DateTime.utc(
            1950,
          ).add(Duration(days: i)).toIso8601String().substring(0, 10),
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

/// A field with a value per note (P30, 26,000 other names) froze the app and
/// Android closed it: only what is in view may be built.
void main() {
  final values = [for (var i = 0; i < _count; i++) 'Name $i'];

  testWidgets('a board builds only the columns in view', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DatabaseBoard(
            data: TableData(
              title: 'Notes',
              columns: const [TableColumn('Name', ColumnType.text)],
              rows: [
                for (final value in values) [value],
              ],
            ),
            groups: [
              for (final (i, value) in values.indexed) RowGroup(value, [i]),
            ],
            fields: const [],
            onOpen: (_) {},
          ),
        ),
      ),
    );
    final columns = find.byWidgetPredicate(
      (w) => '${w.key}'.contains('board-column-'),
      skipOffstage: false,
    );
    expect(columns.evaluate().length, inInclusiveRange(1, 6));
  });

  testWidgets('a menu shows the first of many values, others are typed', (
    tester,
  ) async {
    String? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => picked = await pickSelectOption(
                context,
                TableColumn('aka', ColumnType.multiSelect, options: values),
                RelativeRect.fill,
              ),
              child: const Text('Choose'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    expect(
      find.byType(PopupMenuItem<int>, skipOffstage: false).evaluate().length,
      kMostValues + 2,
    );
    await tester.ensureVisible(find.text('New value…', skipOffstage: false));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New value…'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Name 25999');
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(picked, 'Name 25999');
  });

  // The phone kept the view, so every later start went into it again.
  for (final layout in ViewLayout.values) {
    for (final field in ['aka', 'Day']) {
      testWidgets('opens on a kept ${layout.name} view grouped by $field', (
        tester,
      ) async {
        final controller = DatabaseController(_Source());
        await controller.load();
        addTearDown(controller.dispose);
        controller.setView(viewWith(controller.view, group: field));
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: DatabaseScreen(
                controller: controller,
                title: 'Notes',
                icon: Icons.notes,
                initialLayout: layout,
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(tester.allElements.length, lessThan(8000));
      });
    }
  }

  testWidgets('a filter finds one of many values', (tester) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = DatabaseController(_Source());
    await controller.load();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DatabaseScreen(
            controller: controller,
            title: 'Notes',
            icon: Icons.notes,
            initialLayout: ViewLayout.table,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await openDisplayByIcon(tester);
    await startFilter(tester, 'aka', 'is any of');
    expect(
      find.byType(FilterChip, skipOffstage: false).evaluate().length,
      kMostValues,
    );
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('find-value-aka')),
        matching: find.byType(TextField),
      ),
      'name 25999',
    );
    await tester.pumpAndSettle();
    await tapFilterChip(tester, 'Name 25999');
    expect(controller.rows, [25999]);
  });
}
