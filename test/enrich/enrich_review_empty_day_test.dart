import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/enrich_review.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  testWidgets('visible cards show the review count and Accept all', (
    tester,
  ) async {
    const mention = EnrichMention(surface: 'Ada', type: 'person', line: 1);
    const page = NoteRef(
      id: 'ada',
      path: 'people/ada.typ',
      title: 'Ada',
      kind: 'person',
      outgoingLinks: [],
    );
    const decision = EnrichDecision(mention, EnrichStatus.review, [
      EnrichCandidate(page, 1, strong: true),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              EnrichReview(
                dayLabel: 'Tue 3 Nov',
                source: 'Ada',
                decisions: const [decision],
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
    expect(find.text('Tue 3 Nov · 1 line to review'), findsOneWidget);
    expect(find.byKey(const ValueKey('enrich-accept-all')), findsOneWidget);
  });

  testWidgets(
    'a day with a marker alone shows a date header without a review count',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                EnrichReview(
                  dayLabel: 'Tue 3 Nov',
                  decisions: const [],
                  markers: const [
                    EnrichMarkerOffer(
                      NoteRef(
                        id: 'fx',
                        path: 'notes/fixit.typ',
                        title: 'fixit',
                        outgoingLinks: [],
                      ),
                      7,
                      'the door of the lab does not close since the storm and '
                      'the guard asked for the third time',
                    ),
                  ],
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
      expect(find.text('Tue 3 Nov'), findsOneWidget);
      expect(find.textContaining('lines to review'), findsNothing);
      // The whole line: nobody can say yes or no to half of it.
      final line = tester.renderObject<RenderParagraph>(
        find.textContaining('for the third time'),
      );
      expect(line.didExceedMaxLines, isFalse);
      expect(find.byKey(const ValueKey('enrich-accept-all')), findsNothing);
    },
  );

  testWidgets('empty day collapses to zero height', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              EnrichReview(
                dayLabel: 'Tue 3 Nov',
                decisions: const [],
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
    await tester.pumpAndSettle();
    expect(find.text('Tue 3 Nov'), findsNothing);
    expect(tester.getSize(find.byType(EnrichReview)).height, 0);
  });
}
