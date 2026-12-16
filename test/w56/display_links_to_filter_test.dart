import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/database_controller.dart';
import 'package:anthorum/table/database_screen.dart';
import 'package:anthorum/table/display_sheet.dart';
import 'package:anthorum/table/record_peek.dart' show PickRelation;
import 'package:anthorum/widgets/ds/app_sheet.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart' show NoteRef;

class _Source implements TableSource {
  @override
  Future<TableData> load() async => const TableData(
    title: 'People',
    columns: [
      TableColumn('Name', ColumnType.text),
      TableColumn(
        'organization',
        ColumnType.entity,
        label: 'Organization',
        range: 'organization',
      ),
    ],
    rows: [
      ['Ana', '[[o1|Northwind Labs]]'],
      ['Bo', '[[o2|Quill Guild]]'],
      ['Cal', ''],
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

class _Picker {
  final calls = <({TableColumn column, String cell})>[];
  final allowCreates = <bool>[];
  NoteRef? result = const NoteRef(
    id: 'o2',
    path: 'o2.typ',
    title: 'Quill Guild',
    kind: 'organization',
    outgoingLinks: [],
  );

  Future<NoteRef?> call(
    BuildContext context,
    TableColumn column,
    String cell, {
    Rect? anchor,
    String? rowPath,
    bool allowCreate = true,
  }) async {
    allowCreates.add(allowCreate);
    calls.add((column: column, cell: cell));
    return result;
  }

  PickRelation get pick => call;
}

Future<DatabaseController> _controller() async {
  final controller = DatabaseController(_Source());
  await controller.load();
  addTearDown(controller.dispose);
  return controller;
}

Finder _sheetText(String text) =>
    find.descendant(of: find.byType(AppSheet).last, matching: find.text(text));

Future<void> _openSheet(
  WidgetTester tester,
  DatabaseController controller, {
  PickRelation? pickRelation,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDisplaySheet(
              context,
              controller: controller,
              layout: ViewLayout.table,
              onLayout: (_) {},
              pickRelation: pickRelation,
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

Future<void> _openOperatorChoices(WidgetTester tester) async {
  await tester.tap(_sheetText('Add filter'));
  await tester.pumpAndSettle();
  await tester.tap(_sheetText('Organization'));
  await tester.pumpAndSettle();
}

Future<void> _addLinksTo(WidgetTester tester) async {
  await _openOperatorChoices(tester);
  await tester.tap(_sheetText('links to'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('entity operator choices put links to first with a picker', (
    tester,
  ) async {
    final controller = await _controller();
    await _openSheet(tester, controller, pickRelation: _Picker().pick);
    await _openOperatorChoices(tester);

    expect(
      tester
          .widgetList<ListTile>(
            find.descendant(
              of: find.byType(AppSheet).last,
              matching: find.byType(ListTile),
            ),
          )
          .map((tile) => (tile.title! as Text).data),
      ['links to', 'contains', 'is', 'is empty', 'is not empty'],
    );
  });

  testWidgets('links to picks a note and filters the matching row', (
    tester,
  ) async {
    final controller = await _controller();
    final picker = _Picker();
    await _openSheet(tester, controller, pickRelation: picker.pick);
    await _addLinksTo(tester);

    expect(picker.calls, hasLength(1));
    expect(picker.calls.single.column.name, 'organization');
    expect(picker.calls.single.cell, '');
    expect(picker.allowCreates, [false]);
    expect(
      controller.view.filter!.toJson(),
      const FilterCondition('organization', FilterOp.linksTo, 'o2').toJson(),
    );
    expect(_sheetText('Organization links to Quill Guild'), findsOneWidget);
    expect(controller.rows, [1]);
  });

  testWidgets('cancelled relation pick leaves the filter unchanged', (
    tester,
  ) async {
    final controller = await _controller();
    final picker = _Picker()..result = null;
    await _openSheet(tester, controller, pickRelation: picker.pick);
    await _addLinksTo(tester);

    expect(picker.calls, hasLength(1));
    expect(controller.view.filter, isNull);
    expect(controller.rows, [0, 1, 2]);
  });

  testWidgets('entity operator choices omit links to without a picker', (
    tester,
  ) async {
    final controller = await _controller();
    await _openSheet(tester, controller);
    await _openOperatorChoices(tester);

    expect(
      tester
          .widgetList<ListTile>(
            find.descendant(
              of: find.byType(AppSheet).last,
              matching: find.byType(ListTile),
            ),
          )
          .map((tile) => (tile.title! as Text).data),
      ['contains', 'is', 'is empty', 'is not empty'],
    );
  });

  testWidgets('removing the links to condition restores all rows', (
    tester,
  ) async {
    final controller = await _controller();
    await _openSheet(tester, controller, pickRelation: _Picker().pick);
    await _addLinksTo(tester);
    await tester.tap(find.byTooltip('Remove filter'));
    await tester.pumpAndSettle();

    expect(controller.rows, [0, 1, 2]);
  });

  testWidgets('DatabaseScreen gives its picker to the Display sheet', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = await _controller();
    final picker = _Picker();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DatabaseScreen(
            controller: controller,
            title: 'People',
            icon: Icons.people,
            pickRelation: picker.pick,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('database-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Display…').last);
    await tester.pumpAndSettle();
    await _addLinksTo(tester);

    expect(picker.calls, hasLength(1));
    expect(picker.calls.single.column.name, 'organization');
    expect(
      controller.view.filter!.toJson(),
      const FilterCondition('organization', FilterOp.linksTo, 'o2').toJson(),
    );
    expect(_sheetText('Organization links to Quill Guild'), findsOneWidget);
    expect(controller.rows, [1]);
  });
}
