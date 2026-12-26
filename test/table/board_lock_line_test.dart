import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/table/display_sheet.dart';
import 'package:anthorum_ui/ds/ds.dart' show kIconInline;
import 'package:anthorum_core/table.dart';

const _columns = [
  TableColumn('Name', ColumnType.text),
  TableColumn('Source', ColumnType.text, readOnly: true, managed: true),
  TableColumn('Role', ColumnType.select, options: ['Engineer', 'Designer']),
];

class _Source implements TableSource {
  _Source({this.readOnly = false});

  final bool readOnly;

  @override
  Future<TableData> load() async => TableData(
    title: 'People',
    columns: _columns,
    rows: const [
      ['Ana', 'arxiv.org', 'Engineer'],
      ['Bo', 'nature.com', 'Designer'],
    ],
    readOnly: readOnly,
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

Future<DatabaseController> _controller({bool readOnly = false}) async {
  final controller = DatabaseController(_Source(readOnly: readOnly));
  await controller.load();
  addTearDown(controller.dispose);
  return controller;
}

Future<void> _pump(
  WidgetTester tester,
  DatabaseController controller, {
  String? group = 'Source',
  ViewLayout layout = ViewLayout.board,
  VoidCallback? onNew,
  double width = 400,
}) async {
  controller.setView(
    group == null
        ? viewWith(controller.view, clearGroup: true)
        : viewWith(controller.view, group: group),
  );
  tester.view.physicalSize = Size(width, 1200);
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
          onNew: onNew,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a read-only group shows its lock line above board columns', (
    tester,
  ) async {
    await _pump(tester, await _controller());

    final line = find.byKey(const Key('board-lock-line'));
    expect(line, findsOneWidget);
    expect(
      find.descendant(
        of: line,
        matching: find.text(
          'Cards cannot be moved here: Source is filled in by the app.',
        ),
      ),
      findsOneWidget,
    );
    final lock = find.descendant(of: line, matching: find.byIcon(Icons.lock));
    expect(lock, findsOneWidget);
    expect(tester.getSize(lock).width, kIconInline);
    final chips = find.byKey(const Key('database-view-chips'));
    final header = chips.evaluate().isNotEmpty
        ? chips
        : find.byKey(const Key('database-title'));
    expect(
      tester.getTopLeft(line).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(header).dy),
    );
    final firstBoardColumn = find
        .byWidgetPredicate(
          (widget) =>
              widget.key is ValueKey<String> &&
              (widget.key as ValueKey<String>).value.startsWith(
                'board-column-',
              ),
        )
        .first;
    expect(
      tester.getBottomLeft(line).dy,
      lessThanOrEqualTo(tester.getTopLeft(firstBoardColumn).dy),
    );
    expect(
      find.ancestor(of: line, matching: find.byType(AnimatedSize)),
      findsOneWidget,
    );
  });

  testWidgets('an editable group has no lock line', (tester) async {
    await _pump(tester, await _controller(), group: 'Role');
    expect(find.byKey(const Key('board-lock-line')), findsNothing);
  });

  testWidgets('a read-only database explains why board cards cannot move', (
    tester,
  ) async {
    await _pump(tester, await _controller(readOnly: true), group: 'Role');
    expect(
      find.descendant(
        of: find.byKey(const Key('board-lock-line')),
        matching: find.text(
          'Cards cannot be moved here: this database is read-only.',
        ),
      ),
      findsOneWidget,
    );
  });

  for (final width in [400.0, 1200.0]) {
    testWidgets('read-only database hides New with onNew at width $width', (
      tester,
    ) async {
      await _pump(
        tester,
        await _controller(readOnly: true),
        group: 'Role',
        onNew: () {},
        width: width,
      );
      expect(find.byKey(const Key('database-new')), findsNothing);
    });

    testWidgets('editable database shows one New with onNew at width $width', (
      tester,
    ) async {
      await _pump(
        tester,
        await _controller(),
        group: 'Role',
        onNew: () {},
        width: width,
      );
      expect(find.byKey(const Key('database-new')), findsOneWidget);
    });
  }

  testWidgets('lock line is only shown on a grouped Board', (tester) async {
    final controller = await _controller();
    await _pump(tester, controller, layout: ViewLayout.cards);
    expect(find.byKey(const Key('board-lock-line')), findsNothing);

    await _pump(tester, controller, layout: ViewLayout.table);
    expect(find.byKey(const Key('board-lock-line')), findsNothing);

    await _pump(tester, controller, group: null, layout: ViewLayout.board);
    expect(find.byKey(const Key('board-lock-line')), findsNothing);
  });
}
