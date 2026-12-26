import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/record_peek.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart' show NoteRef;

const _columns = [
  TableColumn('Name', ColumnType.text),
  TableColumn(
    'organization',
    ColumnType.entity,
    label: 'Organization',
    multiple: true,
  ),
  TableColumn('part_of', ColumnType.entity, label: 'Part of', multiple: true),
];
const _rows = [
  ['Mara', '[[o1|Acme]]', '[[t1|Platform team]]'],
  ['Teo', '', ''],
];

class _Source implements TableSource {
  _Source({this.lockedRows = const {}});
  final Map<int, String> lockedRows;
  final saves = <TableChanges>[];
  List<List<String>> rows = _rows.map(List<String>.of).toList();

  @override
  Future<TableData> load() async => TableData(
    title: 'People',
    columns: _columns,
    rows: rows,
    rowPaths: const ['notes/mara.typ', 'notes/teo.typ'],
    lockedRows: lockedRows,
    fixedLinks: const {
      0: {
        'part_of': {'t1'},
      },
    },
  );
  @override
  Future<SaveResult> save(TableChanges changes) async {
    saves.add(changes);
    for (final entry in changes.edited.entries) {
      rows[entry.key] = List.of(entry.value);
    }
    return SaveResult.saved;
  }

  @override
  Future<String?> saveCopy(TableChanges changes) async => null;
  @override
  TableSettings get settings => const TableSettings();
  @override
  Future<void> saveSettings(TableSettings settings) async {}
}

class _Picker {
  final calls =
      <
        ({
          BuildContext context,
          TableColumn column,
          String cell,
          Rect? anchor,
          String? rowPath,
        })
      >[];
  Future<NoteRef?> call(
    BuildContext context,
    TableColumn column,
    String cell, {
    Rect? anchor,
    String? rowPath,
    bool allowCreate = true,
  }) async {
    calls.add((
      context: context,
      column: column,
      cell: cell,
      anchor: anchor,
      rowPath: rowPath,
    ));
    return const NoteRef(
      id: 'o2',
      path: 'beta.typ',
      title: 'Beta, Inc.',
      outgoingLinks: [],
    );
  }
}

const _panel = Key('record-side-panel');

