import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_openlabtwin/anthorum_openlabtwin.dart';
import 'package:anthorum_ui/extension.dart';
import 'package:anthorum_openlabtwin/src/lab_results.dart';
import 'package:anthorum/widgets/task_chip_strip.dart';
import 'package:anthorum/widgets/task_row.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  const task = TaskRef(
    id: 't',
    notePath: 'note.typ',
    text: 'loan',
    properties: {
      'loan': true,
      'equipment': ['a'],
    },
  );
  final results = labResults([
    '{"at":"2026-01-01T00:00:00Z","task":"t","tag":"a","step":"out","status":"refused","reason":"unavailable"}',
  ]);

  setUp(() => activeExtensions = const [OpenLabTwinExtension()]);
  tearDown(() {
    labResultsNotifier.value = const {};
    activeExtensions = const [];
  });

  testWidgets('loan chip follows lab results', (tester) async {
    labResultsNotifier.value = results;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TaskChipStrip(task: task, onCommand: (_) {}),
        ),
      ),
    );
    expect(find.text('OLT: refused'), findsOneWidget);
    labResultsNotifier.value = const {};
    await tester.pump();
    expect(find.textContaining('OLT:'), findsNothing);
  });

  testWidgets('the answer opens the page of the loan, no date list', (
    tester,
  ) async {
    labResultsNotifier.value = results;
    String? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TaskRow(
            task: task,
            onOpenPath: (path) => opened = path,
            onSetField: (_, _, _) async => fail('not a field'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('OLT: refused'));
    await tester.pumpAndSettle();
    expect(opened, 'note.typ');
    expect(find.text('None'), findsNothing);
  });

  testWidgets('no lab chip while OpenLabTwin is off', (tester) async {
    activeExtensions = const [];
    labResultsNotifier.value = results;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TaskChipStrip(task: task, onCommand: (_) {}),
        ),
      ),
    );
    expect(find.textContaining('OLT'), findsNothing);
  });

  test('refusals become incoming items until decided', () {
    final items = labRefusalIncoming([task], results, {}, '2026-01-01');
    expect(items, hasLength(1));
    expect(items.single.id, 'lab-refused-t');
    expect(items.single.path, 'olt:lab-refused/t');
    expect(items.single.title, 'OpenLabTwin refused: unavailable');
    expect(items.single.properties['note'], 'note.typ');
    expect(
      labRefusalIncoming([task], results, {'lab-refused-t'}, '2026-01-01'),
      isEmpty,
    );
  });
}
