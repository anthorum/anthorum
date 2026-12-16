import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/database_controller.dart';
import 'package:anthorum/table/database_screen.dart';
import 'package:anthorum/widgets/constants.dart';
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
  testWidgets('the fourth people card is below the 360 by 800 screen, as in the frame', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final data = _people();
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
              initialLayout: ViewLayout.cards,
              onNew: () {},
              onOpenPath: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final cards = [
      for (var i = 0; i < data.rows.length; i++)
        find.byKey(Key('record-card-$i')),
    ];
    final measurements = [
      for (var i = 0; i < cards.length; i++)
        cards[i].evaluate().isEmpty
            ? 'card $i: not laid out'
            : 'card $i: top=${tester.getTopLeft(cards[i]).dy}, '
                  'height=${tester.getSize(cards[i]).height}',
    ].join('; ');
    final ines = find.byWidgetPredicate(
      (widget) => widget is RichText && widget.text.toPlainText() == 'Ines Okafor',
    );

    // The frame draws Teo Brandt clipped by the bottom bar and Ines Okafor
    // below it, so four cards cannot fit; the list builds only what shows.
    expect(ines, findsNothing, reason: 'Cards: $measurements');
    expect(
      tester.getBottomLeft(cards[2]).dy,
      greaterThan(800 - kMinTapTarget),
      reason: 'Cards: $measurements',
    );
  });
}
