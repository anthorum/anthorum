import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/rich_editor/editor_focus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('keys work on the second page with the same focus node', (
    tester,
  ) async {
    final controller = AnthorumEditingController(
      source: 'one two\n\nlast',
      onSourceChanged: (_) {},
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    final focus = EditorFocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    for (final page in ['first', 'second']) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnthorumRichEditor(
              key: ValueKey(page),
              focusNode: focus,
              controller: controller,
              onInsert: () async {},
            ),
          ),
        ),
      );
    }
    Future<void> control(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    await tester.showKeyboard(find.byKey(const Key('rich-journal-editor')));
    controller.selection = const TextSelection.collapsed(offset: 3);
    await tester.pump(const Duration(seconds: 1));
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'oneX two\n\nlast',
        selection: TextSelection.collapsed(offset: 4),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await control(LogicalKeyboardKey.keyZ);
    expect(controller.text, 'one two\n\nlast');
    expect(controller.selection.extentOffset, 3);

    await control(LogicalKeyboardKey.keyB);
    expect(controller.boldOn, isTrue);
  });
}
