import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_core/table.dart';

class _Source implements TableSource {
  _Source({this.lockedRows = const {}});

  final Map<int, String> lockedRows;
  SaveResult result = SaveResult.saved;
  final saves = <TableChanges>[];
  static const columns = [
    TableColumn('Name', ColumnType.text),
    TableColumn('Email', ColumnType.email),
    TableColumn('Role', ColumnType.select, options: ['Engineer', 'Designer']),
    TableColumn('Part of', ColumnType.entity, readOnly: true),
  ];
  static const rows = [
    ['Mara', 'mara@x.org', 'Engineer', 'Team A'],
    ['Teo', 'teo@x.org', 'Designer', 'Team B'],
    ['Ines', 'ines@x.org', 'Engineer', 'Team A'],
  ];

  @override
  Future<TableData> load() async => TableData(
    title: 'People',
    columns: columns,
    rows: rows,
    rowPaths: const ['notes/mara.typ', 'notes/teo.typ', 'notes/ines.typ'],
    lockedRows: lockedRows,
    fixedColumns: true,
  );

  @override
  Future<SaveResult> save(TableChanges changes) async {
    saves.add(changes);
    return result;
  }

  @override
  Future<String?> saveCopy(TableChanges changes) async => null;
  @override
  TableSettings get settings => const TableSettings();
  @override
  Future<void> saveSettings(TableSettings settings) async {}
}

final _panel = find.byKey(const Key('record-side-panel'));
late DatabaseController _controller;
Finder _in(String text) =>
    find.descendant(of: _panel, matching: find.text(text));

Future<_Source> _open(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
  ViewLayout? layout,
  Map<int, String> lockedRows = const {},
  void Function(String)? onOpenPath,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final source = _Source(lockedRows: lockedRows);
  final controller = _controller = DatabaseController(source);
  await controller.load();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DatabaseScreen(
          controller: controller,
          title: 'People',
          icon: Icons.people,
          initialLayout: layout,
          onOpenPath: onOpenPath,
          onNew: () {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return source;
}

Future<void> _tapCard(WidgetTester tester, int row) async {
  await tester.tap(find.byKey(Key('record-card-$row')));
  await tester.pumpAndSettle();
}

Future<void> _setRole(WidgetTester tester, String from, String to) async {
  await tester.tap(_in(from));
  await tester.pumpAndSettle();
  await tester.tap(find.text(to).last);
  await tester.pumpAndSettle();
}

Future<void> _typeEmail(
  WidgetTester tester,
  String from,
  String to, {
  bool submit = true,
}) async {
  await tester.tap(_in(from));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('property-edit')), to);
  if (submit) {
    await tester.testTextInput.receiveAction(TextInputAction.done);
  }
  await tester.pump();
}

