import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/record_peek.dart';
import 'package:anthorum_ui/ds/snack.dart';

import '../support/load_only_source.dart';

class _Source extends LoadOnlySource {
  _Source({this.lockedRows = const {}});

  final Map<int, String> lockedRows;
  SaveResult result = SaveResult.saved;
  List<List<String>>? next;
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
    rows: next ?? rows,
    rowPaths: [
      for (final row in next ?? rows) 'notes/${row.first.toLowerCase()}.typ',
    ],
    lockedRows: lockedRows,
    fixedColumns: true,
  );

  @override
  Future<SaveResult> save(TableChanges changes) async {
    saves.add(changes);
    return result;
  }
}

Future<({WidgetTester tester, _Source source, DatabaseController controller})>
_open(
  WidgetTester tester, {
  Map<int, String> lockedRows = const {},
  void Function(String)? onOpenUrl,
  int row = 0,
}) async {
  final source = _Source(lockedRows: lockedRows);
  final controller = DatabaseController(source);
  await controller.load();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showRecordPeek(
              context,
              controller: controller,
              row: row,
              onOpenUrl: onOpenUrl,
              onOpenPath: (_) {},
            ),
            child: const Text('Peek'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Peek'));
  await tester.pumpAndSettle();
  return (tester: tester, source: source, controller: controller);
}

IconButton _button(WidgetTester tester, String tooltip) =>
    tester.widget<IconButton>(
      find.ancestor(
        of: find.byTooltip(tooltip),
        matching: find.byType(IconButton),
      ),
    );

void main() {
  testWidgets('shows title, properties and navigation controls', (
    tester,
  ) async {
    await _open(tester);
    expect(find.text('Mara'), findsOneWidget);
    expect(find.text('Email'), findsOneWidget);
    expect(find.text('Role'), findsOneWidget);
    expect(find.text('Part of'), findsOneWidget);
    expect(find.text('Name'), findsNothing);
    expect(find.byTooltip('Previous record'), findsOneWidget);
    expect(find.byTooltip('Next record'), findsOneWidget);
    expect(find.byKey(const Key('peek-open-page')), findsOneWidget);
  });

  testWidgets('commits pending edits on close and offers undo', (tester) async {
    final state = await _open(tester);
    await tester.tap(find.text('mara@x.org'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('property-edit')), 'm@x.org');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    expect(state.source.saves, hasLength(1));
    expect(state.source.saves.single.edited[0], [
      'Mara',
      'm@x.org',
      'Engineer',
      'Team A',
    ]);
    expect(find.text('Saved 1 change'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);
  });

  testWidgets('an edit is saved when the app goes out of view', (tester) async {
    final state = await _open(tester);
    await tester.tap(find.text('mara@x.org'));
    await tester.pumpAndSettle();
    // Still being typed: the text is not handed over yet.
    await tester.enterText(find.byKey(const Key('property-edit')), 'm@x.org');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(state.source.saves, isEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    await tester.pump();
    expect(state.source.saves.single.edited[0], [
      'Mara',
      'm@x.org',
      'Engineer',
      'Team A',
    ]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    expect(state.source.saves, hasLength(1));
  });

  testWidgets('no change does not save and action snack expires', (
    tester,
  ) async {
    final state = await _open(tester);
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    expect(state.source.saves, isEmpty);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showSnack(
                context,
                'Saved 1 change',
                persist: false,
                action: SnackBarAction(label: 'Undo', onPressed: () {}),
              ),
              child: const Text('Show snack'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Show snack'));
    await tester.pump();
    expect(find.text('Saved 1 change'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    await tester.pump(
      const Duration(seconds: 7),
    ); // timer starts once the entry animation ends
    await tester.pumpAndSettle();
    expect(find.text('Saved 1 change'), findsNothing);
  });

  testWidgets('two changed cells report two changes', (tester) async {
    final state = await _open(tester);
    await tester.tap(find.text('mara@x.org'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('property-edit')), 'm@x.org');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.tap(find.text('Engineer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Designer').last);
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    expect(state.source.saves.single.edited[0], [
      'Mara',
      'm@x.org',
      'Designer',
      'Team A',
    ]);
    expect(find.text('Saved 2 changes'), findsOneWidget);
  });

  testWidgets('next commits edits and moves to the next visible row', (
    tester,
  ) async {
    await _open(tester);
    await tester.tap(find.text('mara@x.org'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('property-edit')), 'new@x.org');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.tap(find.byTooltip('Next record'));
    await tester.pumpAndSettle();
    expect(find.text('Teo'), findsOneWidget);
    expect(find.text('teo@x.org'), findsOneWidget);
    final previous = _button(tester, 'Previous record');
    expect(previous.onPressed, isNotNull);
    expect(_button(tester, 'Next record').onPressed, isNotNull);
  });

  testWidgets('open page closes after committing the edit', (tester) async {
    final source = _Source();
    final controller = DatabaseController(source);
    await controller.load();
    String? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showRecordPeek(
                context,
                controller: controller,
                row: 0,
                onOpenPath: (path) => opened = path,
              ),
              child: const Text('Peek'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Peek'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('mara@x.org'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('property-edit')), 'm@x.org');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.tap(find.byKey(const Key('peek-open-page')));
    await tester.pumpAndSettle();
    expect(source.saves, hasLength(1));
    expect(opened, 'notes/mara.typ');
    expect(find.byType(BottomSheet), findsNothing);
  });

  testWidgets('search constrains navigation to controller rows', (
    tester,
  ) async {
    final state = await _open(tester);
    state.controller.setSearch('Ines');
    await tester.pumpAndSettle();
    expect(state.controller.rows, [2]);
    expect(_button(tester, 'Next record').onPressed, isNull);
    expect(_button(tester, 'Previous record').onPressed, isNull);
  });

  testWidgets('undo restores the prior values', (tester) async {
    final state = await _open(tester);
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    await state.controller.commitRow(0, [
      'Mara',
      'changed',
      'Engineer',
      'Team A',
    ]);
    showSnack(
      tester.element(find.text('Peek')),
      'Saved 1 change',
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () async {
          await state.controller.undo();
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(state.source.saves.last.edited[0], [
      'Mara',
      'mara@x.org',
      'Engineer',
      'Team A',
    ]);
    expect(state.controller.canUndo, isFalse);
  });

  testWidgets('locked row displays read only state', (tester) async {
    final source = _Source(lockedRows: const {1: 'pack'});
    final controller = DatabaseController(source);
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showRecordPeek(context, controller: controller, row: 1),
              child: const Text('Peek'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Peek'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Installed pack'), findsWidgets);
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    expect(source.saves, isEmpty);
    expect(lockReasonText('ext'), 'Imported file');
    expect(lockReasonText('pack'), 'Installed pack');
    expect(lockReasonText('openlabtwin'), 'Lab record');
    expect(lockReasonText('other'), 'Read-only');
  });

  testWidgets('source conflict and failure are surfaced', (tester) async {
    final state = await _open(tester);
    state.controller.conflictScreen = tester; // A screen that will ask.
    state.source.result = SaveResult.changedOnDisk;
    await tester.tap(find.text('mara@x.org'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('property-edit')), 'changed');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    expect(state.controller.hasConflict, isTrue);
    // The screen's conflict dialog reports it; the peek shows no second message.
    expect(find.text('Changed on another device. Not saved.'), findsNothing);
    state.source.result = SaveResult.failed;
    await state.controller.reload(); // The screen's answer.
    await tester.pumpAndSettle();
    await tester.tap(find.text('Peek'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('mara@x.org'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('property-edit')), 'again');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Could not save.'), findsOneWidget);
  });

  testWidgets('T56 open button opens an email, also on a locked row', (
    tester,
  ) async {
    final opened = <String>[];
    await _open(tester, lockedRows: {0: 'ext'}, onOpenUrl: opened.add);
    await tester.tap(find.byKey(const Key('property-open-Email')));
    expect(opened, ['mailto:mara@x.org']);
  });

  testWidgets('T56 no open button without an opener', (tester) async {
    await _open(tester);
    expect(find.byKey(const Key('property-open-Email')), findsNothing);
  });

  Future<void> typeEmail(WidgetTester tester, String text) async {
    await tester.tap(find.text('mara@x.org'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('property-edit')), text);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
  }

  Future<void> close(WidgetTester tester) async {
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
  }

  testWidgets('a failed save on closing brings the typed value back', (
    tester,
  ) async {
    final state = await _open(tester);
    state.source.result = SaveResult.failed;
    await typeEmail(tester, 'typed@x.org');
    await close(tester);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.text('typed@x.org'), findsOneWidget);
    state.source.result = SaveResult.saved;
    await close(tester);
    expect(state.source.saves.last.edited[0]![1], 'typed@x.org');
    expect(find.text('Discard your changes?'), findsNothing);
    expect(state.controller.data!.rows[0][1], 'typed@x.org');
  });

  testWidgets('a table that is gone still saves its record', (tester) async {
    final source = _Source(lockedRows: const {});
    final controller = DatabaseController(source);
    await controller.load();
    late BuildContext table;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            table = context;
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pumpWidget(const SizedBox());
    expect(table.mounted, isFalse);
    expect(
      await commitRowWithSnack(table, controller, 0, [
        'Mara',
        'typed@x.org',
        'Engineer',
        'Team A',
      ], count: 1),
      SaveResult.saved,
    );
    expect(source.saves, hasLength(1));
  });

  testWidgets('Discard after a failed save ends it', (tester) async {
    final state = await _open(tester);
    state.source.result = SaveResult.failed;
    await typeEmail(tester, 'typed@x.org');
    await close(tester);
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(state.controller.data!.rows[0][1], 'mara@x.org');
  });

  testWidgets('Next stays on a record that could not be saved', (tester) async {
    final state = await _open(tester);
    state.source.result = SaveResult.failed;
    await typeEmail(tester, 'typed@x.org');
    await tester.tap(find.byTooltip('Next record'));
    await tester.pumpAndSettle();
    expect(find.text('typed@x.org'), findsOneWidget);
    expect(find.textContaining('Your changes are still here'), findsOneWidget);
    state.source.result = SaveResult.saved;
    await tester.tap(find.byTooltip('Next record'));
    await tester.pumpAndSettle();
    expect(find.text('Teo'), findsOneWidget);
    expect(state.source.saves.last.edited[0]![1], 'typed@x.org');
  });

  testWidgets('a reload keeps the typed value and takes the other cells', (
    tester,
  ) async {
    final state = await _open(tester);
    await typeEmail(tester, 'typed@x.org');
    // A new record above it, and another role from another device.
    state.source.next = const [
      ['Bea', 'bea@x.org', 'Engineer', 'Team A'],
      ['Mara', 'mara@x.org', 'Designer', 'Team A'],
    ];
    await state.controller.reload();
    await tester.pumpAndSettle();
    expect(find.text('typed@x.org'), findsOneWidget);
    expect(find.text('Designer'), findsOneWidget);
    await close(tester);
    expect(state.source.saves.single.edited, {
      1: ['Mara', 'typed@x.org', 'Designer', 'Team A'],
    });
  });

  testWidgets('a record that is gone asks before the typed value goes', (
    tester,
  ) async {
    final state = await _open(tester);
    await typeEmail(tester, 'typed@x.org');
    state.source.next = const [
      ['Teo', 'teo@x.org', 'Designer', 'Team B'],
    ];
    await state.controller.reload();
    await tester.pumpAndSettle();
    expect(find.textContaining('not in the table any more'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.text('typed@x.org'), findsOneWidget);
    await close(tester);
    expect(state.source.saves.single.added.single[1], 'typed@x.org');
  });
}
