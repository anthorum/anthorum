import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/rich_editor.dart';

import 'typst_compile.dart';

void main() {
  testWidgets('typed spaces clamp a list item to one level below its sibling', (
    tester,
  ) async {
    const expected = '- a\n  - b';
    final sources = <String>[];
    final controller = AnthorumEditingController(
      source: '- a\n- b',
      onSourceChanged: sources.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(
            controller: controller,
            onInsert: () async {},
          ),
        ),
      ),
    );
    await tester.tap(find.byType(EditableText));
    await tester.pumpAndSettle();

    final caret = controller.text.indexOf('• b') + 1;
    controller.selection = TextSelection.collapsed(offset: caret);
    for (var i = 0; i < 10; i++) {
      final value = controller.value;
      final offset = value.selection.extentOffset;
      controller.value = TextEditingValue(
        text: value.text.replaceRange(offset, offset, ' '),
        selection: TextSelection.collapsed(offset: offset + 1),
      );
    }

    expect(controller.text, '• a\n  • b');
    // Each accepted level saves once; spaces past the cap save nothing more.
    expect(sources.last, expected);
    await expectTypstCompiles(tester, sources.last);
  });

  for (final scenario
      in <({String name, String source, String expected, int tabs})>[
        (
          name: 'Tab clamps to one level below a sibling',
          source: '- a\n- b',
          expected: '- a\n  - b',
          tabs: 2,
        ),
        (
          name: 'Tab clamps to two levels below the previous line',
          source: '- a\n  - b\n- c',
          expected: '- a\n  - b\n    - c',
          tabs: 3,
        ),
      ]) {
    testWidgets(scenario.name, (tester) async {
      final sources = <String>[];
      final controller = AnthorumEditingController(
        source: scenario.source,
        onSourceChanged: sources.add,
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnthorumRichEditor(
              controller: controller,
              onInsert: () async {},
            ),
          ),
        ),
      );
      await tester.tap(find.byType(EditableText));
      await tester.pumpAndSettle();
      final line = scenario.source.split('\n').last;
      controller.selection = TextSelection.collapsed(
        offset: controller.text.indexOf(line.substring(2)),
      );

      for (var i = 0; i < scenario.tabs; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }

      expect(sources.last, scenario.expected);
      await expectTypstCompiles(tester, sources.last);
    });
  }
}
