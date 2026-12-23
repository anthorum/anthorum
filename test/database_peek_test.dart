import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum/table/database_controller.dart';
import 'package:anthorum/table/record_peek.dart';
import 'package:anthorum/widgets/snack.dart';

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

Future<({WidgetTester tester, _Source source, DatabaseController controller})>
    _open(WidgetTester tester, {Map<int, String> lockedRows = const {}, void Function(String)? onOpenUrl, int row = 0}) async {
  final source = _Source(lockedRows: lockedRows);
  final controller = DatabaseController(source);
  await controller.load();
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Builder(builder: (context) => TextButton(
        onPressed: () => showRecordPeek(
          context,
          controller: controller,
          row: row,
          onOpenUrl: onOpenUrl,
        ),
        child: const Text('Peek'),
      )),
    ),
  ));
  await tester.tap(find.text('Peek'));
  await tester.pumpAndSettle();
  return (tester: tester, source: source, controller: controller);
}

IconButton _button(WidgetTester tester, String tooltip) => tester.widget<IconButton>(
    find.ancestor(of: find.byTooltip(tooltip), matching: find.byType(IconButton)));

void main() {
  testWidgets('shows title, properties and navigation controls', (tester) async {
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
    expect(state.source.saves.single.edited[0], ['Mara', 'm@x.org', 'Engineer', 'Team A']);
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
    expect(state.source.saves.single.edited[0], ['Mara', 'm@x.org', 'Engineer', 'Team A']);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    expect(state.source.saves, hasLength(1));
  });

  testWidgets('no change does not save and action snack expires', (tester) async {
    final state = await _open(tester);
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    expect(state.source.saves, isEmpty);

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(
      builder: (context) => TextButton(
        onPressed: () => showSnack(
          context,
          'Saved 1 change',
          persist: false,
          action: SnackBarAction(label: 'Undo', onPressed: () {}),
        ),
        child: const Text('Show snack'),
      ),
    ))));
    await tester.tap(find.text('Show snack'));
    await tester.pump();
    expect(find.text('Saved 1 change'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    await tester.pump(const Duration(seconds: 7)); // timer starts once the entry animation ends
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
    expect(state.source.saves.single.edited[0], ['Mara', 'm@x.org', 'Designer', 'Team A']);
    expect(find.text('Saved 2 changes'), findsOneWidget);
  });

  testWidgets('next commits edits and moves to the next visible row', (tester) async {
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
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(
      builder: (context) => TextButton(
        onPressed: () => showRecordPeek(
          context,
          controller: controller,
          row: 0,
          onOpenPath: (path) => opened = path,
        ),
        child: const Text('Peek'),
      ),
    ))));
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

  testWidgets('search constrains navigation to controller rows', (tester) async {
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
    await state.controller.commitRow(0, ['Mara', 'changed', 'Engineer', 'Team A']);
    showSnack(tester.element(find.text('Peek')), 'Saved 1 change', action: SnackBarAction(label: 'Undo', onPressed: () async { await state.controller.undo(); }));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(state.source.saves.last.edited[0], ['Mara', 'mara@x.org', 'Engineer', 'Team A']);
    expect(state.controller.canUndo, isFalse);
  });

  testWidgets('locked row displays read only state', (tester) async {
    final source = _Source(lockedRows: const {1: 'pack'});
    final controller = DatabaseController(source);
    await controller.load();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (context) => TextButton(onPressed: () => showRecordPeek(context, controller: controller, row: 1), child: const Text('Peek'))))));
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

  testWidgets('T56 open button opens an email, also on a locked row', (tester) async {
    final opened = <String>[];
    await _open(tester, lockedRows: {0: 'ext'}, onOpenUrl: opened.add);
    await tester.tap(find.byKey(const Key('property-open-Email')));
    expect(opened, ['mailto:mara@x.org']);
  });

  testWidgets('T56 no open button without an opener', (tester) async {
    await _open(tester);
    expect(find.byKey(const Key('property-open-Email')), findsNothing);
  });
}
