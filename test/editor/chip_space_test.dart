import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/rich_editor.dart';

void main() {
  testWidgets('a picked tag chip gets a space so the next # works (W68.3)', (
    tester,
  ) async {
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
              if (kind == AutocompleteTriggerKind.wikiLink)
                const MentionSuggestion(
                  id: 'shop',
                  title: 'shop',
                  kind: MentionKind.concept,
                ),
            ],
          ),
        ),
      ),
    );
    final field = find.byKey(const Key('rich-journal-editor'));
    final shop = find.byKey(const Key('autocomplete-mention-shop'));
    await tester.tap(field);
    await tester.enterText(field, '#sh');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    await tester.tap(shop);
    await tester.pumpAndSettle();
    expect(controller.text, endsWith(' '));
    expect(controller.selection.baseOffset, controller.text.length);

    // The next tag right after works without typing a space by hand.
    await tester.enterText(field, '${controller.text}#sh');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(shop, findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
