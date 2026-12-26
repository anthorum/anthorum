import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_board.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/table/display_sheet.dart';
import 'package:anthorum_core/table.dart';

const _name = TableColumn('Name', ColumnType.text);
const _role = TableColumn(
  'Role',
  ColumnType.select,
  options: ['Engineer', 'Designer'],
);
const _organization = TableColumn('Organization', ColumnType.entity);

const _boardData = TableData(
  title: 'People',
  columns: [_name, _role],
  rows: [
    ['Ana', 'Engineer'],
    ['Bo', 'Designer'],
    ['Cal', ''],
  ],
);

Future<void> _pumpBoard(
  WidgetTester tester, {
  TableData data = _boardData,
  required List<RowGroup> groups,
  bool Function(int row)? canMove,
  void Function(int row, RowGroup from, RowGroup to)? onMove,
  ValueChanged<int>? onOpen,
}) async {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DatabaseBoard(
          data: data,
          groups: groups,
          fields: const [_name, _role],
          onOpen: onOpen ?? (_) {},
          canMove: canMove,
          onMove: onMove,
        ),
      ),
    ),
  );
}

Finder _card(String group, int row) =>
    find.byKey(Key('board-card-$group-$row'));
Finder _column(String group) => find.byKey(Key('board-column-$group'));

