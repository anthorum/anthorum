import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/table/table_grid.dart';
import 'package:anthorum_core/table.dart';

const _columns = [
  TableColumn('Name', ColumnType.text),
  TableColumn('Email', ColumnType.email),
  TableColumn('Role', ColumnType.select, options: ['Engineer', 'Designer']),
  TableColumn('Tags', ColumnType.multiSelect, options: ['a', 'b', 'c']),
  TableColumn('Active', ColumnType.checkbox),
  TableColumn('Part of', ColumnType.entity, readOnly: true),
  TableColumn('Locked', ColumnType.text, readOnly: true),
  TableColumn('Note', ColumnType.text),
];
const _rows = [
  ['Mara', 'mara@x.org', 'Engineer', 'a', 'yes', 'Team A', '', ''],
  ['Teo', 'teo@x.org', 'Designer', '', 'no', 'Team B', '', ''],
  ['Ines', 'ines@x.org', 'Engineer', '', 'yes', 'Team A', '', ''],
  ['', 'z@x.org', '', '', 'no', 'Team C', '', ''],
];

class _Source implements TableSource {
  _Source({this.lockedRows = const {}, this.readOnly = false});

  final Map<int, String> lockedRows;
  final bool readOnly;
  final saves = <TableChanges>[];

  @override
  Future<TableData> load() async => TableData(
    title: 'People',
    columns: _columns,
    rows: [for (final row in _rows) List.of(row)],
    rowPaths: const ['a.typ', 'b.typ', 'c.typ', 'd.typ'],
    lockedRows: lockedRows,
    readOnly: readOnly,
    fixedColumns: true,
  );

  @override
  Future<SaveResult> save(TableChanges changes) async {
    saves.add(changes);
    return SaveResult.saved;
  }

  @override
  Future<String?> saveCopy(TableChanges changes) async => null;
  @override
  TableSettings get settings => const TableSettings();
  @override
  Future<void> saveSettings(TableSettings settings) async {}
}

const _mouse = PointerDeviceKind.mouse;
final _panel = find.byKey(const Key('record-side-panel'));
final _edit = find.byKey(const Key('cell-edit'));
Finder _cell(int row, int column) => find.byKey(Key('grid-cell-$row-$column'));

