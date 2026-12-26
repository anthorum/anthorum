import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_core/table.dart';

import '../support/load_only_source.dart';

const _columns = [
  TableColumn('Name', ColumnType.text),
  TableColumn('Role', ColumnType.text),
];
const _rows = [
  ['Mara', 'Lead engineer'],
  ['Teo', 'Designer'],
];
const _rich = '#strong[Lead] engineer';
const _refusal =
    'The text has an unclosed bracket, parenthesis, brace or quote.';
const _mouse = PointerDeviceKind.mouse;
final _richField = find.byKey(const Key('rich-cell-field'));
final _plainField = find.byKey(const Key('cell-edit'));
Finder _cell(int row, int column) => find.byKey(Key('grid-cell-$row-$column'));

class _Source extends LoadOnlySource {
  _Source({this.result = SaveResult.saved, this.readOnly = false});

  final SaveResult result;
  final bool readOnly;
  final saves = <TableChanges>[];
  int loads = 0;

  @override
  Future<TableData> load() async {
    loads++;
    return TableData(
      title: 'People',
      columns: _columns,
      rows: [for (final row in _rows) List.of(row)],
      rowPaths: const ['a.typ', 'b.typ'],
      richSources: const {
        0: {1: _rich},
      },
      readOnly: readOnly,
      fixedColumns: true,
    );
  }

  @override
  Future<SaveResult> save(TableChanges changes) async {
    saves.add(changes);
    return result;
  }
}

class _RefusingSource extends _Source implements RefusingTableSource {
  _RefusingSource() : super(result: SaveResult.failed);

  @override
  String? get lastRefusal => _refusal;
}

Future<_Source> _open(WidgetTester tester, {_Source? source}) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final actual = source ?? _Source();
  final controller = DatabaseController(actual);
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
  return actual;
}

Future<void> _click(WidgetTester tester, int row, int column) async {
  await tester.tap(_cell(row, column), kind: _mouse);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('rich cells open Typst editor and plain cells use cell editor', (
    tester,
  ) async {
    await _open(tester);
    await _click(tester, 0, 1);
    expect(find.text('Edit as Typst'), findsOneWidget);
    expect(tester.widget<TextField>(_richField).controller!.text, _rich);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    // The first column opens the record, so the plain cell is in column 1.
    await _click(tester, 1, 1);
    expect(_plainField, findsOneWidget);
    expect(find.text('Edit as Typst'), findsNothing);
  });

  testWidgets('saving rich source commits one row and reloads the grid', (
    tester,
  ) async {
    final source = await _open(tester);
    await _click(tester, 0, 1);
    await tester.enterText(_richField, '#strong[Lead] engineers');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(source.saves, hasLength(1));
    expect(source.saves.single.edited, {
      0: ['Mara', '#strong[Lead] engineers'],
    });
    expect(find.text('Edit as Typst'), findsNothing);
    expect(source.loads, 2);
  });

  testWidgets('the same words without the formatting are saved', (
    tester,
  ) async {
    final source = await _open(tester);
    await _click(tester, 0, 1);
    await tester.enterText(_richField, 'Lead engineer');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(source.saves.single.edited, {
      0: ['Mara', 'Lead engineer'],
    });
    expect(source.saves.single.sourceColumn, 1);
  });

  testWidgets('a refusal stays open and cancel leaves data without reload', (
    tester,
  ) async {
    final source = _RefusingSource();
    await _open(tester, source: source);
    await _click(tester, 0, 1);
    await tester.enterText(_richField, '#strong[Lead engineers');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text(_refusal), findsOneWidget);
    expect(find.text('Edit as Typst'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Lead engineer'), findsOneWidget);
    expect(source.loads, 1);
  });

  testWidgets('failed save without refusal text shows generic error', (
    tester,
  ) async {
    await _open(tester, source: _Source(result: SaveResult.failed));
    await _click(tester, 0, 1);
    await tester.enterText(_richField, '#strong[Lead] engineers');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Could not save.'), findsOneWidget);
    expect(find.text('Edit as Typst'), findsOneWidget);
  });

  testWidgets('read-only rich cell opens record peek, not Typst editor', (
    tester,
  ) async {
    await _open(tester, source: _Source(readOnly: true));
    await _click(tester, 0, 1);

    expect(find.text('Edit as Typst'), findsNothing);
    expect(_richField, findsNothing);
    expect(find.byKey(const Key('record-side-panel')), findsOneWidget);
  });
}
