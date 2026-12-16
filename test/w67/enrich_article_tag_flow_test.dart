import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/enrich_review.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  const article = NoteRef(
    id: 'a1',
    path: 'notes/a1.typ',
    title: 'Why ESP32 boards are replacing Raspberry Pi',
    kind: 'article',
    outgoingLinks: [],
  );
  const esp = EnrichArticleTag(line: 2, article: article, tag: 'esp32');
  const boards = EnrichArticleTag(line: 2, article: article, tag: 'boards');

  Future<void> pump(
    WidgetTester tester,
    List<String> accepted,
    List<String> rejected,
  ) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListView(
          children: [
            EnrichReview(
              source: '= Day\n- Added: Why ESP32 boards',
              decisions: const [],
              articleTags: const [esp, boards],
              onAcceptArticleTag: (t) => accepted.add(t.tag),
              onRejectArticleTag: (t) => rejected.add(t.tag),
              onAccept: (_, _) {},
              onReject: (_, _) {},
              onCreate: (_) {},
              onIgnore: (_) {},
            ),
          ],
        ),
      ),
    ),
  );

  testWidgets('each proposed article tag is a chip; tap accepts', (
    tester,
  ) async {
    final accepted = <String>[];
    await pump(tester, accepted, []);
    expect(
      find.byKey(const ValueKey('enrich-article-tag-a1-esp32')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('enrich-article-tag-a1-boards')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('enrich-article-tag-a1-esp32')));
    await tester.pump();
    expect(accepted, ['esp32']);
  });

  testWidgets('the x rejects one tag and hides its chip only', (tester) async {
    final rejected = <String>[];
    await pump(tester, [], rejected);
    final chip = find.byKey(const ValueKey('enrich-article-tag-a1-boards'));
    await tester.tap(
      find.descendant(of: chip, matching: find.byIcon(Icons.close)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(rejected, ['boards']);
    expect(chip, findsNothing);
    expect(
      find.byKey(const ValueKey('enrich-article-tag-a1-esp32')),
      findsOneWidget,
    );
  });
}
