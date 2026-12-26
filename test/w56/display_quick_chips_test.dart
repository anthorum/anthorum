import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/display_sheet.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_core/table.dart';

final _now = DateTime.utc(2026, 12, 2);

class _Source implements TableSource {
  _Source({this.withAutomaticChips = true});
  final bool withAutomaticChips;

  @override
  Future<TableData> load() async => TableData(
    title: 'People',
    columns: withAutomaticChips
        ? const [
            TableColumn('Name', ColumnType.text),
            TableColumn(
              'organization',
              ColumnType.entity,
              label: 'Organization',
            ),
            TableColumn('Email', ColumnType.email),
          ]
        : const [TableColumn('Name', ColumnType.text)],
    rows: withAutomaticChips
        ? const [
            ['Ada', '', ''],
            ['Bo', '[[org|Northwind]]', 'bo@example.org'],
            ['Cal', '', 'cal@example.org'],
          ]
        : const [
            ['Ada'],
            ['Bo'],
          ],
    rowModified: withAutomaticChips
        ? [
            _now.subtract(const Duration(days: 1)).millisecondsSinceEpoch,
            null,
            null,
          ]
        : const [null, null],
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

Finder _sheetText(String text) =>
    find.descendant(of: find.byType(AppSheet), matching: find.text(text));

Finder _switch(String id) => find.byKey(Key('quick-switch-$id'));

Future<DatabaseController> _controller({bool withAutomaticChips = true}) async {
  final controller = DatabaseController(
    _Source(withAutomaticChips: withAutomaticChips),
    clock: () => _now,
  );
  await controller.load();
  return controller;
}

Future<void> _openSheet(
  WidgetTester tester,
  DatabaseController controller, {
  Set<String> hiddenQuickFilters = const {},
  Future<bool> Function(Set<String> hidden)? onQuickFilters,
  Future<void> Function(DatabaseView view)? onSaveAsView,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDisplaySheet(
              context,
              controller: controller,
              layout: ViewLayout.cards,
              onLayout: (_) {},
              onSaveAsView: onSaveAsView,
              hiddenQuickFilters: hiddenQuickFilters,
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

void main() {
  testWidgets('shows quick filter switches in the display sheet', (
    tester,
  ) async {
    final controller = await _controller();
    addTearDown(controller.dispose);
    await _openSheet(
      tester,
      controller,
      onQuickFilters: (_) async => true,
      onSaveAsView: (_) async {},
    );

    expect(_sheetText('Quick filters'), findsOneWidget);
    final switches = [
      _switch('recent'),
      _switch('organization'),
      _switch('Email'),
    ];
    final titles = ['Recent', 'No organization', 'No email'];
    for (var i = 0; i < switches.length; i++) {
      expect(switches[i], findsOneWidget);
      expect(
        find.descendant(of: switches[i], matching: find.text(titles[i])),
        findsOneWidget,
      );
      expect(tester.widget<SwitchListTile>(switches[i]).value, isTrue);
    }
    expect(_sheetText('Recent · 1'), findsNothing);
    expect(_sheetText('No organization · 2'), findsNothing);
    expect(_sheetText('No email · 1'), findsNothing);
    expect(
      tester.getTopLeft(_sheetText('Quick filters')).dy,
      greaterThan(tester.getTopLeft(_sheetText('Group by: None')).dy),
    );
    expect(
      tester.getTopLeft(_sheetText('Quick filters')).dy,
      lessThan(tester.getTopLeft(_sheetText('Save as view')).dy),
    );
  });

  testWidgets('initial hidden quick filter switch is off', (tester) async {
    final controller = await _controller();
    addTearDown(controller.dispose);
    await _openSheet(
      tester,
      controller,
      hiddenQuickFilters: const {'recent'},
      onQuickFilters: (_) async => true,
    );

    expect(tester.widget<SwitchListTile>(_switch('recent')).value, isFalse);
    expect(
      tester.widget<SwitchListTile>(_switch('organization')).value,
      isTrue,
    );
    expect(tester.widget<SwitchListTile>(_switch('Email')).value, isTrue);
  });

  testWidgets('changing No email reports the hidden ids', (tester) async {
    final controller = await _controller();
    addTearDown(controller.dispose);
    final calls = <Set<String>>[];
    await _openSheet(
      tester,
      controller,
      onQuickFilters: (hidden) async {
        calls.add(hidden);
        return true;
      },
    );

    await tester.ensureVisible(_switch('Email'));
    await tester.tap(_switch('Email'));
    await tester.pumpAndSettle();
    expect(calls, [
      <String>{'Email'},
    ]);
    expect(tester.widget<SwitchListTile>(_switch('Email')).value, isFalse);

    await tester.ensureVisible(_switch('Email'));
    await tester.tap(_switch('Email'));
    await tester.pumpAndSettle();
    expect(calls, [
      <String>{'Email'},
      <String>{},
    ]);
  });

  testWidgets('rejected quick filter change restores its switch', (
    tester,
  ) async {
    final controller = await _controller();
    addTearDown(controller.dispose);
    await _openSheet(tester, controller, onQuickFilters: (_) async => false);

    await tester.ensureVisible(_switch('Email'));
    await tester.tap(_switch('Email'));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(_switch('Email')).value, isTrue);
  });

  testWidgets('quick filter heading needs a callback and available chips', (
    tester,
  ) async {
    final controller = await _controller();
    addTearDown(controller.dispose);
    await _openSheet(tester, controller);
    expect(_sheetText('Quick filters'), findsNothing);

    final emptyController = await _controller(withAutomaticChips: false);
    addTearDown(emptyController.dispose);
    await _openSheet(
      tester,
      emptyController,
      onQuickFilters: (_) async => true,
    );
    expect(_sheetText('Quick filters'), findsNothing);
  });
}
