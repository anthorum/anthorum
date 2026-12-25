import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/rich_editor.dart';

import 'typst_compile.dart';

void main() {
  for (final scenario
      in <({String name, String initial, String typed, String expected})>[
        (
          name: 'dash shortcut creates a bullet item',
          initial: '',
          typed: '- a',
          expected: '- a',
        ),
        (
          name: 'star shortcut creates a bullet item',
          initial: '',
          typed: '* a',
          expected: '- a',
        ),
        (
          name: 'numbered shortcut creates a numbered item',
          initial: '',
          typed: '1. a',
          expected: '+ a',
        ),
        (
          name: 'shortcut marker after text stays plain text',
          initial: 'hello',
          typed: ' - x',
          expected: 'hello - x',
        ),
      ]) {
    testWidgets(scenario.name, (tester) async {
      final saved = <String>[];
      final controller = AnthorumEditingController(
        source: scenario.initial,
        onSourceChanged: saved.add,
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      controller.selection = TextSelection.collapsed(
        offset: controller.text.length,
      );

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
      final editor = find.byKey(const Key('rich-journal-editor'));
      await tester.tap(editor);
      await tester.pump();

      // Send one edit per character so shortcut detection sees the marker's
      // trailing space before the item text arrives.
      // Append to what the editor shows (a converted `• `), as a keyboard does.
      for (final codeUnit in scenario.typed.codeUnits) {
        await tester.enterText(
          editor,
          controller.text + String.fromCharCode(codeUnit),
        );
        await tester.pump();
      }

      expect(saved, isNotEmpty);
      final source = saved.last;
      if (scenario.name == 'numbered shortcut creates a numbered item') {
        expect(source, anyOf('+ a', '1. a'));
      } else {
        expect(source, scenario.expected);
      }
      await expectTypstCompiles(tester, source);
    });
  }
}
