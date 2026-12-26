// frames: task_options_menu, task_removed
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/task_fields.dart';
import 'package:anthorum/widgets/task_remove.dart';
import 'package:anthorum/widgets/task_row.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// Remove task: the row's options menu holds it, the task leaves its note at
/// once and Undo puts the note back (made-up tasks).
const _note = '''
= Today
#tylog.task(id: "t1", text: "Buy milk", status: "todo")
#tylog.task(id: "t2", text: "Call the plumber", status: "todo")
#tylog.task(id: "t3", text: "Return the camera", status: "todo")
''';

const _tasks = [
  TaskRef(id: 't1', notePath: 'today.typ', text: 'Buy milk'),
  TaskRef(id: 't2', notePath: 'today.typ', text: 'Call the plumber'),
  TaskRef(id: 't3', notePath: 'today.typ', text: 'Return the camera'),
];

void _expectFrame(WidgetTester tester, String frame, Brightness brightness) {
  final spec =
      (jsonDecode(
                File(
                  'design/figcraft/specs/${frame}_${brightness.name}.json',
                ).readAsStringSync(),
              )
              as Map)
          .cast<String, Object?>();
  final result = compareScreen(
    tester,
    frameDigest(spec),
    brightness: brightness,
  );
  expect(result.ok, isTrue, reason: result.toString());
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('task_options_menu and task_removed ${brightness.name}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var source = _note;
      Future<bool> mutate(String path, String Function(String) edit) async {
        source = edit(source);
        return true;
      }

      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              appBar: AppBar(title: const Text('Tasks')),
              body: ListView(
                children: [
                  for (final task in _tasks)
                    if (source.contains('id: "${task.id}"'))
                      TaskRow(
                        key: ValueKey(task.id),
                        task: task,
                        onOpenPath: (_) {},
                        onSetField: (_, _, _) async {},
                        onSetStatus: (task, status) async {
                          if (status != taskRemoveStatus) return;
                          await removeTaskWithUndo(context, task, mutate);
                          setState(() {});
                        },
                      ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('Task options').at(1));
      await tester.pumpAndSettle();
      _expectFrame(tester, 'task_options_menu', brightness);
      await tester.tap(find.text('Remove task'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(source, isNot(contains('Call the plumber')));
      _expectFrame(tester, 'task_removed', brightness);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(source, _note);
      await tester.pump(const Duration(seconds: 5));
    });
  }
}
