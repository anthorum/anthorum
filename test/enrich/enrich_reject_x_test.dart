import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/enrich_review.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  const alex = NoteRef(
    id: 'a',
    path: 'a.typ',
    title: 'Alex A',
    kind: 'person',
    outgoingLinks: [],
  );
  const mention = EnrichMention(surface: 'Alex', type: 'person', line: 1);
  const decision = EnrichDecision(mention, EnrichStatus.review, [
    EnrichCandidate(alex, 1, strong: false),
  ]);

  testWidgets('the x rejects the pair once and hides the row', (tester) async {
    final rejected = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              EnrichReview(
                source: 'Alex called',
                decisions: const [decision],
                pages: const [alex],
                onAccept: (_, _) {},
                onReject: (m, t) => rejected.add('${m.surface}>${t.id}'),
                onCreate: (_) {},
                onIgnore: (_) {},
              ),
            ],
          ),
        ),
      ),
    );
    final x = find.byKey(const ValueKey('enrich-row-reject-1-Alex'));
    expect(x, findsOneWidget);
    await tester.tap(x);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(rejected, ['Alex>a']);
    expect(find.byKey(const ValueKey('enrich-row-1-Alex')), findsNothing);
  });

  testWidgets('a row that only proposes a new page has no x', (tester) async {
    const propose = EnrichDecision(mention, EnrichStatus.propose, []);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              EnrichReview(
                source: 'Alex called',
                decisions: const [propose],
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
    expect(find.byKey(const ValueKey('enrich-row-1-Alex')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('enrich-row-reject-1-Alex')),
      findsNothing,
    );
  });
}
