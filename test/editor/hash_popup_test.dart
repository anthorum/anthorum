import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/rich_editor.dart';

void main() {
  testWidgets('# completes concepts into tag atoms and space closes popup', (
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
              if (kind == AutocompleteTriggerKind.wikiLink && query == 'sh')
                const MentionSuggestion(
                  id: 'shop',
                  title: 'shop',
                  kind: MentionKind.concept,
                ),
              if (kind != AutocompleteTriggerKind.wikiLink)
                const MentionSuggestion(id: 'note', title: 'Note'),
            ],
          ),
        ),
      ),
    );

    final field = find.byKey(const Key('rich-journal-editor'));
    await tester.tap(field);
    await tester.enterText(field, '#sh');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    final shop = find.byKey(const Key('autocomplete-mention-shop'));
    expect(shop, findsOneWidget);
    expect(find.byKey(const Key('autocomplete-mention-note')), findsNothing);
    await tester.tap(shop);
    await tester.pumpAndSettle();
    expect(controller.document.toSource(), contains('#tylog.tag("shop")'));

    // Type after the chip, as a keyboard does; a space closes without a pick.
    await tester.enterText(field, '${controller.text}#zz ');
    await tester.pump();
    expect(find.byKey(const Key('autocomplete-popup')), findsNothing);
    final source = controller.document.toSource();
    expect(source, contains('#tylog.tag("shop")'));
    expect(source, endsWith(r'\#zz '));

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the popup stays calm when the page grows shorter under it', (
    tester,
  ) async {
    final controller = AnthorumEditingController(
      source: '',
      onSourceChanged: (_) {},
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    Widget app(double height) => MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            height: height,
            child: AnthorumRichEditor(
              controller: controller,
              onInsert: () async {},
              onMentionQuery: (query, kind) async => const [
                MentionSuggestion(id: 'note', title: 'Note'),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(app(200));

    final field = find.byKey(const Key('rich-journal-editor'));
    await tester.tap(field);
    await tester.enterText(field, '${'A line of the page.\n' * 40}@no');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('autocomplete-popup')), findsOneWidget);

    // Taller, so the list ends earlier: it scrolls back while it is laid out.
    await tester.pumpWidget(app(500));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
