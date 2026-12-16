import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/rich_editor.dart';

void main() {
  testWidgets(
    'a mention picked at a line end gets a space so the next @ works (W70.1)',
    (tester) async {
      final controller = AnthorumEditingController(
        source: '',
        onSourceChanged: (_) {},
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
              onMentionQuery: (query, kind) async => [
                const MentionSuggestion(id: 'tylog', title: 'TyLog'),
              ],
            ),
          ),
        ),
      );
      final field = find.byKey(const Key('rich-journal-editor'));
      final item = find.byKey(const Key('autocomplete-mention-tylog'));
      await tester.tap(field);
      await tester.enterText(field, 'Hi @tyl\nnext');
      controller.selection = const TextSelection.collapsed(offset: 7);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      await tester.tap(item);
      await tester.pumpAndSettle();
      final caret = controller.selection.baseOffset;
      expect(controller.text[caret - 1], ' ');
      expect(controller.text.substring(caret), '\nnext');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
