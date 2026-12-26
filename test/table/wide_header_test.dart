import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/table/display_sheet.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_core/table.dart';

class _Source implements TableSource {
  _Source({this.readOnly = false});
  final bool readOnly;

  @override
  Future<TableData> load() async => TableData(
    title: 'People',
    columns: const [
      TableColumn('Name', ColumnType.text),
      TableColumn('Role', ColumnType.text),
    ],
    rows: const [
      ['Mara', 'Engineer'],
      ['Teo', 'Designer'],
    ],
    rowPaths: const ['notes/mara.typ', 'notes/teo.typ'],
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

late DatabaseController _controller;

Future<void> _pump(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
  ViewLayout? layout,
  bool onNew = true,
  bool readOnly = false,
  ValueChanged<DatabaseView>? onViewChanged,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final controller = _controller = DatabaseController(
    _Source(readOnly: readOnly),
  );
  await controller.load();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DatabaseScreen(
          controller: controller,
          title: 'People',
          icon: Icons.people,
          initialLayout: layout,
          onNew: onNew ? () {} : null,
          onViewChanged: onViewChanged,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

final _toolbar = find.byKey(const Key('database-toolbar'));
final _new = find.byKey(const Key('database-new'));
final _lines = find.byKey(const Key('header-row-lines'));
final _switch = find.byType(SegmentedButton<ViewLayout>);

void main() {
  testWidgets('wide: no layout switch, filled New in the app bar', (
    tester,
  ) async {
    await _pump(tester);
    expect(_toolbar, findsNothing);
    expect(_switch, findsNothing);
    expect(
      find.byWidgetPredicate(
        (w) => w.key == const Key('database-new') && w is FilledButton,
      ),
      findsOneWidget,
    );
    expect(find.byType(FloatingActionButton), findsNothing);
    final display = find.byKey(const Key('database-display'));
    expect(
      tester.getTopRight(display).dx,
      lessThanOrEqualTo(tester.getTopLeft(_new).dx),
    );
    expect(tester.getCenter(_new).dy, closeTo(tester.getCenter(display).dy, 1));
  });

  testWidgets('wide: the list is 840 wide and centred', (tester) async {
    await _pump(tester);
    final row = tester.getRect(find.byKey(const Key('record-card-0')));
    expect(row.width, 840);
    expect(row.center.dx, closeTo(640, 1));
  });

  testWidgets('wide Table: row height is in the toolbar and writes the view', (
    tester,
  ) async {
    final changed = <DatabaseView>[];
    await _pump(tester, layout: ViewLayout.table, onViewChanged: changed.add);
    expect(
      find.descendant(of: _toolbar, matching: find.text('Row height')),
      findsOneWidget,
    );
    expect(find.descendant(of: _toolbar, matching: _lines), findsOneWidget);
    for (final t in ['1 line', '2 lines', '3 lines']) {
      expect(
        find.descendant(of: _lines, matching: find.text(t)),
        findsOneWidget,
      );
    }
    expect(
      tester.getBottomRight(_lines).dx,
      lessThan(tester.getTopLeft(_new).dx),
    );
    await tester.tap(
      find.descendant(of: _lines, matching: find.text('3 lines')),
    );
    await tester.pumpAndSettle();
    expect(rowLinesOf(_controller.view), 3);
    expect(changed, isNotEmpty);
    expect(rowLinesOf(changed.last), 3);

    await tester.tap(find.byKey(const Key('database-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Display…').last);
    await tester.pumpAndSettle();
    final display = tester.widget<SegmentedButton<int>>(
      find.descendant(
        of: find.byType(AppSheet),
        matching: find.byKey(const Key('display-row-lines')),
      ),
    );
    expect(display.selected, {3});
  });

  for (final layout in [ViewLayout.cards, ViewLayout.board]) {
    testWidgets('wide ${layout.name}: no row height control', (tester) async {
      await _pump(tester, layout: layout);
      expect(_toolbar, findsNothing);
      expect(_lines, findsNothing);
      expect(find.text('Row height'), findsNothing);
    });
  }

  testWidgets('wide with the side panel open: New stays', (tester) async {
    await _pump(tester);
    await tester.tap(find.byKey(const Key('record-card-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('record-side-panel')), findsOneWidget);
    expect(_new, findsOneWidget);
  });

  testWidgets('wide read-only table without onNew has no New', (tester) async {
    await _pump(tester, onNew: false, readOnly: true);
    expect(_new, findsNothing);
    expect(find.byType(FloatingActionButton), findsNothing);
  });

  testWidgets('narrow: floating New, no toolbar, no switch', (tester) async {
    await _pump(tester, size: const Size(400, 800), layout: ViewLayout.table);
    expect(
      find.byWidgetPredicate(
        (w) => w.key == const Key('database-new') && w is FloatingActionButton,
      ),
      findsOneWidget,
    );
    expect(_toolbar, findsNothing);
    expect(_lines, findsNothing);
    expect(_switch, findsNothing);
  });
}
