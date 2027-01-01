import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/task_edit_sheet.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/property_field.dart';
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
  testWidgets('a form that was not written stays open with its text', (
    tester,
  ) async {
    var works = false;
    final set = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => TaskEditSheet(
                task: _task,
                dialog: true,
                onSetText: (_, text) async {
                  set.add(text);
                  return works;
                },
                onSetStatus: (_, _) async {},
                onSetField: (_, _, _) async => null,
              ),
            ),
            child: const Text('Edit'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'New words');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('New words'), findsOneWidget);
    works = true;
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byType(TaskEditSheet), findsNothing);
    expect(set, ['New words', 'New words']);
  });

  testWidgets('date picker month uses secondary text colour', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            return TextButton(
              onPressed: () => pickDateValue(context, '2026-12-01'),
              child: const Text('Pick'),
            );
          },
        ),
      ),
    );
    await tester.tap(find.text('Pick'));
    await tester.pumpAndSettle();
    final month = find.text('December 2026');
    expect(
      tester.widget<Text>(month).style!.color,
      Theme.of(tester.element(month)).colorScheme.onSurfaceVariant,
    );
  });
  testWidgets('on a phone the sheet has a title, closes by its handle and '
      'reaches Open page (PT.10)', (tester) async {
    tester.view
      ..physicalSize = const Size(360, 640)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAppSheet<void>(
              context,
              isScrollControlled: true,
              builder: (_) => TaskEditSheet(
                task: _task,
                onSetText: (_, _) async => null,
                onSetStatus: (_, _) async {},
                onSetField: (_, _, _) async => null,
                onOpenNote: () => opened++,
              ),
            ),
            child: const Text('Edit'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect(find.text('Edit task'), findsOneWidget);
    expect(find.byTooltip('Close'), findsNothing);
    await tester.ensureVisible(find.text('Open page'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open page'));
    expect(opened, 1);
    // the title and the handle stay while the fields scroll
    await tester.tap(find.byKey(const Key('sheet-handle')));
    await tester.pumpAndSettle();
    expect(find.byType(TaskEditSheet), findsNothing);
  });
  testWidgets('shows the task text and an Open page button', (tester) async {
    await _pump(tester);
    final field = tester.widget<TextField>(
      find.byKey(const Key('task-edit-text')),
    );
    expect(field.controller!.text, 'Write report');
    expect(find.text('Open page'), findsOneWidget);
  });

  testWidgets('Save does not wait for the board to move the card', (
    tester,
  ) async {
    final calls = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TaskEditSheet(
            task: _task,
            columns: const ['todo', 'doing', 'done'],
            onSetText: (_, text) async => calls.add(text),
            onSetStatus: (_, value) {
              calls.add(value);
              return Completer<void>().future; // a very long scan
            },
            onSetField: (_, _, _) async => null,
          ),
        ),
      ),
    );
    await tester.enterText(find.byKey(const Key('task-edit-text')), 'New');
    await tester.tap(find.byKey(const Key('task-edit-status-done')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('task-edit-save')));
    await tester.tap(find.byKey(const Key('task-edit-save')));
    await tester.pumpAndSettle();
    expect(calls, ['New', 'done']);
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
    expect(calls.field, isEmpty);
    expect(calls.status, isEmpty);
    await tester.ensureVisible(find.byKey(const Key('task-edit-save')));
    await tester.tap(find.byKey(const Key('task-edit-save')));
    await tester.pump();
    expect(calls.field, ['t|priority|low']);
    expect(calls.status, ['t|doing']);
  });

  testWidgets('board columns and Cancelled use their board labels', (
    tester,
  ) async {
    const columns = ['backlog', 'todo', 'doing', 'review', 'done', 'blocked'];
    final calls = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TaskEditSheet(
            task: _task,
            columns: columns,
            onSetText: (_, _) async => null,
            onSetStatus: (_, value) async => calls.add(value),
            onSetField: (_, _, _) async => null,
          ),
        ),
      ),
    );
    final chips = tester.widgetList<ChoiceChip>(find.byType(ChoiceChip));
    expect(chips.map((chip) => (chip.label as Text).data), [
      'Urgent',
      'High',
      'Normal',
      'Low',
      'Backlog',
      'Todo',
      'In progress',
      'Review',
      'Done',
      'Blocked',
      'Cancelled',
    ]);
    for (final column in [...columns, 'cancelled']) {
      final chip = find.byKey(Key('task-edit-status-$column'));
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pump();
    }
    await tester.ensureVisible(find.byKey(const Key('task-edit-save')));
    await tester.tap(find.byKey(const Key('task-edit-save')));
    await tester.pump();
    expect(calls, ['cancelled']);
    expect(find.text('Blocked'), findsOneWidget);
    expect(find.text('Cancelled'), findsOneWidget);
  });

  testWidgets('the picker uses the typed due date and waits for Save', (
    tester,
  ) async {
    final calls = await _pump(tester);
    final due = find.byKey(const Key('task-edit-due'));
    await tester.enterText(due, '2027-01-02');
    await tester.tap(find.byTooltip('Choose due date'));
    await tester.pumpAndSettle();
    final picker = tester.widget<CalendarDatePicker>(
      find.byType(CalendarDatePicker),
    );
    expect(picker.initialDate, DateTime(2027, 1, 2));
    await tester.tap(find.text('3'));
    await tester.pump();
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(due).controller!.text, '2027-01-03');
    expect(calls.field, isEmpty);
    await tester.tap(find.byKey(const Key('task-edit-save')));
    await tester.pumpAndSettle();
    expect(calls.field, ['t|due|2027-01-03']);
  });

  testWidgets('due takes words and refuses what is no date', (tester) async {
    final calls = await _pump(tester);
    final due = find.byKey(const Key('task-edit-due'));
    final save = find.byKey(const Key('task-edit-save'));
    await tester.enterText(due, 'when it rains');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Not a date. Try 2027-01-31 or tomorrow.'), findsOne);
    expect(calls.field, isEmpty);

    await tester.enterText(due, 'tomorrow');
    await tester.pump();
    expect(find.text('Not a date. Try 2027-01-31 or tomorrow.'), findsNothing);
    final now = DateTime.now();
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    final day = DateTime(now.year, now.month, now.day + 1);
    expect(calls.field, ['t|due|${day.toIso8601String().substring(0, 10)}']);
  });

  testWidgets('files and the active own field wait for Save', (tester) async {
    final writes = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TaskEditSheet(
            task: _task,
            fields: const [
              TableColumn('files', ColumnType.text),
              TableColumn('cost', ColumnType.number),
              TableColumn('owner', ColumnType.text),
            ],
            onSetText: (_, _) async => null,
            onSetStatus: (_, _) async {},
            onSetField: (_, _, _) async => null,
            onSetOwnField: (_, key, value) async {
              await Future<void>.value();
              writes.add('$key=$value');
              return true;
            },
          ),
        ),
      ),
    );
    Future<void> edit(String name, String value) async {
      final field = find.byKey(Key('task-edit-field-$name'));
      final target = find.descendant(of: field, matching: find.byType(InkWell));
      await tester.ensureVisible(target.first);
      await tester.tap(target.first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('property-edit')), value);
    }

    await edit('files', 'lib/main.dart');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await edit('cost', '42');
    expect(writes, isEmpty);
    final save = find.byKey(const Key('task-edit-save'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(writes, ['files=lib/main.dart', 'cost=42']);
  });

  testWidgets('Open page calls back', (tester) async {
    final calls = await _pump(tester);
    await tester.tap(find.text('Open page'));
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
            onSetText: (_, _) async => null,
            onSetStatus: (_, _) async {},
            onSetField: (_, _, _) async => null,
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
                onSetText: (_, _) async => null,
                onSetStatus: (_, _) async {},
                onSetField: (_, _, _) async => null,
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
