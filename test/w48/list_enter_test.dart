import 'package:flutter/services.dart' show TextEditingValue, TextSelection;
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';

import 'typst_compile.dart';

void main() {
  for (final scenario
      in <({String name, String source, String expected, bool twice})>[
        (
          name: 'bullet nested continuation keeps its level',
          source: '- a\n  - b',
          expected: '- a\n  - b\n  - c',
          twice: false,
        ),
        (
          name: 'numbered nested continuation keeps its level',
          source: '+ a\n  + b',
          expected: '+ a\n  + b\n  + c',
          twice: false,
        ),
        (
          name: 'empty nested item moves out one level',
          source: '- a\n  - b',
          expected: '- a\n  - b\n- c',
          twice: true,
        ),
        (
          name: 'empty top level item exits to paragraph',
          source: '- a',
          // A list then a paragraph are separate blocks, joined by a blank line.
          expected: '- a\n\nc',
          twice: true,
        ),
      ]) {
    testWidgets(scenario.name, (tester) async {
      final saved = <String>[];
      final controller = AnthorumEditingController(
        source: scenario.source,
        onSourceChanged: saved.add,
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      final editable = controller.text;
      controller.selection = TextSelection.collapsed(offset: editable.length);

      void pressEnter() {
        final value = controller.value;
        final caret = value.selection.extentOffset;
        controller.value = TextEditingValue(
          text: value.text.replaceRange(caret, caret, '\n'),
          selection: TextSelection.collapsed(offset: caret + 1),
        );
      }

      pressEnter();
      if (scenario.twice) pressEnter();
      final value = controller.value;
      final caret = value.selection.extentOffset;
      controller.value = TextEditingValue(
        text: value.text.replaceRange(caret, caret, 'c'),
        selection: TextSelection.collapsed(offset: caret + 1),
      );

      expect(saved, isNotEmpty);
      expect(saved.last, scenario.expected);
      await expectTypstCompiles(tester, saved.last);
    });
  }
}
