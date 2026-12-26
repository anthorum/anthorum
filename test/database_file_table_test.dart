import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/table/table_grid.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_core/table.dart';

class _Source implements TableSource {
  _Source(this.data);
  TableData data;
  SaveResult next = SaveResult.saved;
  String? copyPath = '/copy.csv';
  final saves = <TableChanges>[];
  final copies = <TableChanges>[];
  int loads = 0;

  @override
  Future<TableData> load() async {
    loads++;
    return data;
  }

  @override
  Future<SaveResult> save(TableChanges changes) async {
    saves.add(changes);
    if (next != SaveResult.saved) return next;
    final columns = changes.header == null
        ? data.columns
        : [
            for (final name in changes.header!)
              TableColumn(name, ColumnType.text),
          ];
    final rows = data.rows.map(List<String>.of).toList();
    for (final entry in changes.edited.entries) {
      rows[entry.key] = List.of(entry.value);
    }
    for (final row
        in changes.deleted.toList()..sort((a, b) => b.compareTo(a))) {
      rows.removeAt(row);
    }
    rows.addAll(changes.added.map(List<String>.of));
    data = TableData(
      title: data.title,
      columns: columns,
      rows: changes.allRows ?? rows,
      readOnly: data.readOnly,
      canDeleteRows: data.canDeleteRows,
      fixedColumns: data.fixedColumns,
      lockedRows: data.lockedRows,
    );
    return next;
  }

  @override
  Future<String?> saveCopy(TableChanges changes) async {
    copies.add(changes);
    return copyPath;
  }

  @override
  TableSettings get settings => const TableSettings();
  @override
  Future<void> saveSettings(TableSettings settings) async {}
}

TableData _data({
  bool fixed = false,
  bool readOnly = false,
  bool canDelete = true,
  Map<int, String> locked = const {},
  List<List<String>>? rows,
  List<TableColumn>? columns,
}) => TableData(
  title: 'People',
  columns:
      columns ??
      const [
        TableColumn('Name', ColumnType.text),
        TableColumn('Qty', ColumnType.number),
      ],
  rows:
      rows ??
      const [
        ['Ana', '1'],
        ['Bo', '2'],
      ],
  fixedColumns: fixed,
  readOnly: readOnly,
  canDeleteRows: canDelete,
  lockedRows: locked,
);

Future<({DatabaseController controller, _Source source})> _loaded(
  TableData data,
) async {
  final source = _Source(data);
  final controller = DatabaseController(source);
  await controller.load();
  return (controller: controller, source: source);
}

Future<void> _screen(
  WidgetTester tester,
  DatabaseController controller, {
  ViewLayout? layout,
  void Function(DatabaseView)? onViewChanged,
  void Function(String)? onCopySaved,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DatabaseScreen(
          key: ValueKey(controller),
          controller: controller,
          title: 'People',
          icon: Icons.people,
          initialLayout: layout,
          onViewChanged: onViewChanged,
          onCopySaved: onCopySaved,
        ),
      ),
    ),
  );
}

