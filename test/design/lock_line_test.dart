import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/ds/constants.dart' show anthorumTheme;
import 'package:anthorum_core/table.dart';

class _Source implements TableSource {
  @override
  Future<TableData> load() async => TableData(
    title: 'Articles',
    columns: const [
      TableColumn('title', ColumnType.text, label: 'Title', readOnly: true),
      TableColumn('source', ColumnType.text, label: 'Source', readOnly: true),
    ],
    rows: const [
      ['A small sample', 'journal.example'],
    ],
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

void main() {
  testWidgets('board lock line uses the read-only column label', (
    tester,
  ) async {
    final controller = DatabaseController(_Source());
    await controller.load();
    controller.setView(
      const DatabaseView(
        id: 'all',
        name: 'All',
        layout: ViewLayout.board,
        group: 'source',
        fields: ['title'],
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Scaffold(
          body: DatabaseScreen(
            controller: controller,
            title: 'Articles',
            icon: Icons.article,
            initialLayout: ViewLayout.board,
            onNew: () {},
            onOpenPath: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Cards cannot be moved here: Source is filled in by the app.'),
      findsOneWidget,
    );
  });
}
