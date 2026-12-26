import 'package:anthorum_core/models.dart';
import 'package:anthorum/widgets/gantt_view.dart';
import 'package:anthorum/widgets/task_chip_strip.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

TaskRef _task(String id, String status, String due, {String? parent}) =>
    TaskRef(
      id: id,
      notePath: 'notes/garden.typ',
      text: 'Paint the fence $id',
      status: status,
      due: due,
      properties: {'parent': ?parent},
    );

void main() {
  for (final status in ['todo', 'doing', 'done', 'cancelled']) {
    final open = status == 'todo' || status == 'doing';
    testWidgets('a $status task past its due date: red $open', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TaskChipStrip(
              task: _task('t', status, '2020-01-05'),
              onCommand: (_) {},
            ),
          ),
        ),
      );
      final chip = find.byKey(const Key('task-chip-t-due'));
      final error = Theme.of(tester.element(chip)).colorScheme.error;
      final text = tester.widget<Text>(
        find.descendant(of: chip, matching: find.byType(Text)),
      );
      final icon = tester.widget<Icon>(
        find.descendant(of: chip, matching: find.byType(Icon)),
      );
      expect(text.style?.color == error, open);
      expect(icon.color == error, open);
    });

    testWidgets('a $status parent on the Gantt: red overrun $open', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GanttView(
              tasks: [
                _task('p', status, '2020-01-05'),
                _task('c', 'todo', '2020-01-09', parent: 'p'),
              ],
              columns: const ['todo', 'doing', 'done', 'cancelled'],
              today: DateTime(2020, 1, 7),
              onOpen: (_) {},
              onSetDates: (_) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('gantt-row-p')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('gantt-late-p')),
        open ? findsOneWidget : findsNothing,
      );
    });
  }
}
