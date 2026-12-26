import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_core/table.dart';

final _now = DateTime(2026, 3, 30);

class _Source implements TableSource {
  _Source(this.data);
  final TableData data;

  @override
  Future<TableData> load() async => data;
  @override
  Future<SaveResult> save(TableChanges changes) async => SaveResult.saved;
  @override
  Future<String?> saveCopy(TableChanges changes) async => null;
  @override
  TableSettings get settings => const TableSettings();
  @override
  Future<void> saveSettings(TableSettings settings) async {}
}

TableData _people() => TableData(
  title: 'People',
  columns: const [
    TableColumn('title', ColumnType.text, label: 'Name', readOnly: true),
    TableColumn('organization', ColumnType.text, label: 'Organization'),
    TableColumn('email', ColumnType.email, label: 'Email'),
    TableColumn(
      'role',
      ColumnType.select,
      label: 'Role',
      options: ['Engineer', 'Editor in chief', 'Designer'],
    ),
    TableColumn('part_of', ColumnType.text, label: 'Part of'),
  ],
  rows: const [
    [
      'Mara Voss',
      'Northwind Labs',
      'mara.voss@example.org',
      'Engineer',
      'Platform team',
    ],
    [
      'Dr. Alexandra Wojciechowska-Lindqvist',
      'Harbor Press',
      'a.wojciechowska-lindqvist@example.net',
      'Editor in chief',
      '',
    ],
    ['Teo Brandt', '', '', 'Designer', 'Platform team'],
    ['Ines Okafor', 'Northwind Labs', 'ines@example.org', '', ''],
  ],
  rowPaths: const [
    'notes/mara.typ',
    'notes/alexandra.typ',
    'notes/teo.typ',
    'notes/ines.typ',
  ],
  rowModified: [DateTime(2026, 3, 29).millisecondsSinceEpoch, null, null, null],
  fixedColumns: true,
);

void main() {
  testWidgets('nine records fit on a 360 by 800 screen', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    // Status bar above, navigation bar of the shell below.
    tester.view.padding = const FakeViewPadding(top: 24);
    addTearDown(tester.view.reset);

    final people = _people();
    final data = TableData(
      title: people.title,
      columns: people.columns,
      rows: [
        for (var i = 0; i < 12; i++)
          ['Person $i', 'Northwind Labs', 'p$i@example.org', 'Engineer', ''],
      ],
      fixedColumns: true,
    );
    final controller = DatabaseController(_Source(data), clock: () => _now);
    await controller.load();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Scaffold(
          body: SafeArea(
            child: DatabaseScreen(
              controller: controller,
              title: data.title,
              icon: Icons.people,
              kind: 'person',
              initialLayout: ViewLayout.cards,
              onNew: () {},
              onOpenPath: (_) {},
            ),
          ),
          bottomNavigationBar: NavigationBar(
            destinations: const [
              NavigationDestination(icon: Icon(Icons.today), label: 'Today'),
              NavigationDestination(icon: Icon(Icons.search), label: 'Search'),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final bottom = tester.getTopLeft(find.byType(NavigationBar)).dy;
    for (var i = 0; i < 9; i++) {
      final row = tester.getRect(find.byKey(Key('record-card-$i')));
      expect(row.height, inInclusiveRange(56, 72), reason: 'row $i');
      expect(row.bottom, lessThanOrEqualTo(bottom), reason: 'row $i');
    }
  });
}