void main() {
  testWidgets('wide: a card opens the panel, no sheet', (tester) async {
    await _open(tester);
    await _tapCard(tester, 0);
    expect(_panel, findsOneWidget);
    expect(_in('Mara'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
  });

  testWidgets('wide table: a cell opens the panel for that row', (
    tester,
  ) async {
    await _open(tester, layout: ViewLayout.table);
    await tester.tap(find.text('Teo'));
    await tester.pumpAndSettle();
    expect(_in('Teo'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
  });

  testWidgets('a changed field is saved at once', (tester) async {
    final source = await _open(tester);
    await _tapCard(tester, 0);
    await _setRole(tester, 'Engineer', 'Designer');
    expect(source.saves, hasLength(1));
    expect(source.saves.single.edited[0], [
      'Mara',
      'mara@x.org',
      'Designer',
      'Team A',
    ]);
    expect(find.text('Saved 1 change'), findsOneWidget);
    expect(_panel, findsOneWidget);
  });

  testWidgets('another record commits the typed text, then shows it', (
    tester,
  ) async {
    final source = await _open(tester);
    await _tapCard(tester, 0);
    await _typeEmail(tester, 'mara@x.org', 'm@x.org', submit: false);
    await _tapCard(tester, 1);
    expect(source.saves, hasLength(1));
    expect(source.saves.single.edited[0], [
      'Mara',
      'm@x.org',
      'Engineer',
      'Team A',
    ]);
    expect(_in('Teo'), findsOneWidget);
    expect(_in('teo@x.org'), findsOneWidget);
  });

  testWidgets('close commits a pending edit and removes the panel', (
    tester,
  ) async {
    final source = await _open(tester);
    await _tapCard(tester, 0);
    await _typeEmail(tester, 'mara@x.org', 'm@x.org', submit: false);
    await tester.tap(find.byKey(const Key('record-side-close')));
    await tester.pumpAndSettle();
    expect(_panel, findsNothing);
    expect(source.saves, hasLength(1));
  });

  testWidgets('open page reports the path and closes', (tester) async {
    String? opened;
    await _open(tester, onOpenPath: (p) => opened = p);
    await _tapCard(tester, 0);
    await tester.tap(find.byKey(const Key('peek-open-page')));
    await tester.pumpAndSettle();
    expect(opened, 'notes/mara.typ');
    expect(_panel, findsNothing);
  });

  testWidgets('a locked row shows its reason and saves nothing', (
    tester,
  ) async {
    final source = await _open(tester, lockedRows: const {1: 'pack'});
    await _tapCard(tester, 1);
    expect(find.byTooltip('Installed pack'), findsWidgets);
    await tester.tap(find.byKey(const Key('record-side-close')));
    await tester.pumpAndSettle();
    expect(source.saves, isEmpty);
  });

  testWidgets('narrow: a card opens the sheet', (tester) async {
    await _open(tester, size: const Size(800, 600));
    await _tapCard(tester, 0);
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(_panel, findsNothing);
  });

  testWidgets('narrowing the window closes the panel', (tester) async {
    await _open(tester);
    await _tapCard(tester, 0);
    tester.view.physicalSize = const Size(800, 600);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(_panel, findsNothing);
    expect(find.byType(BottomSheet), findsNothing);
  });

  // The header rows keep the full width; the panel is beside the records
  // only (frame `db_people_grid_desktop`).
  testWidgets('the panel sits under the header rows', (tester) async {
    await _open(tester);
    await _tapCard(tester, 0);
    final panel = tester.getRect(_panel);
    expect(
      panel.top,
      greaterThanOrEqualTo(
        tester.getRect(find.byKey(const Key('database-title'))).bottom,
      ),
    );
    expect(panel.right, 1280);
    expect(panel.width, 360);
    expect(panel.bottom, 800);
  });

  testWidgets('a reload under the panel keeps what is being typed', (
    tester,
  ) async {
    final source = await _open(tester);
    await _tapCard(tester, 0);
    await _typeEmail(tester, 'mara@x.org', 'm@x.org', submit: false);
    await _controller.reload();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(_panel, findsOneWidget);
    expect(source.saves, isEmpty);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(source.saves.single.edited[0]![1], 'm@x.org');
  });

  testWidgets('New sits in the toolbar above the panel', (tester) async {
    await _open(tester);
    await _tapCard(tester, 0);
    expect(
      tester.getRect(find.byKey(const Key('database-new'))).bottom,
      lessThanOrEqualTo(tester.getRect(_panel).top),
    );
  });

  testWidgets('leaving the screen with the panel open throws nothing', (
    tester,
  ) async {
    await _open(tester);
    await _tapCard(tester, 0);
    await _typeEmail(tester, 'mara@x.org', 'm@x.org', submit: false);
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('undo is followed by the panel, then a change keeps it', (
    tester,
  ) async {
    final source = await _open(tester);
    await _tapCard(tester, 0);
    await _setRole(tester, 'Engineer', 'Designer');
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(_in('Engineer'), findsOneWidget);
    expect(_in('Designer'), findsNothing);
    await _typeEmail(tester, 'mara@x.org', 'm@x.org');
    await tester.pumpAndSettle();
    expect(source.saves.last.edited[0], [
      'Mara',
      'm@x.org',
      'Engineer',
      'Team A',
    ]);
  });

  testWidgets(
    'a refused save keeps the new value and says so; the next one saves it',
    (tester) async {
      final source = await _open(tester);
      source.result = SaveResult.failed;
      await _tapCard(tester, 0);
      await _setRole(tester, 'Engineer', 'Designer');
      expect(find.text('Could not save.'), findsOneWidget);
      expect(_in('Designer'), findsOneWidget);
      expect(
        _in('Could not save. Your changes are still here.'),
        findsOneWidget,
      );
      source.result = SaveResult.saved;
      await _typeEmail(tester, 'mara@x.org', 'm@x.org');
      expect(source.saves.last.edited[0], containsAll(['m@x.org', 'Designer']));
      expect(_in('Could not save. Your changes are still here.'), findsNothing);
    },
  );
}
