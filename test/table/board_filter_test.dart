import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/gantt_view.dart';
import 'package:anthorum/widgets/unified_board.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/filter_editor.dart';
import '../support/temp_dir.dart';

const _entity = NoteRef(id: 'p', path: 'p.typ', title: 'P', outgoingLinks: []);

const _tasks = [
  TaskRef(id: 'g1', notePath: 'p.typ', text: 'Goal one', status: 'doing'),
  TaskRef(
    id: 'a',
    notePath: 'p.typ',
    text: 'Fix sync',
    priority: 'urgent',
    tags: ['g1', 'app'],
    scheduled: '2026-12-01',
    due: '2026-12-06',
  ),
  TaskRef(
    id: 'b',
    notePath: 'p.typ',
    text: 'Write docs',
    priority: 'high',
    tags: ['g1'],
    scheduled: '2026-12-02',
    due: '2026-12-03',
  ),
  TaskRef(id: 'c', notePath: 'p.typ', text: 'Paint shed', priority: 'low'),
];

late Vault _vault;
String? _saved;

Future<void> _open(WidgetTester tester, {String layout = 'columns'}) async {
  tester.view.physicalSize = const Size(1000, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final dir = (await tester.runAsync(
    () => Directory.systemTemp.createTemp('board-filter'),
  ))!;
  addTearDown(() => deleteTempDir(dir));
  _vault = Vault(dir);
  await tester.runAsync(() async {
    await _vault.storage.createDirectory('boards');
    await writeBoard(
      _vault.storage,
      Board(id: 'p', title: 'P', scopeEntity: 'p', layout: layout),
    );
  });
  await _pump(tester);
}

Future<void> _pump(WidgetTester tester) async {
  final index = VaultIndex(
    notesByPath: const {'p.typ': _entity},
    backlinksByTarget: const {},
    tasks: _tasks,
  );
  await tester.pumpWidget(
    MaterialApp(
      home: UnifiedBoard(
        key: UniqueKey(),
        entity: _entity,
        vault: _vault,
        index: index,
        setStatus: (_, _) async {},
        mutateNote: (_, _) async => true,
        refreshIndex: () async => index,
        savedView: _saved,
        onViewChanged: (view) => _saved = view,
      ),
    ),
  );
  await _settle(tester, find.text('Fix sync'));
}

Future<void> _settle(WidgetTester tester, Finder until) async {
  for (var i = 0; i < 300 && until.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String text) async {
  final target = find.text(text).last;
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _closeSheet(WidgetTester tester) async {
  await tester.tapAt(const Offset(500, 20));
  await tester.pumpAndSettle();
}

Future<void> _openFilter(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Filter and group'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => _saved = null);

  testWidgets('a priority filter holds in Kanban and Gantt and is kept', (
    tester,
  ) async {
    GanttView.debugToday = DateTime(2026, 12, 2);
    addTearDown(() => GanttView.debugToday = null);
    await _open(tester);
    expect(find.text('Paint shed'), findsOneWidget);

    await _openFilter(tester);
    await startFilter(tester, 'Priority', 'is any of');
    await tapFilterChip(tester, 'urgent');
    await tapFilterChip(tester, 'high');
    // The board behind the open sheet has changed already.
    expect(find.text('Paint shed'), findsNothing);
    await tapShown(tester, filterDone);
    await _closeSheet(tester);
    expect(find.text('Fix sync'), findsOneWidget);
    expect(find.text('Write docs'), findsOneWidget);
    expect(find.text('Paint shed'), findsNothing);

    await tester.tap(find.byTooltip('Gantt'));
    await _settle(tester, find.byType(GanttView));
    expect(find.byKey(const ValueKey('gantt-row-a')), findsOneWidget);
    // The tray has only tasks that pass.
    expect(find.textContaining('without dates'), findsNothing);

    // Opened again on this device, the filter is still on.
    await _pump(tester);
    expect(find.text('Paint shed'), findsNothing);
    await tester.tap(find.byTooltip('Remove'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Remove'), findsNothing);
    // Paint shed; Goal one is the parent of the other two, a row of its own.
    expect(find.textContaining('1 task without dates'), findsOneWidget);
    expect(find.byKey(const ValueKey('gantt-row-g1')), findsOneWidget);
  });

  testWidgets('groups cards under their goal in a column', (tester) async {
    await _open(tester);
    await _openFilter(tester);
    await _tap(tester, 'Group by: None');
    await _tap(tester, 'Parent');
    await _closeSheet(tester);
    expect(find.text('Goal one · 2'), findsOneWidget);
    // One heading in Todo, one in In progress.
    expect(find.text('No parent · 1'), findsNWidgets(2));
    expect(find.text('By parent'), findsOneWidget);
  });

  testWidgets('a task with two tags shows in both Gantt groups', (
    tester,
  ) async {
    GanttView.debugToday = DateTime(2026, 12, 2);
    addTearDown(() => GanttView.debugToday = null);
    await _open(tester, layout: 'gantt');
    await _openFilter(tester);
    await _tap(tester, 'Group by: None');
    await _tap(tester, 'Tags');
    await _closeSheet(tester);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('gantt-row-a')), findsNWidgets(2));
  });

  testWidgets('a task added in Kanban is there after switching to Gantt', (
    tester,
  ) async {
    await _open(tester);
    await tester.tap(find.byKey(const Key('board-add-task')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('board-new-task-text')),
      'Buy cable',
    );
    await tester.pump();
    await tester.tap(find.text('Add'));
    await _settle(tester, find.text('Buy cable'));
    await tester.tap(find.byTooltip('Gantt'));
    await _settle(tester, find.byType(GanttView));
    await tester.tap(find.byTooltip('Show'));
    await tester.pumpAndSettle();
    expect(find.text('Buy cable'), findsOneWidget);
  });

  testWidgets('words find tasks', (tester) async {
    await _open(tester);
    await _openFilter(tester);
    await tester.enterText(find.byType(TextField).last, 'docs');
    await tester.pumpAndSettle();
    await _closeSheet(tester);
    expect(find.text('Write docs'), findsOneWidget);
    expect(find.text('Fix sync'), findsNothing);
  });

  testWidgets('a view is saved, opened, saved over and removed', (
    tester,
  ) async {
    _saved = null;
    await _open(tester, layout: 'gantt');
    Future<List<Map>> views() async =>
        ((await tester.runAsync(
                  () => readBoard(_vault.storage, 'p'),
                ))!.extra['views']
                as List)
            .cast<Map>();
    Future<void> sheet() async {
      await tester.tap(find.byKey(const ValueKey('board-filter')));
      await tester.pumpAndSettle();
    }

    Future<void> save(String name) async {
      await _tap(tester, 'Save as view');
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        name,
      );
      await _tap(tester, 'Save');
      await _settle(tester, find.text('Saved view $name'));
    }

    await sheet();
    expect(find.text('Save as view'), findsNothing, reason: 'nothing to save');
    await tester.enterText(find.byType(TextField), 'docs');
    await tester.pumpAndSettle();
    await save('Docs');
    final first = (await views()).single;
    expect(
      (first['name'], first['board'], first['search']),
      ('Docs', 'gantt', 'docs'),
    );

    // Cleared and on another board view, one tap brings it all back.
    await tester.tap(find.byTooltip('Remove').first);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Remove'), findsNothing);
    await tester.tap(find.byTooltip('Kanban'));
    await _settle(tester, find.text('Backlog'));
    expect(find.byType(GanttView), findsNothing);
    await sheet();
    await _tap(tester, 'Docs');
    await _settle(tester, find.byType(GanttView));
    expect(find.text('Write docs'), findsWidgets);
    expect(find.text('Fix sync'), findsNothing);

    // The same name saves over it.
    await sheet();
    await tester.enterText(find.byType(TextField), 'sync');
    await tester.pumpAndSettle();
    await save('Docs');
    final second = (await views()).single;
    expect(second['id'], first['id']);
    expect(second['search'], 'sync');

    await sheet();
    await tester.tap(find.byTooltip('Remove view'));
    await _settle(tester, find.text('Removed view Docs'));
    expect(await views(), isEmpty);
    await _tap(tester, 'Undo');
    for (var i = 0; i < 300 && (await views()).isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect((await views()).single['name'], 'Docs');
  });
}