Future<_Source> _open(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
  Map<int, String> lockedRows = const {},
  bool readOnly = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final source = _Source(lockedRows: lockedRows, readOnly: readOnly);
  final controller = DatabaseController(source);
  await controller.load();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DatabaseScreen(
          controller: controller,
          title: 'People',
          icon: Icons.people,
          initialLayout: ViewLayout.table,
          onNew: () {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return source;
}

Future<void> _click(WidgetTester tester, int row, int column) async {
  await tester.tap(_cell(row, column), kind: _mouse);
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(_edit, text);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
}

void main() {
  group('grid', () {
    Future<List<String>> pumpGrid(
      WidgetTester tester, {
      bool withClick = true,
    }) async {
      final calls = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TableGrid(
              data: TableData(
                title: 'T',
                columns: _columns,
                rows: [for (final row in _rows) List.of(row)],
              ),
              order: const [0, 1, 2, 3],
              onCellTap: (r, c) => calls.add('tap $r $c'),
              onCellClick: withClick
                  ? (r, c, rect) => calls.add('click $r $c $rect')
                  : null,
            ),
          ),
        ),
      );
      return calls;
    }

    testWidgets('a mouse tap calls onCellClick with the cell rect', (
      tester,
    ) async {
      final calls = await pumpGrid(tester);
      await tester.tap(_cell(0, 1), kind: _mouse);
      expect(calls, ['click 0 1 ${tester.getRect(_cell(0, 1))}']);
    });

    testWidgets('a touch tap calls onCellTap', (tester) async {
      final calls = await pumpGrid(tester);
      await tester.tap(_cell(0, 1));
      expect(calls, ['tap 0 1']);
    });

    testWidgets('a mouse tap without onCellClick calls onCellTap', (
      tester,
    ) async {
      final calls = await pumpGrid(tester, withClick: false);
      await tester.tap(_cell(0, 1), kind: _mouse);
      expect(calls, ['tap 0 1']);
    });
  });

  group('screen', () {
    testWidgets('text cell: click, type, Enter saves that cell only', (
      tester,
    ) async {
      final source = await _open(tester);
      await _click(tester, 0, 1);
      expect(_edit, findsOneWidget);
      expect(tester.widget<TextField>(_edit).controller!.text, 'mara@x.org');
      await _type(tester, 'm@x.org');
      expect(source.saves, hasLength(1));
      expect(source.saves.single.edited[0], [
        'Mara',
        'm@x.org',
        'Engineer',
        'a',
        'yes',
        'Team A',
        '',
        '',
      ]);
      expect(find.text('Saved 1 change'), findsOneWidget);
      expect(_edit, findsNothing);
      expect(find.byType(BottomSheet), findsNothing);
      expect(_panel, findsNothing);
    });

    testWidgets('Escape changes nothing', (tester) async {
      final source = await _open(tester);
      await _click(tester, 0, 1);
      await tester.enterText(_edit, 'zzz');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_edit, findsNothing);
      expect(source.saves, isEmpty);
      expect(find.text('mara@x.org'), findsOneWidget);
    });

    testWidgets('a click outside saves the typed text', (tester) async {
      final source = await _open(tester);
      await _click(tester, 0, 1);
      await tester.enterText(_edit, 'out@x.org');
      await tester.tapAt(const Offset(5, 790), kind: _mouse);
      await tester.pumpAndSettle();
      expect(_edit, findsNothing);
      expect(source.saves.single.edited[0]![1], 'out@x.org');
    });

    testWidgets('select cell: the menu saves the picked option', (
      tester,
    ) async {
      final source = await _open(tester);
      await _click(tester, 0, 2);
      await tester.tap(find.text('Designer').last);
      await tester.pumpAndSettle();
      expect(source.saves.single.edited[0]![2], 'Designer');
      expect(_panel, findsNothing);
    });

    testWidgets('multi-select cell: a second option joins the first', (
      tester,
    ) async {
      final source = await _open(tester);
      await _click(tester, 0, 3);
      await tester.tap(find.text('b').last);
      await tester.pumpAndSettle();
      expect(source.saves.single.edited[0]![3], joinMultiSelect(['a', 'b']));
    });

    testWidgets('checkbox cell: one click saves the toggled spelling', (
      tester,
    ) async {
      final source = await _open(tester);
      await _click(tester, 0, 4);
      expect(source.saves.single.edited[0]![4], 'no');
      expect(_panel, findsNothing);
    });

    testWidgets('the first column opens the record', (tester) async {
      await _open(tester);
      await _click(tester, 0, 0);
      expect(_panel, findsOneWidget);
      expect(_edit, findsNothing);
    });

    for (final (name, row, column) in [
      ('a read-only column', 0, 6),
      ('an entity cell', 0, 5),
    ]) {
      testWidgets('$name opens the record, no editor', (tester) async {
        await _open(tester);
        await _click(tester, row, column);
        expect(_panel, findsOneWidget);
        expect(_edit, findsNothing);
      });
    }

    testWidgets('a locked row opens the record, no editor', (tester) async {
      await _open(tester, lockedRows: const {1: 'pack'});
      await _click(tester, 1, 1);
      expect(_panel, findsOneWidget);
      expect(_edit, findsNothing);
    });

    testWidgets('a read-only table opens the record, no editor', (
      tester,
    ) async {
      await _open(tester, readOnly: true);
      await _click(tester, 0, 1);
      expect(_panel, findsOneWidget);
      expect(_edit, findsNothing);
    });

    testWidgets('the open panel follows a cell edit, then keeps both', (
      tester,
    ) async {
      final source = await _open(tester);
      await _click(tester, 0, 0);
      expect(_panel, findsOneWidget);
      await _click(tester, 0, 1);
      await _type(tester, 'm@x.org');
      expect(
        find.descendant(of: _panel, matching: find.text('m@x.org')),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(of: _panel, matching: find.text('Engineer')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Designer').last);
      await tester.pumpAndSettle();
      expect(source.saves, hasLength(2));
      expect(source.saves.last.edited[0], [
        'Mara',
        'm@x.org',
        'Designer',
        'a',
        'yes',
        'Team A',
        '',
        '',
      ]);
    });
  });

  group('add hint', () {
    Finder hint(int row, int column) =>
        find.descendant(of: _cell(row, column), matching: find.text('+ add'));

    testWidgets('wide: shown in empty editable cells only', (tester) async {
      await _open(tester, lockedRows: const {1: 'pack'});
      expect(hint(0, 7), findsOneWidget);
      expect(hint(1, 7), findsNothing);
      expect(hint(0, 6), findsNothing);
      expect(hint(3, 0), findsNothing);
      expect(hint(0, 4), findsNothing);
    });

    testWidgets('narrow: no cell shows it', (tester) async {
      await _open(tester, size: const Size(800, 600));
      expect(find.text('+ add'), findsNothing);
    });

    testWidgets('a click on it opens the editor with an empty text', (
      tester,
    ) async {
      await _open(tester);
      await _click(tester, 0, 7);
      expect(tester.widget<TextField>(_edit).controller!.text, '');
    });
  });
}
