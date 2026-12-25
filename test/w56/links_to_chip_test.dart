import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/database_controller.dart';
import 'package:anthorum/table/database_screen.dart';
import 'package:anthorum/widgets/ds/record_card.dart';
import 'package:anthorum_core/table.dart';

class _Source implements TableSource {
  @override
  Future<TableData> load() async => const TableData(
    title: 'Organizations',
    columns: [
      TableColumn('Name', ColumnType.text),
      TableColumn('organization', ColumnType.entity, label: 'Organization'),
    ],
    rows: [
      ['Mara', '[[o1|Acme]]'],
      ['Jun', '[[o2|Beta]]'],
      ['Teo', ''],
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

Future<DatabaseController> _controller({
  bool preset = false,
  String? title = 'Acme',
}) async {
  final controller = DatabaseController(_Source());
  await controller.load();
  if (preset) {
    controller.showLinksTo('organization', 'o1', title: title);
  }
  return controller;
}

Future<void> _pump(WidgetTester tester, DatabaseController controller) async {
  tester.view.physicalSize = const Size(800, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DatabaseScreen(
          controller: controller,
          title: 'Organizations',
          icon: Icons.people,
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('shows a removable links-to chip and reveals all records', (
    tester,
  ) async {
    final controller = await _controller(preset: true);
    await _pump(tester, controller);

    final chip = find.byKey(const Key('links-to-chip'));
    expect(chip, findsOneWidget);
    expect(
      find.descendant(of: chip, matching: find.text('Organization: Acme')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: chip, matching: find.byTooltip('Remove filter')),
      findsOneWidget,
    );
    // No saved view exists here, and the row is shown for the preset alone.
    expect(
      find.ancestor(
        of: chip,
        matching: find.byKey(const Key('database-view-chips')),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('database-chip-all')), findsOneWidget);

    await tester.tap(find.byTooltip('Remove filter'));
    await tester.pumpAndSettle();
    expect(controller.linksToPreset, isNull);
    expect(find.byType(RecordRow), findsNWidgets(3));
  });

  testWidgets('uses the note id when its title is unavailable', (tester) async {
    final controller = await _controller(preset: true, title: null);
    await _pump(tester, controller);
    expect(find.text('Organization: o1'), findsOneWidget);
  });

  testWidgets(
    'has no links-to chip without a preset; the gap gives an automatic chip row',
    (tester) async {
      final controller = await _controller();
      await _pump(tester, controller);
      expect(find.byKey(const Key('links-to-chip')), findsNothing);
      expect(find.byKey(const Key('database-view-chips')), findsOneWidget);
      expect(find.byKey(const Key('quick-chip-organization')), findsOneWidget);
    },
  );

  testWidgets('keeps the chip when the screen gets a new controller', (
    tester,
  ) async {
    // Add field reloads the kind and hands the screen a fresh controller.
    await _pump(tester, await _controller(preset: true));
    final next = await _controller();
    await _pump(tester, next);
    await tester.pumpAndSettle();

    expect(next.linksToPreset, (
      field: 'organization',
      id: 'o1',
      title: 'Acme',
    ));
    expect(find.text('Organization: Acme'), findsOneWidget);
    expect(find.byType(RecordRow), findsOneWidget);
  });
}