void main() {
  testWidgets(
    'file peek edits the first column while kind peek keeps it title only',
    (tester) async {
      final file = await _loaded(_data());
      await _screen(tester, file.controller);
      await tester.tap(find.text('Ana'));
      await tester.pumpAndSettle();
      expect(find.text('Name'), findsOneWidget);
      await tester.tap(find.text('Ana').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('property-edit')), 'Ann');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await tester.pumpAndSettle();
      expect(file.source.saves.single.edited[0]!.first, 'Ann');

      final kind = await _loaded(_data(fixed: true));
      await _screen(tester, kind.controller);
      await tester.tap(find.text('Ana'));
      await tester.pumpAndSettle();
      expect(find.text('Name'), findsNothing);
    },
  );

  testWidgets(
    'file table New opens an empty draft and only commits a changed row',
    (tester) async {
      final state = await _loaded(_data(rows: const []));
      await _screen(tester, state.controller);
      expect(find.text('New'), findsOneWidget);
      await tester.tap(find.text('New'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('property-add')), findsNWidgets(2));
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await tester.pumpAndSettle();
      expect(state.source.saves, isEmpty);
      await tester.tap(find.text('New'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('property-add')).first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('property-edit')), 'Cy');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await tester.pumpAndSettle();
      expect(state.source.saves.single.added, [
        ['Cy', ''],
      ]);
      expect(state.controller.data!.rows, [
        ['Cy', ''],
      ]);
    },
  );

  testWidgets(
    'file peek exposes confirmed delete and honors source delete guards',
    (tester) async {
      final state = await _loaded(_data());
      await _screen(tester, state.controller);
      await tester.tap(find.text('Ana'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('record-delete')), findsOneWidget);
      await tester.tap(find.byKey(const Key('record-delete')));
      await tester.pumpAndSettle();
      expect(find.text('Delete row?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(state.source.saves, isEmpty);
      _close(tester);
      await tester.pumpAndSettle();

      final noDelete = await _loaded(_data(canDelete: false));
      await _screen(tester, noDelete.controller);
      await tester.tap(find.text('Ana'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('record-delete')), findsNothing);
    },
  );

  testWidgets(
    'file More menu offers Columns and not Add field; read-only hides it',
    (tester) async {
      final state = await _loaded(_data());
      await _screen(tester, state.controller);
      await tester.tap(find.byKey(const Key('database-more')));
      await tester.pumpAndSettle();
      expect(find.text('Columns…'), findsOneWidget);
      expect(find.text('Add field…'), findsNothing);
      final readOnly = await _loaded(_data(readOnly: true));
      await _screen(tester, readOnly.controller);
      await tester.tap(find.byKey(const Key('database-more')));
      await tester.pumpAndSettle();
      expect(find.text('Columns…'), findsNothing);
    },
  );

  testWidgets('column sheet offers rename, add, delete, and type actions', (
    tester,
  ) async {
    final state = await _loaded(_data());
    await _screen(tester, state.controller);
    await tester.tap(find.byKey(const Key('database-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Columns…'));
    await tester.pumpAndSettle();
    expect(find.text('Name'), findsOneWidget);
    await tester.tap(find.text('Name'));
    await tester.pumpAndSettle();
    expect(find.text('Rename column'), findsOneWidget);
    expect(find.text('Add column'), findsOneWidget);
    expect(find.text('Delete column'), findsOneWidget);
    expect(find.text('Change type'), findsOneWidget);
  });

  testWidgets(
    'conflicted file save offers keep both, keep editing and discard',
    (tester) async {
      final state = await _loaded(_data());
      state.source.next = SaveResult.changedOnDisk;
      await _screen(tester, state.controller, onCopySaved: (_) {});
      await tester.tap(find.text('Ana'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('property-edit')), '3');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await tester.pumpAndSettle();
      expect(find.text('This table changed on another device'), findsOneWidget);
      expect(find.text('Your edits here are not saved yet.'), findsOneWidget);
      // Three full-width buttons, the safe one first and filled.
      final labels = ['Keep both', 'Keep editing', 'Discard my edits'];
      final buttons = [
        for (final label in labels)
          find.ancestor(
            of: find.text(label),
            matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
          ),
      ];
      expect(tester.widget(buttons[0]), isA<FilledButton>());
      expect(tester.widget(buttons[1]), isA<TextButton>());
      expect(
        tester
            .widget<TextButton>(buttons[2])
            .style!
            .foregroundColor!
            .resolve(const {}),
        Theme.of(tester.element(buttons[2])).colorScheme.error,
      );
      final rects = [for (final button in buttons) tester.getRect(button)];
      expect(rects[0].bottom, lessThanOrEqualTo(rects[1].top));
      expect(rects[1].bottom, lessThanOrEqualTo(rects[2].top));
      expect({for (final rect in rects) rect.width}, hasLength(1));
    },
  );

  testWidgets('initial table layout shows the grid; default remains cards', (
    tester,
  ) async {
    final table = await _loaded(_data());
    await _screen(tester, table.controller, layout: ViewLayout.table);
    expect(find.byType(TableGrid), findsOneWidget);
    final cards = await _loaded(_data());
    await _screen(tester, cards.controller);
    expect(find.byType(TableGrid), findsNothing);
  });

  testWidgets('Display reports a changed view once and skips unchanged close', (
    tester,
  ) async {
    final state = await _loaded(_data());
    final changes = <DatabaseView>[];
    await _screen(tester, state.controller, onViewChanged: changes.add);
    await tester.tap(find.byKey(const Key('database-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Display…'));
    await tester.pumpAndSettle();
    expect(find.byType(AppSheet), findsOneWidget);
    await tester.tap(find.text('Table').last);
    await tester.pumpAndSettle();
    _close(tester);
    await tester.pumpAndSettle();
    expect(changes, hasLength(1));
    expect(changes.single.layout, ViewLayout.table);
  });

  testWidgets('Display closed without a change does not report a view', (
    tester,
  ) async {
    final state = await _loaded(_data());
    final changes = <DatabaseView>[];
    await _screen(tester, state.controller, onViewChanged: changes.add);
    await tester.tap(find.byKey(const Key('database-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Display…'));
    await tester.pumpAndSettle();
    _close(tester);
    await tester.pumpAndSettle();
    expect(changes, isEmpty);
  });

  testWidgets('confirmed delete removes the row and closes the peek', (
    tester,
  ) async {
    final state = await _loaded(_data());
    await _screen(tester, state.controller);
    await tester.tap(find.text('Ana'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('record-delete')));
    await tester.pumpAndSettle();
    expect(find.text('Delete row?'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(state.source.saves.single.deleted, {0});
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('Ana'), findsNothing);
    expect(find.text('Bo'), findsOneWidget);
  });

  testWidgets('cancelled delete keeps the row and the peek', (tester) async {
    final state = await _loaded(_data());
    await _screen(tester, state.controller);
    await tester.tap(find.text('Ana'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('record-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(state.source.saves, isEmpty);
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(state.controller.data!.rows, hasLength(2));
  });

  testWidgets('delete is absent for read-only data and locked rows', (
    tester,
  ) async {
    final readOnly = await _loaded(_data(readOnly: true));
    await _screen(tester, readOnly.controller);
    await tester.tap(find.text('Ana'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('record-delete')), findsNothing);
    _close(tester);
    await tester.pumpAndSettle();

    final locked = await _loaded(_data(locked: {0: 'ext'}));
    await _screen(tester, locked.controller);
    await tester.tap(find.text('Ana'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('record-delete')), findsNothing);
  });

  testWidgets('kind database has no delete, no Columns and keeps Add field', (
    tester,
  ) async {
    final state = await _loaded(_data(fixed: true));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DatabaseScreen(
            controller: state.controller,
            title: 'People',
            icon: Icons.people,
            onAddField:
                ({
                  required key,
                  required type,
                  label,
                  options = const [],
                  multiple = false,
                  range,
                }) => throw UnimplementedError(),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('database-more')));
    await tester.pumpAndSettle();
    expect(find.text('Columns…'), findsNothing);
    expect(find.text('Add field…'), findsOneWidget);
    await tester.tapAt(const Offset(1, 1));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('database-new')), findsNothing);
    await tester.tap(find.text('Ana'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('record-delete')), findsNothing);
  });

  testWidgets('empty file table offers New in its empty state too', (
    tester,
  ) async {
    final state = await _loaded(_data(rows: const []));
    await _screen(tester, state.controller);
    expect(find.text('New'), findsWidgets);
    expect(find.text('No records'), findsOneWidget);
  });

  testWidgets('rename column sends the new header after Save', (tester) async {
    final state = await _loaded(_data());
    await _screen(tester, state.controller);
    await _openColumn(tester, 'Name');
    await tester.tap(find.text('Rename column'));
    await tester.pumpAndSettle();
    expect(find.text('Cancel'), findsOneWidget);
    await tester.enterText(_dialogField(), 'Nome');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(state.source.saves.single.header, ['Nome', 'Qty']);
  });

  testWidgets('rename dialog cancelled writes nothing', (tester) async {
    final state = await _loaded(_data());
    await _screen(tester, state.controller);
    await _openColumn(tester, 'Name');
    await tester.tap(find.text('Rename column'));
    await tester.pumpAndSettle();
    await tester.enterText(_dialogField(), 'Nome');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(state.source.saves, isEmpty);
  });

  testWidgets('add column appends a column', (tester) async {
    final state = await _loaded(_data());
    await _screen(tester, state.controller);
    await _openColumn(tester, 'Name');
    await tester.tap(find.text('Add column'));
    await tester.pumpAndSettle();
    await tester.enterText(_dialogField(), 'Tag');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(state.source.saves.single.header, ['Name', 'Qty', 'Tag']);
    expect(state.controller.data!.columns.last.name, 'Tag');
  });

  testWidgets('delete column asks first and writes only after Delete', (
    tester,
  ) async {
    final state = await _loaded(_data());
    await _screen(tester, state.controller);
    await _openColumn(tester, 'Qty');
    await tester.tap(find.text('Delete column'));
    await tester.pumpAndSettle();
    expect(find.text('Delete column?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(state.source.saves, isEmpty);
    await _openColumn(tester, 'Qty');
    await tester.tap(find.text('Delete column'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(state.source.saves.single.header, ['Name']);
  });

  testWidgets('change type lists every type but entity and the peek uses it', (
    tester,
  ) async {
    final state = await _loaded(
      _data(
        rows: const [
          ['Ana', 'yes'],
        ],
      ),
    );
    await _screen(tester, state.controller);
    await _openColumn(tester, 'Qty');
    await tester.tap(find.text('Change type'));
    await tester.pumpAndSettle();
    expect(find.text('Entity'), findsNothing);
    for (final label in [
      'Text',
      'Number',
      'Date',
      'Checkbox',
      'Select',
      'Multi-select',
      'Email',
      'URL',
      'Link to page',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    await tester.tap(find.text('Checkbox'));
    await tester.pumpAndSettle();
    expect(state.controller.data!.columns[1].type, ColumnType.checkbox);
    await tester.tap(find.text('Ana'));
    await tester.pumpAndSettle();
    expect(_peekCheckbox(), findsOneWidget);
  });

  testWidgets('long press on a table header opens the column menu', (
    tester,
  ) async {
    final state = await _loaded(_data());
    await _screen(tester, state.controller, layout: ViewLayout.table);
    await tester.longPress(find.text('Qty').first);
    await tester.pumpAndSettle();
    expect(find.text('Rename column'), findsOneWidget);
    expect(find.text('Delete column'), findsOneWidget);
  });

  Future<_Source> conflictViaPeek(
    WidgetTester tester, {
    bool fixed = false,
    void Function(String)? onCopy,
  }) async {
    final state = await _loaded(_data(fixed: fixed));
    state.source.next = SaveResult.changedOnDisk;
    await _screen(tester, state.controller, onCopySaved: onCopy);
    await tester.tap(find.text('Ana'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('property-edit')), '3');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    _close(tester);
    await tester.pumpAndSettle();
    return state.source;
  }

  testWidgets('one refused save shows one dialog and no snack', (tester) async {
    await conflictViaPeek(tester, onCopy: (_) {});
    expect(find.text('This table changed on another device'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('Changed on another device. Not saved.'), findsNothing);
  });

  testWidgets('conflict Discard my edits loads the source again', (
    tester,
  ) async {
    final source = await conflictViaPeek(tester);
    expect(find.text('Keep both'), findsNothing);
    source.next = SaveResult.saved;
    source.data = _data(
      rows: const [
        ['Zed', '9'],
      ],
    );
    final before = source.loads;
    await tester.tap(find.text('Discard my edits'));
    await tester.pumpAndSettle();
    expect(source.loads, before + 1);
    expect(find.text('Zed'), findsOneWidget);
    expect(find.text('This page changed on another device'), findsNothing);
  });

  testWidgets('conflict Keep editing brings the typed value back', (
    tester,
  ) async {
    final source = await conflictViaPeek(tester);
    source.next = SaveResult.saved;
    // The other device wrote a row above and this very cell.
    source.data = _data(
      rows: const [
        ['Zed', '9'],
        ['Ana', '7'],
      ],
    );
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.text('This page changed on another device'), findsNothing);
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(
      find.descendant(of: find.byType(BottomSheet), matching: find.text('3')),
      findsOneWidget,
    );
    _close(tester);
    await tester.pumpAndSettle();
    expect(source.saves, hasLength(2));
    final saved = source.saves.last;
    expect([...saved.edited.values, ...saved.added].single, ['Ana', '3']);
  });

  testWidgets('conflict Keep editing says what the other device wrote', (
    tester,
  ) async {
    final source = await conflictViaPeek(tester);
    source.next = SaveResult.saved;
    source.data = _data(
      rows: const [
        ['Ana', '7'],
      ],
    );
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.textContaining('is "7"'), findsOneWidget);
    _close(tester);
    await tester.pumpAndSettle();
    expect(source.saves.last.edited, {
      0: ['Ana', '3'],
    });
  });

  testWidgets('conflict Keep both hands the refused changes to the source', (
    tester,
  ) async {
    final opened = <String>[];
    final source = await conflictViaPeek(tester, onCopy: opened.add);
    await tester.tap(find.text('Keep both'));
    await tester.pumpAndSettle();
    expect(source.copies.single.edited[0], ['Ana', '3']);
    expect(opened, ['/copy.csv']);
    expect(find.text('This table changed on another device'), findsNothing);
  });

  testWidgets('conflict Keep both failing shows one snack', (tester) async {
    final opened = <String>[];
    final state = await _loaded(_data());
    state.source.next = SaveResult.changedOnDisk;
    state.source.copyPath = null;
    await _screen(tester, state.controller, onCopySaved: opened.add);
    await state.controller.commitRow(0, ['Ana', '3']);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep both'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Could not save a copy'), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets('kind database shows the same dialog without Keep both', (
    tester,
  ) async {
    await conflictViaPeek(tester, fixed: true);
    expect(find.text('This page changed on another device'), findsOneWidget);
    expect(find.text('Discard my edits'), findsOneWidget);
    expect(find.text('Keep both'), findsNothing);
  });

  testWidgets('checkbox reads TRUE, True, yes and YES as checked', (
    tester,
  ) async {
    final state = await _loaded(
      _data(
        columns: _boxColumns,
        rows: const [
          ['A', 'TRUE'],
          ['B', 'True'],
          ['C', 'yes'],
          ['D', 'YES'],
          ['E', 'no'],
        ],
      ),
    );
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _screen(tester, state.controller);
    for (final name in ['A', 'B', 'C', 'D']) {
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Checkbox>(_peekCheckbox()).value,
        isTrue,
        reason: name,
      );
      _close(tester);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('E'));
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(_peekCheckbox()).value, isFalse);
  });

  Future<void> tick(
    WidgetTester tester,
    List<List<String>> rows,
    String title,
  ) async {
    final state = await _loaded(_data(columns: _boxColumns, rows: rows));
    await _screen(tester, state.controller);
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
    await tester.tap(_peekCheckbox());
    await tester.pumpAndSettle();
    _close(tester);
    await tester.pumpAndSettle();
    final row = rows.indexWhere((r) => r[0] == title);
    lastWritten = state.source.saves.single.edited[row]![1];
  }

  testWidgets('ticking writes the spelling the column already uses', (
    tester,
  ) async {
    await tick(tester, const [
      ['A', 'yes'],
      ['B', 'no'],
      ['C', ''],
    ], 'C');
    expect(lastWritten, 'yes');
  });

  testWidgets('ticking follows TRUE and FALSE', (tester) async {
    await tick(tester, const [
      ['A', 'TRUE'],
      ['B', 'FALSE'],
      ['C', ''],
    ], 'C');
    expect(lastWritten, 'TRUE');
  });

  testWidgets('ticking with no other values writes Yes', (tester) async {
    await tick(tester, const [
      ['A', ''],
    ], 'A');
    expect(lastWritten, 'Yes');
  });

  testWidgets('unticking writes the matching negative', (tester) async {
    await tick(tester, const [
      ['A', 'yes'],
      ['B', 'no'],
    ], 'A');
    expect(lastWritten, 'no');
    await tick(tester, const [
      ['A', 'TRUE'],
      ['B', 'FALSE'],
    ], 'A');
    expect(lastWritten, 'FALSE');
  });

  testWidgets('long press on a file card copies the row as TSV', (
    tester,
  ) async {
    final clip = _captureClipboard(tester);
    final state = await _loaded(_data());
    await _screen(tester, state.controller);
    await tester.longPress(find.text('Ana'));
    await tester.pumpAndSettle();
    expect(clip.single, 'Name\tQty\nAna\t1');
    expect(find.text('Copied'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
  });

  testWidgets('long press on a kind card does not copy', (tester) async {
    final clip = _captureClipboard(tester);
    final state = await _loaded(_data(fixed: true));
    await _screen(tester, state.controller);
    await tester.longPress(find.text('Ana'));
    await tester.pumpAndSettle();
    expect(clip, isEmpty);
    expect(find.text('Copied'), findsNothing);
  });

  testWidgets('tapping a read-only field in the peek copies its value', (
    tester,
  ) async {
    final clip = _captureClipboard(tester);
    final state = await _loaded(_data(readOnly: true));
    await _screen(tester, state.controller);
    await tester.tap(find.text('Ana'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(BottomSheet), matching: find.text('1')),
    );
    await tester.pumpAndSettle();
    expect(clip.single, '1');
    expect(find.text('Copied'), findsOneWidget);
  });
}

const _boxColumns = [
  TableColumn('Name', ColumnType.text),
  TableColumn('Done', ColumnType.checkbox),
];
String? lastWritten;

void _close(WidgetTester tester) =>
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();

Finder _dialogField() => find.descendant(
  of: find.byType(AlertDialog),
  matching: find.byType(TextField),
);

Finder _peekCheckbox() => find.descendant(
  of: find.byType(BottomSheet),
  matching: find.byType(Checkbox),
);

Future<void> _openColumn(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(const Key('database-more')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Columns…'));
  await tester.pumpAndSettle();
  await tester.tap(
    find.descendant(of: find.byType(BottomSheet), matching: find.text(name)),
  );
  await tester.pumpAndSettle();
}

List<String> _captureClipboard(WidgetTester tester) {
  final clip = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        clip.add((call.arguments as Map)['text'] as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return clip;
}
