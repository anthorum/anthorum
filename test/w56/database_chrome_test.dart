import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/database_controller.dart';
import 'package:anthorum/table/database_screen.dart';
import 'package:anthorum/table/database_view_store.dart';
import 'package:anthorum/table/quick_filters.dart';
import 'package:anthorum/widgets/app_icons.dart';
import 'package:anthorum/widgets/ds/library_toolbar.dart';
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/table.dart';

class _Source implements TableSource {
  @override
  Future<TableData> load() async => const TableData(
    title: 'People',
    columns: [
      TableColumn('Name', ColumnType.text),
      TableColumn('Role', ColumnType.select, options: ['Engineer']),
    ],
    rows: [
      ['Ana', 'Engineer'],
      ['Bo', ''],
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

class _MemStorage extends Fake implements VaultStorage {
  final files = <String, String>{};

  @override
  Future<bool> exists(String path) async => files.containsKey(path);

  @override
  Future<String> readText(String path) async => files[path]!;

  @override
  Future<void> createDirectory(String path) async {}

  @override
  Future<void> writeText(String path, String value) async =>
      files[path] = value;
}

Future<DatabaseController> _controller() async {
  final controller = DatabaseController(_Source());
  await controller.load();
  addTearDown(controller.dispose);
  return controller;
}

Future<DatabaseViewStore> _store() async {
  final storage = _MemStorage();
  final store = DatabaseViewStore(storage, 'people');
  await store.load();
  return store;
}

Future<void> _pump(
  WidgetTester tester, {
  required Size size,
  required DatabaseViewStore store,
  DatabaseController? controller,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DatabaseScreen(
          controller: controller ?? await _controller(),
          title: 'People',
          icon: Icons.people,
          store: store,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('database All chip hides its selected checkmark', (
    tester,
  ) async {
    await _pump(
      tester,
      size: const Size(400, 800),
      store: await _store(),
    );

    final allChip = tester.widget<ChoiceChip>(
      find.descendant(
        of: find.byKey(const Key('database-chip-all')),
        matching: find.byType(ChoiceChip),
      ),
    );
    expect(allChip.selected, isTrue);
    expect(allChip.showCheckmark, isFalse);
  });

  testWidgets('selected quick filter chip hides its checkmark', (
    tester,
  ) async {
    final controller = await _controller();
    controller.setQuickFilter(const QuickFilter.noField('Role', 'No role', 1));
    await _pump(
      tester,
      size: const Size(400, 800),
      store: await _store(),
      controller: controller,
    );
    final quickChip = tester.widget<ChoiceChip>(
      find.descendant(
        of: find.byKey(const Key('quick-chip-Role')),
        matching: find.byType(ChoiceChip),
      ),
    );
    expect(quickChip.selected, isTrue);
    expect(quickChip.showCheckmark, isFalse);
  });

  testWidgets('standalone selected LibraryFilterChip keeps default checkmark', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryFilterChip(
            label: 'x',
            selected: true,
            onSelected: (_) {},
          ),
        ),
      ),
    );
    expect(
      tester.widget<ChoiceChip>(find.byType(ChoiceChip)).showCheckmark,
      isNot(isFalse),
    );
  });

  testWidgets('database more uses vertical overflow glyph', (tester) async {
    await _pump(
      tester,
      size: const Size(400, 800),
      store: await _store(),
    );
    final more = find.byKey(const Key('database-more'));
    expect(
      find.descendant(of: more, matching: find.byIcon(Icons.more_vert)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: more, matching: find.byIcon(Icons.more_horiz)),
      findsNothing,
    );
  });

  testWidgets('phone layout switch fills width with 16 dp margins', (
    tester,
  ) async {
    await _pump(
      tester,
      size: const Size(400, 800),
      store: await _store(),
    );
    final rect = tester.getRect(find.byType(SegmentedButton<ViewLayout>));
    expect(rect.width, 368);
    expect(rect.left, 16);
  });

  testWidgets('desktop layout switch remains content width', (tester) async {
    await _pump(
      tester,
      size: const Size(1200, 800),
      store: await _store(),
    );
    expect(
      tester.getSize(find.byType(SegmentedButton<ViewLayout>)).width,
      lessThan(400),
    );
  });

  test('shared overflow icon remains horizontal outside database', () {
    expect(AppIcons.overflow, Icons.more_horiz);
  });
}