Future<({_Source source, DatabaseController controller, _Picker picker})>
_openSheet(
  WidgetTester tester, {
  int row = 0,
  Map<int, String> lockedRows = const {},
  bool withPicker = true,
  bool isNew = false,
  Size size = const Size(800, 600),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final source = _Source(lockedRows: lockedRows);
  final controller = DatabaseController(source);
  await controller.load();
  final picker = _Picker();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showRecordPeek(
              context,
              controller: controller,
              row: row,
              isNew: isNew,
              pickRelation: withPicker ? picker.call : null,
            ),
            child: const Text('Peek'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Peek'));
  await tester.pumpAndSettle();
  return (source: source, controller: controller, picker: picker);
}

Future<({_Source source, DatabaseController controller, _Picker picker})>
_openPanel(WidgetTester tester, {int row = 0}) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final source = _Source();
  final controller = DatabaseController(source);
  await controller.load();
  final picker = _Picker();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => RecordSidePanel(
            key: _panel,
            controller: controller,
            row: row,
            snackContext: context,
            onClose: (_) {},
            pickRelation: picker.call,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (source: source, controller: controller, picker: picker);
}

void main() {
  testWidgets('sheet passes the path of its row to the picker', (tester) async {
    final state = await _openSheet(tester);
    await tester.tap(find.byKey(const Key('link-add-organization')));
    await tester.pumpAndSettle();
    expect(state.picker.calls.single.rowPath, 'notes/mara.typ');
  });

  testWidgets('side panel passes the path of its row to the picker', (
    tester,
  ) async {
    final state = await _openPanel(tester, row: 1);
    await tester.tap(find.byKey(const Key('link-add-organization')));
    await tester.pumpAndSettle();
    expect(state.picker.calls.single.rowPath, 'notes/teo.typ');
  });

  testWidgets('a new row passes no path to the picker', (tester) async {
    final state = await _openSheet(tester, isNew: true);
    await tester.tap(find.byKey(const Key('link-add-organization')));
    await tester.pumpAndSettle();
    expect(state.picker.calls.single.rowPath, isNull);
  });

  testWidgets('sheet exposes editable and fixed links', (tester) async {
    await _openSheet(tester);
    expect(find.text('Acme'), findsOneWidget);
    expect(find.byKey(const Key('link-remove-o1')), findsOneWidget);
    expect(find.byKey(const Key('link-add-organization')), findsOneWidget);
    expect(find.text('Platform team'), findsOneWidget);
    expect(find.byKey(const Key('link-remove-t1')), findsNothing);
    expect(find.byKey(const Key('link-add-part_of')), findsOneWidget);
  });

  testWidgets('sheet adds a picked relation and commits on close', (
    tester,
  ) async {
    final state = await _openSheet(tester);
    await tester.tap(find.byKey(const Key('link-add-organization')));
    await tester.pumpAndSettle();
    expect(state.picker.calls, hasLength(1));
    expect(state.picker.calls.single.column, _columns[1]);
    expect(state.picker.calls.single.cell, '[[o1|Acme]]');
    expect(find.text('Acme'), findsOneWidget);
    expect(find.text('Beta, Inc.'), findsOneWidget);
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    expect(state.source.saves, hasLength(1));
    expect(
      state.source.saves.single.edited[0]![1],
      '[[o1|Acme]], [[o2|Beta, Inc.]]',
    );
    expect(find.text('Saved 1 change'), findsOneWidget);
  });

  testWidgets('sheet removes a relation and commits on close', (tester) async {
    final state = await _openSheet(tester);
    await tester.tap(find.byKey(const Key('link-remove-o1')));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    expect(state.source.saves.single.edited[0]![1], '');
  });

  testWidgets('sheet without picker keeps links read only', (tester) async {
    await _openSheet(tester, withPicker: false);
    expect(find.text('Acme'), findsOneWidget);
    expect(find.byKey(const Key('link-remove-o1')), findsNothing);
    expect(find.byKey(const Key('link-add-organization')), findsNothing);
  });

  testWidgets('locked row has no relation controls', (tester) async {
    await _openSheet(tester, lockedRows: const {0: 'pack'});
    expect(find.text('Acme'), findsOneWidget);
    expect(find.byKey(const Key('link-remove-o1')), findsNothing);
    expect(find.byKey(const Key('link-add-organization')), findsNothing);
  });

  testWidgets('panel saves a picked relation and undo restores it', (
    tester,
  ) async {
    final state = await _openPanel(tester);
    await tester.tap(find.byKey(const Key('link-add-organization')));
    await tester.pumpAndSettle();
    expect(state.picker.calls, hasLength(1));
    expect(state.picker.calls.single.column, _columns[1]);
    expect(state.picker.calls.single.cell, '[[o1|Acme]]');
    expect(state.source.saves, hasLength(1));
    expect(
      state.source.saves.single.edited[0]![1],
      '[[o1|Acme]], [[o2|Beta, Inc.]]',
    );
    expect(find.byType(RecordSidePanel), findsOneWidget);
    expect(find.text('Acme'), findsOneWidget);
    expect(find.text('Beta, Inc.'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(state.source.saves.last.edited[0]![1], '[[o1|Acme]]');
    expect(find.text('Acme'), findsOneWidget);
    expect(find.text('Beta, Inc.'), findsNothing);
  });

  testWidgets('panel does not save when picker cancels', (tester) async {
    final source = _Source();
    final controller = DatabaseController(source);
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => RecordSidePanel(
              key: _panel,
              controller: controller,
              row: 0,
              snackContext: context,
              onClose: (_) {},
              pickRelation:
                  (
                    _,
                    _,
                    _, {
                    Rect? anchor,
                    String? rowPath,
                    bool allowCreate = true,
                  }) async => null,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('link-add-organization')));
    await tester.pumpAndSettle();
    expect(source.saves, isEmpty);
  });
}
