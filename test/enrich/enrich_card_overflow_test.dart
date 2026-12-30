import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/enrich_review.dart';
import 'package:anthorum_core/anthorum_core.dart';

const camera = NoteRef(
  id: 'camera',
  path: 'camera.typ',
  title: 'Camera',
  kind: 'equipment',
  outgoingLinks: [],
);
const decision = EnrichDecision(
  EnrichMention(surface: 'Camera', type: 'equipment', line: 1),
  EnrichStatus.review,
  [EnrichCandidate(camera, 1, strong: true)],
);
const loan = EnrichLoanOffer(
  line: 1,
  text: 'Camera',
  ledgerSurface: 'Camera',
  equipment: [camera],
);

Future<void> showReview(WidgetTester tester, {required bool withLoan}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListView(
          children: [
            EnrichReview(
              source: 'Camera',
              decisions: const [decision],
              loans: withLoan ? const [loan] : const [],
              pages: const [camera],
              onAccept: (_, _) {},
              onReject: (_, _) {},
              onCreate: (_) {},
              onIgnore: (_) {},
              onAcceptLoan: (_) {},
              onRejectLoan: (_) {},
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  const primary = ValueKey('enrich-primary-1');
  const more = ValueKey('enrich-more-1');
  const skip = ValueKey('enrich-skip-1');
  const notLoan = ValueKey('enrich-not-loan-1');
  const chooseEquipment = ValueKey('enrich-choose-equipment-1');

  // Choose equipment stays a visible button on an ambiguous typed loan: it unlocks Track loan (enrich_review_test).
  testWidgets('loan card shows primary and overflow only', (tester) async {
    await showReview(tester, withLoan: true);

    expect(find.byKey(primary), findsOneWidget);
    expect(find.byKey(more), findsOneWidget);
    expect(find.byKey(skip), findsNothing);
    expect(find.byKey(notLoan), findsNothing);
    expect(find.text('Skip line'), findsNothing);
    expect(find.text('Not a loan'), findsNothing);
  });

  testWidgets('loan overflow offers actions and skip hides card', (
    tester,
  ) async {
    await showReview(tester, withLoan: true);

    expect(find.byKey(more), findsOneWidget);
    await tester.tap(find.byKey(more));
    await tester.pumpAndSettle();
    expect(find.byKey(skip), findsOneWidget);
    expect(find.byKey(notLoan), findsOneWidget);
    expect(find.text('Skip line'), findsOneWidget);
    expect(find.text('Not a loan'), findsOneWidget);

    await tester.tap(find.byKey(skip));
    await tester.pump();
    expect(find.byKey(const ValueKey('enrich-card-1')), findsNothing);
  });

  testWidgets('plain mention overflow offers only skip', (tester) async {
    await showReview(tester, withLoan: false);

    expect(find.byKey(primary), findsOneWidget);
    expect(find.byKey(more), findsOneWidget);
    expect(find.byKey(skip), findsNothing);
    await tester.tap(find.byKey(more));
    await tester.pumpAndSettle();
    expect(find.byKey(skip), findsOneWidget);
    expect(find.text('Skip line'), findsOneWidget);
    expect(find.byKey(notLoan), findsNothing);
    expect(find.byKey(chooseEquipment), findsNothing);
    expect(find.text('Not a loan'), findsNothing);
    expect(find.textContaining('Choose equipment'), findsNothing);
  });
}
