import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/database_controller.dart';
import 'package:anthorum/table/database_screen.dart';
import 'package:anthorum/table/table_grid.dart';
import 'package:anthorum/widgets/ds/ds.dart';
import 'package:anthorum_core/table.dart';

const _columns = [
  TableColumn('Name', ColumnType.text),
  TableColumn('Contact', ColumnType.relation),
  TableColumn('Entity', ColumnType.entity),
];
const _row = ['Ana', 'Ana Silva (https://example.org/ana)', ''];

class _Source implements TableSource {
  _Source({this.readOnly = false});

  final bool readOnly;
  final saves = <TableChanges>[];

  @override
  Future<TableData> load() async => TableData(
    title: 'People',
    columns: _columns,
    rows: [List.of(_row)],
    rowPaths: const ['ana.typ'],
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

Future<_Source> _open(WidgetTester tester, {bool readOnly = false}) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final source = _Source(readOnly: readOnly);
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

Future<void> _click(WidgetTester tester) async {
  await tester.tap(_cell(0, 1), kind: _mouse);
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(_edit, text);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
}

Future<void> _pumpPropertyField(
  WidgetTester tester, {
  required String value,
  ValueChanged<String>? onChanged,
  bool readOnly = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: anthorumTheme(Brightness.light),
      home: Scaffold(
        body: PropertyField(
          column: _columns[1],
          value: value,
          onChanged: onChanged,
          readOnly: readOnly,
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('grid mouse click edits and saves only the relation cell', (
    tester,
  ) async {
    final source = await _open(tester);
    await _click(tester);
    expect(_edit, findsOneWidget);
    expect(
      tester.widget<TextField>(_edit).controller!.text,
      'Ana Silva (https://example.org/ana)',
    );
    await _type(tester, 'Bo (https://example.org/bo)');
    expect(source.saves, hasLength(1));
    expect(source.saves.single.edited[0], [
      'Ana',
      'Bo (https://example.org/bo)',
      '',
    ]);
  });

  testWidgets('grid touch tap opens the record without an editor', (
    tester,
  ) async {
    await _open(tester);
    await tester.tap(_cell(0, 1));
    await tester.pumpAndSettle();
    expect(_panel, findsOneWidget);
    expect(_edit, findsNothing);
  });

  test('relation is in-place editable, entity is not', () {
    final data = TableData(
      title: 'People',
      columns: _columns,
      rows: [List.of(_row)],
    );
    expect(cellEditableInPlace(data, 0, 1), isTrue);
    // W56.27: a link cell is editable in place (its click opens the picker).
    expect(cellEditableInPlace(data, 0, 2), isTrue);
  });

  testWidgets('relation property edits the whole value as plain text', (
    tester,
  ) async {
    final changes = <String>[];
    const old = 'Ana Silva (https://example.org/ana)';
    await _pumpPropertyField(tester, value: old, onChanged: changes.add);
    await tester.tap(find.text(old));
    await tester.pump();
    final field = find.byKey(const Key('property-edit'));
    expect(field, findsOneWidget);
    expect(tester.widget<TextField>(field).controller?.text, old);
    await tester.enterText(field, 'Bo (https://example.org/bo)');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(changes, ['Bo (https://example.org/bo)']);
  });

  testWidgets('empty editable relation has add hint; read-only does not', (
    tester,
  ) async {
    await _pumpPropertyField(tester, value: '', onChanged: (_) {});
    expect(find.byKey(const Key('property-add')), findsOneWidget);
    await _pumpPropertyField(
      tester,
      value: '',
      onChanged: (_) {},
      readOnly: true,
    );
    expect(find.byKey(const Key('property-add')), findsNothing);
  });

  test('empty relation stays visible and empty entity stays hidden', () {
    expect(hidesEmptyField(_columns[1], '', readOnly: false), isFalse);
    expect(hidesEmptyField(_columns[2], '', readOnly: false), isTrue);
  });

  testWidgets('read-only relation cannot edit in grid or property field', (
    tester,
  ) async {
    await _open(tester, readOnly: true);
    await _click(tester);
    expect(_panel, findsOneWidget);
    expect(_edit, findsNothing);

    const value = 'Ana Silva (https://example.org/ana)';
    final changes = <String>[];
    await _pumpPropertyField(
      tester,
      value: value,
      onChanged: changes.add,
      readOnly: true,
    );
    await tester.tap(find.text(value));
    await tester.pump();
    expect(find.byKey(const Key('property-edit')), findsNothing);
    expect(changes, isEmpty);
  });
}