Future<void> _longDrag(
  WidgetTester tester,
  Finder card,
  Offset destination,
) async {
  final gesture = await tester.startGesture(
    tester.getCenter(card),
    kind: PointerDeviceKind.touch,
  );
  await tester.pump(const Duration(milliseconds: 600));
  await gesture.moveTo(destination);
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

class _Source implements TableSource {
  _Source({this.data = _boardData, this.result = SaveResult.saved, this.wait});

  final TableData data;
  final SaveResult result;
  final Completer<SaveResult>? wait;
  final saves = <TableChanges>[];

  @override
  Future<TableData> load() async => data;
  @override
  Future<SaveResult> save(TableChanges changes) {
    saves.add(changes);
    return wait?.future ?? Future.value(result);
  }

  @override
  Future<String?> saveCopy(TableChanges changes) async => null;
  @override
  TableSettings get settings => const TableSettings();
  @override
  Future<void> saveSettings(TableSettings settings) async {}
}

Future<({DatabaseController controller, _Source source})> _pumpScreen(
  WidgetTester tester, {
  required _Source source,
  String group = 'Role',
  bool readOnlyGroup = false,
  Map<int, String> lockedRows = const {},
}) async {
  final data = TableData(
    title: source.data.title,
    columns: [
      source.data.columns.first,
      if (group == 'Role')
        TableColumn(
          'Role',
          ColumnType.select,
          options: const ['Engineer', 'Designer'],
          readOnly: readOnlyGroup,
        ),
      if (group == 'Organization')
        TableColumn('Organization', ColumnType.entity, readOnly: readOnlyGroup),
    ],
    rows: source.data.rows.map(List<String>.of).toList(),
    readOnly: source.data.readOnly,
    lockedRows: lockedRows,
  );
  final actual = _Source(data: data, result: source.result, wait: source.wait);
  final controller = DatabaseController(actual);
  await controller.load();
  controller.setView(viewWith(controller.view, group: group));
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DatabaseScreen(
          controller: controller,
          title: 'People',
          icon: Icons.people,
          initialLayout: ViewLayout.board,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (controller: controller, source: actual);
}

void main() {
  final groups = [
    const RowGroup('Engineer', [0], key: 'Engineer'),
    const RowGroup('Designer', [1], key: 'Designer'),
    const RowGroup('', [2], key: ''),
  ];

  testWidgets('long press drag reports a cross-column drop only', (
    tester,
  ) async {
    final moves = <(int, RowGroup, RowGroup)>[];
    await _pumpBoard(
      tester,
      groups: groups,
      canMove: (_) => true,
      onMove: (row, from, to) => moves.add((row, from, to)),
    );
    await _longDrag(
      tester,
      _card('Engineer', 0),
      tester.getCenter(_column('Designer')),
    );
    expect(moves, hasLength(1));
    expect(moves.single.$1, 0);
    expect(moves.single.$2.key, 'Engineer');
    expect(moves.single.$3.key, 'Designer');

    await _longDrag(
      tester,
      _card('Engineer', 0),
      tester.getCenter(_column('Engineer')),
    );
    await _longDrag(tester, _card('Engineer', 0), const Offset(1190, 890));
    expect(moves, hasLength(1));
  });

  testWidgets('drag feedback appears while held and disappears on release', (
    tester,
  ) async {
    await _pumpBoard(
      tester,
      groups: groups,
      canMove: (_) => true,
      onMove: (_, _, _) {},
    );
    final gesture = await tester.startGesture(
      tester.getCenter(_card('Engineer', 0)),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(tester.getCenter(_column('Designer')));
    await tester.pump();
    expect(find.byKey(const Key('board-drag-feedback')), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('board-drag-feedback')), findsNothing);
  });

  testWidgets(
    'disallowed or unspecified movement has no feedback or callback',
    (tester) async {
      for (final canMove in <bool Function(int row)?>[(row) => false, null]) {
        var moves = 0;
        await _pumpBoard(
          tester,
          groups: groups,
          canMove: canMove,
          onMove: (_, _, _) => moves++,
        );
        await _longDrag(
          tester,
          _card('Engineer', 0),
          tester.getCenter(_column('Designer')),
        );
        expect(find.byKey(const Key('board-drag-feedback')), findsNothing);
        expect(moves, 0);
      }
    },
  );

  testWidgets(
    'tap opens a card and an ordinary vertical drag scrolls its column',
    (tester) async {
      var opened = -1;
      final many = List<RowGroup>.unmodifiable([
        RowGroup('Engineer', List.generate(40, (i) => i), key: 'Engineer'),
      ]);
      final data = TableData(
        title: 'People',
        columns: const [_name, _role],
        rows: List.generate(40, (i) => ['Person $i', 'Engineer']),
      );
      await _pumpBoard(
        tester,
        data: data,
        groups: many,
        onOpen: (row) => opened = row,
      );
      await tester.tap(_card('Engineer', 0));
      expect(opened, 0);
      await tester.drag(_column('Engineer'), const Offset(0, -600));
      await tester.pumpAndSettle();
      // The first card scrolled out of the lazy list; no card was dragged.
      expect(_card('Engineer', 0), findsNothing);
      expect(find.byKey(const Key('board-drag-feedback')), findsNothing);
    },
  );

  testWidgets(
    'moving a select group saves the row and updates its column immediately',
    (tester) async {
      final opened = await _pumpScreen(tester, source: _Source());
      await _longDrag(
        tester,
        _card('Engineer', 0),
        tester.getCenter(_column('Designer')),
      );
      expect(opened.source.saves, hasLength(1));
      expect(opened.source.saves.single.edited[0], ['Ana', 'Designer']);
      expect(find.byKey(const Key('board-card-Designer-0')), findsOneWidget);
    },
  );

  testWidgets('dropping on No value clears the grouped field', (tester) async {
    final opened = await _pumpScreen(tester, source: _Source());
    await _longDrag(
      tester,
      _card('Engineer', 0),
      tester.getCenter(_column('')),
    );
    expect(opened.source.saves.single.edited[0], ['Ana', '']);
  });

  testWidgets('moving between link groups saves the target link', (
    tester,
  ) async {
    final data = TableData(
      title: 'Companies',
      columns: const [_name, _organization],
      rows: const [
        ['Acme', '[[o1|Acme]]'],
        ['Beta', '[[o2|Beta]]'],
      ],
    );
    final opened = await _pumpScreen(
      tester,
      source: _Source(data: data),
      group: 'Organization',
    );
    await _longDrag(tester, _card('o1', 0), tester.getCenter(_column('o2')));
    expect(opened.source.saves.single.edited[0], ['Acme', '[[o2|Beta]]']);
  });

  testWidgets(
    'a refused save restores the card and reports the record save message',
    (tester) async {
      await _pumpScreen(tester, source: _Source(result: SaveResult.failed));
      await _longDrag(
        tester,
        _card('Engineer', 0),
        tester.getCenter(_column('Designer')),
      );
      expect(find.byKey(const Key('board-card-Engineer-0')), findsOneWidget);
      expect(find.text('Could not save.'), findsOneWidget);
    },
  );

  testWidgets('a second drop is ignored while the first save is running', (
    tester,
  ) async {
    final pending = Completer<SaveResult>();
    final opened = await _pumpScreen(tester, source: _Source(wait: pending));
    await _longDrag(
      tester,
      _card('Engineer', 0),
      tester.getCenter(_column('Designer')),
    );
    await _longDrag(
      tester,
      _card('Designer', 0),
      tester.getCenter(_column('')),
    );
    expect(opened.source.saves, hasLength(1));
    pending.complete(SaveResult.saved);
    await tester.pumpAndSettle();
  });

  testWidgets(
    'read-only tables, locked rows and read-only group fields cannot move',
    (tester) async {
      final readOnly = TableData(
        title: 'People',
        columns: const [_name, _role],
        rows: _boardData.rows,
        readOnly: true,
      );
      final cases = [
        (
          source: _Source(data: readOnly),
          locked: const <int, String>{},
          readOnlyGroup: false,
        ),
        (
          source: _Source(),
          locked: const <int, String>{0: 'lock'},
          readOnlyGroup: false,
        ),
        (source: _Source(), locked: const <int, String>{}, readOnlyGroup: true),
      ];
      for (final c in cases) {
        final opened = await _pumpScreen(
          tester,
          source: c.source,
          lockedRows: c.locked,
          readOnlyGroup: c.readOnlyGroup,
        );
        await _longDrag(
          tester,
          _card('Engineer', 0),
          tester.getCenter(_column('Designer')),
        );
        expect(opened.source.saves, isEmpty);
        expect(find.byKey(const Key('board-drag-feedback')), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );
}
