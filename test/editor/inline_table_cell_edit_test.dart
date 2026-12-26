import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';

const _source = '#table(columns: 2, [*Name*], [*Qty*], [apples], [3])';

Future<void> _pump(WidgetTester tester, AnthorumEditingController controller) =>
    tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(
            controller: controller,
            onInsert: () async {},
          ),
        ),
      ),
    );

void main() {
  testWidgets(
    'unlocked table edits a cell; the lock sends taps to the screen',
    (tester) async {
      final opened = <String>[];
      final cells = <(int, int)>[];
      final controller =
          AnthorumEditingController(
              source: _source,
              onSourceChanged: (_) {},
              onError: (_) {},
              onProtectedTap: opened.add,
            )
            ..onTableCellTap = ((_, row, column) => cells.add((row, column)))
            ..tablesLockedByDefault = () => false;
      addTearDown(controller.dispose);
      await _pump(tester, controller);

      await tester.tap(find.byKey(const Key('table-cell-1-0')));
      expect(cells, [(1, 0)]);
      expect(opened, isEmpty);

      await tester.tap(find.byKey(const Key('table-open')));
      expect(opened, hasLength(1));

      await tester.tap(find.byKey(const Key('table-lock')));
      await tester.pump();
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      await tester.tap(find.byKey(const Key('table-cell-1-0')));
      expect(cells, [(1, 0)]);
      expect(opened, hasLength(2));
    },
  );

  for (final (name, width) in [('fits', 360.0), ('too narrow', 170.0)]) {
    testWidgets('the buttons cover no header of narrow columns ($name)', (
      tester,
    ) async {
      final controller =
          AnthorumEditingController(
              source:
                  '#table(columns: 3, [*Description*], [*Unit*], [*Qty*], '
                  '[a long line of words about apples], [kg], [3])',
              onSourceChanged: (_) {},
              onError: (_) {},
              onProtectedTap: (_) {},
            )
            ..onTableCellTap = ((_, _, _) {})
            ..tablesLockedByDefault = () => false;
      addTearDown(controller.dispose);
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _pump(tester, controller);
      for (final header in ['Description', 'Unit', 'Qty']) {
        for (final button in ['table-open', 'table-lock']) {
          expect(
            tester
                .getRect(find.text(header))
                .overlaps(tester.getRect(find.byKey(Key(button)))),
            isFalse,
            reason: '$header under $button',
          );
        }
      }
    });
  }

  testWidgets('no lock icon when inline editing is off', (tester) async {
    final controller = AnthorumEditingController(
      source: _source,
      onSourceChanged: (_) {},
      onError: (_) {},
      onProtectedTap: (_) {},
    )..onTableCellTap = ((_, _, _) {});
    addTearDown(controller.dispose);
    await _pump(tester, controller);
    expect(find.byKey(const Key('table-lock')), findsNothing);
  });

  testWidgets('a link cell shows its text, not the markup', (tester) async {
    final controller = AnthorumEditingController(
      source: '#table(columns: 2, [#tylog.ref-note("obs-1")[HLSL]], [3])',
      onSourceChanged: (_) {},
      onError: (_) {},
      onProtectedTap: (_) {},
    )..onTableCellTap = ((_, _, _) {});
    addTearDown(controller.dispose);
    await _pump(tester, controller);
    expect(
      find.descendant(
        of: find.byKey(const Key('table-cell-0-0')),
        matching: find.text('HLSL'),
      ),
      findsOneWidget,
    );
  });

  test('the caret is reported on a table only when it touches it', () {
    final controller = AnthorumEditingController(
      source: 'before\n\n$_source\n\nafter',
      onSourceChanged: (_) {},
      onError: (_) {},
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    final table = controller.document.blockRanges[1];
    for (final (offset, expected) in [
      (0, false),
      (table.start, true),
      (table.end, true),
      (controller.text.length, false),
    ]) {
      controller.selection = TextSelection.collapsed(offset: offset);
      expect(controller.caretOnInlineTable, expected, reason: '$offset');
    }
  });
}
