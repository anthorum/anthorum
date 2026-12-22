import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/task_edit_sheet.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/table.dart' show ColumnType, TableColumn;

const _task = TaskRef(
  id: 't',
  notePath: 'notes/a.typ',
  text: 'Write report',
  priority: 'high',
  due: '2026-12-01',
);

class _Calls {
  final text = <String>[];
  final status = <String>[];
  final field = <String>[];
  var opened = 0;
}

Future<_Calls> _pump(WidgetTester tester) async {
  final calls = _Calls();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: TaskEditSheet(
          task: _task,
          onSetText: (t, text) async => calls.text.add('${t.id}|$text'),
          onSetStatus: (t, s) async => calls.status.add('${t.id}|$s'),
          onSetField: (t, f, v) async => calls.field.add('${t.id}|$f|$v'),
          onOpenNote: () => calls.opened++,
        ),
      ),
    ),
  );
  return calls;
}

void main() {
  testWidgets('shows the task text and an Open note button', (tester) async {
    await _pump(tester);
    final field = tester.widget<TextField>(
      find.byKey(const Key('task-edit-text')),
    );
    expect(field.controller!.text, 'Write report');
    expect(find.text('Open note'), findsOneWidget);
  });

  testWidgets('Save writes the changed text once', (tester) async {
    final calls = await _pump(tester);
    await tester.enterText(
      find.byKey(const Key('task-edit-text')),
      'Write report v2',
    );
    await tester.tap(find.byKey(const Key('task-edit-save')));
    await tester.pump();
    expect(calls.text, ['t|Write report v2']);
    expect(calls.field, isEmpty);
  });

  testWidgets('choosing a priority and a status calls the writers', (
    tester,
  ) async {
    final calls = await _pump(tester);
    await tester.tap(find.byKey(const Key('task-edit-priority-low')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('task-edit-status-doing')));
    await tester.pump();
    expect(calls.field, ['t|priority|low']);
    expect(calls.status, ['t|doing']);
  });

  testWidgets('Open note calls back', (tester) async {
    final calls = await _pump(tester);
    await tester.tap(find.text('Open note'));
    await tester.pump();
    expect(calls.opened, 1);
  });

  testWidgets('a parent is picked, cleared and saved once', (tester) async {
    const phase = TaskRef(id: 'p', notePath: 'notes/a.typ', text: 'Phase 1');
    final set = <String?>[];
    Future<void> pump(TaskRef? parent) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TaskEditSheet(
            key: UniqueKey(),
            task: _task,
            onSetText: (_, _) async {},
            onSetStatus: (_, _) async {},
            onSetField: (_, _, _) async {},
            parent: parent,
            onPickParent: () async => phase,
            onSetParent: (_, parent) async => set.add(parent?.id),
          ),
        ),
      ),
    );
    await pump(null);
    await tester.tap(find.byKey(const Key('task-edit-parent')));
    await tester.pumpAndSettle();
    expect(find.text('Phase 1'), findsOneWidget);
    expect(set, isEmpty);
    await tester.tap(find.byKey(const Key('task-edit-save')));
    await tester.pumpAndSettle();
    await pump(phase);
    await tester.tap(find.byTooltip('No parent'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('task-edit-save')));
    await tester.pumpAndSettle();
    expect(set, ['p', null]);
  });

  testWidgets('done-when and files show, a file opens, neither when absent', (
    tester,
  ) async {
    const card = TaskRef(
      id: 't',
      notePath: 'notes/a.typ',
      text: 'Fix the chart',
      properties: {
        'done-when': 'The bars line up',
        'files': 'lib/widgets/gantt_view.dart#GanttView, tool/roadmap.py',
      },
    );
    final opened = <TaskFile>[];
    Future<void> pump(TaskRef task, {List<TableColumn> fields = const []}) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: TaskEditSheet(
                key: UniqueKey(),
                task: task,
                fields: fields,
                onSetText: (_, _) async {},
                onSetStatus: (_, _) async {},
                onSetField: (_, _, _) async {},
                onOpenFile: opened.add,
              ),
            ),
          ),
        );
    await pump(card);
    expect(find.text('Done when'), findsOneWidget);
    expect(find.text('The bars line up'), findsOneWidget);
    expect(find.text('tool/roadmap.py'), findsNothing);
    await tester.tap(find.text('gantt_view.dart#GanttView'));
    expect(opened, [(path: 'lib/widgets/gantt_view.dart', decl: 'GanttView')]);

    // A board's own fields are the one listing, and edit as fields do.
    await pump(
      card,
      fields: const [
        TableColumn('done-when', ColumnType.text, label: 'Done when'),
        TableColumn('files', ColumnType.text, label: 'Files'),
      ],
    );
    expect(find.byKey(const Key('task-edit-done-when')), findsNothing);
    expect(find.text('Done when'), findsOneWidget);
    expect(find.byType(ActionChip), findsNWidgets(2));
    expect(find.byKey(const Key('task-edit-field-files')), findsNothing);
    await tester.tap(find.byKey(const Key('task-edit-files-change')));
    await tester.pump();
    expect(find.byKey(const Key('task-edit-field-files')), findsOneWidget);
    expect(find.byType(ActionChip), findsNothing);

    await pump(_task);
    expect(find.text('Done when'), findsNothing);
    expect(find.byType(ActionChip), findsNothing);
  });
}
