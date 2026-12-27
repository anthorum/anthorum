import 'dart:async';

import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/table/display_sheet.dart';
import 'package:anthorum_core/table.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/load_only_source.dart';

/// Each save waits until the test answers it.
class _Source extends LoadOnlySource {
  List<List<String>> rows = [
    ['Ana', '1'],
    ['Bo', '2'],
  ];
  final saves = <TableChanges>[];
  bool unreadable = false;
  final _answers = <Completer<SaveResult>>[];

  @override
  Future<TableData> load() async => unreadable
      ? throw StateError('unreadable')
      : TableData(
          title: 'People',
          columns: const [
            TableColumn('Name', ColumnType.text),
            TableColumn('Qty', ColumnType.text),
          ],
          rows: [for (final row in rows) List.of(row)],
        );

  @override
  Future<SaveResult> save(TableChanges changes) {
    saves.add(changes);
    _answers.add(Completer());
    return _answers.last.future;
  }

  final copies = <TableChanges>[];

  @override
  Future<String?> saveCopy(TableChanges changes) async {
    copies.add(changes);
    return 'copy.csv';
  }

  Future<void> answer(SaveResult result) async {
    if (result == SaveResult.saved) {
      saves.last.edited.forEach((row, values) => rows[row] = List.of(values));
    }
    _answers.last.complete(result);
    await pumpEventQueue();
  }
}

void main() {
  late _Source source;
  late DatabaseController controller;
  setUp(() async {
    source = _Source();
    controller = DatabaseController(source);
    await controller.load();
  });

  test('edits during a slow write are shown, then written in order', () async {
    final results = [
      controller.commitRow(0, ['Ana', '10']),
      controller.commitRow(1, ['Bo', '20']),
      controller.commitRow(0, ['Anna', '10']),
    ];
    expect(controller.data!.rows, [
      ['Anna', '10'],
      ['Bo', '20'],
    ]);
    for (var i = 1; i <= 3; i++) {
      expect(source.saves, hasLength(i));
      await source.answer(SaveResult.saved);
    }
    expect(await Future.wait(results), everyElement(SaveResult.saved));
    expect(source.rows, [
      ['Anna', '10'],
      ['Bo', '20'],
    ]);
    unawaited(controller.undo());
    expect(source.saves.last.edited, {
      0: ['Ana', '10'],
    });
  });

  test('a refused write takes nothing from the one after it', () async {
    final first = controller.commitRow(0, ['Ana', '10']);
    final second = controller.commitRow(0, ['Anna', '10']);
    await source.answer(SaveResult.failed);
    expect(await first, SaveResult.failed);
    expect(source.saves.last.edited, {
      0: ['Anna', '1'],
    });
    await source.answer(SaveResult.failed);
    expect(await second, SaveResult.failed);
    expect(controller.data!.rows.first, ['Ana', '1']);
  });

  test('an edit behind a conflict waits for the answer', () async {
    final first = controller.commitRow(0, ['Ana', '10']);
    final second = controller.commitRow(1, ['Bo', '20']);
    await source.answer(SaveResult.changedOnDisk);
    expect(await first, SaveResult.changedOnDisk);
    expect(source.saves, hasLength(1));
    // The other device wrote a row above.
    source.rows.insert(0, ['Zed', '9']);
    await controller.reload();
    await pumpEventQueue();
    expect(source.saves.last.edited, {
      2: ['Bo', '20'],
    });
    await source.answer(SaveResult.saved);
    expect(await second, SaveResult.saved);
  });

  test('edits after a failed reload are written, not kept waiting', () async {
    controller.conflictScreen = source;
    final refused = controller.commitRow(0, ['Ana', '10']);
    await source.answer(SaveResult.changedOnDisk);
    expect(await refused, SaveResult.changedOnDisk);
    source.unreadable = true;
    await controller.discardEdits();
    final next = controller.commitRow(1, ['Bo', '20']);
    expect(source.saves, hasLength(2));
    await source.answer(SaveResult.saved);
    expect(await next, SaveResult.saved);
  });

  test('a waiting edit does not replace a change of the same cell', () async {
    controller.conflictScreen = source;
    unawaited(controller.commitRow(0, ['Ana', '10']));
    final second = controller.commitRow(1, ['Bo', '20']);
    await source.answer(SaveResult.changedOnDisk);
    source.rows[1][1] = '7';
    await controller.reload();
    expect(await second, SaveResult.failed);
    expect(source.saves, hasLength(1));
    expect(controller.data!.rows[1], ['Bo', '7']);
  });

  test('Discard my edits drops the waiting edit too', () async {
    unawaited(controller.commitRow(0, ['Ana', '10']));
    final second = controller.commitRow(1, ['Bo', '20']);
    await source.answer(SaveResult.changedOnDisk);
    await controller.discardEdits();
    expect(await second, isNot(SaveResult.saved));
    expect(source.saves, hasLength(1));
    expect(controller.data!.rows[1], ['Bo', '2']);
  });

  test('Keep both puts the waiting edits in the copy too', () async {
    unawaited(controller.commitRow(0, ['Ana', '10']));
    final second = controller.commitRow(1, ['Bo', '20']);
    final third = controller.commitRow(0, ['Anna', '10']);
    await source.answer(SaveResult.changedOnDisk);
    expect(await controller.saveCopy(), 'copy.csv');
    expect(source.copies.single.edited, {
      0: ['Anna', '10'],
      1: ['Bo', '20'],
    });
    expect(await second, SaveResult.saved);
    expect(await third, SaveResult.saved);
    expect(source.saves, hasLength(1));
    expect(controller.canUndo, isFalse);
  });

  test('a waiting edit is written after the table is closed', () async {
    unawaited(controller.commitRow(0, ['Ana', '10']));
    final second = controller.commitRow(1, ['Bo', '20']);
    controller.dispose();
    await source.answer(SaveResult.saved);
    await source.answer(SaveResult.saved);
    expect(await second, SaveResult.saved);
    expect(source.rows[1], ['Bo', '20']);
  });

  testWidgets('Keep editing opens the refused row beside another open one', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DatabaseScreen(
            controller: controller,
            title: 'People',
            icon: Icons.people,
            initialLayout: ViewLayout.table,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    controller.openRecords.add(_Open(1));
    unawaited(controller.commitRow(0, ['Ana', '10']));
    await tester.runAsync(() => source.answer(SaveResult.changedOnDisk));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(BottomSheet), matching: find.text('10')),
      findsOneWidget,
    );
  });

  testWidgets('the pin switch says what the table does', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    for (final (width, pinned) in [(400.0, false), (1000.0, true)]) {
      tester.view.physicalSize = Size(width, 1200);
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey(width),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showDisplaySheet(
                  context,
                  controller: controller,
                  layout: ViewLayout.table,
                  onLayout: (_) {},
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SwitchListTile>(find.byKey(const Key('display-pin')))
            .value,
        pinned,
      );
    }
  });
}

class _Open implements OpenRecord {
  _Open(this.openRow);
  @override
  final int openRow;

  @override
  void copied(Map<int, List<String>> edited) {}
}
