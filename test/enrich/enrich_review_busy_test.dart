import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/enrich_review.dart';
import 'package:anthorum_core/anthorum_core.dart';

const linked = NoteRef(
  id: 'linked',
  path: 'linked.typ',
  title: 'A very long destination title that wraps on a phone',
  kind: 'person',
  outgoingLinks: [],
);
const decisions = [
  EnrichDecision(
    EnrichMention(surface: 'José Traça', type: 'person', line: 1),
    EnrichStatus.review,
    [EnrichCandidate(linked, 1, strong: true)],
  ),
  EnrichDecision(
    EnrichMention(surface: 'José Traça', type: 'person', line: 2),
    EnrichStatus.review,
    [EnrichCandidate(linked, 1, strong: true)],
  ),
];

Future<void> showReview(
  WidgetTester tester,
  Future<void> Function(Future<void> Function()) batch, {
  void Function(EnrichMention, NoteRef)? onReject,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListView(
          children: [
            EnrichReview(
              source: 'José Traça\nMet José Traça',
              decisions: decisions,
              onAccept: (_, _) {},
              onReject: onReject ?? (_, _) {},
              onCreate: (_) {},
              onIgnore: (_) {},
              batch: batch,
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pump();
  expect(find.byKey(const ValueKey('enrich-primary-1')), findsOneWidget);
  expect(find.byKey(const ValueKey('enrich-primary-2')), findsOneWidget);
}

void main() {
  testWidgets('Skip line works while a save is running (W68.9)', (
    tester,
  ) async {
    final save = Completer<void>();
    var batches = 0;
    await showReview(tester, (body) async {
      batches++;
      await save.future;
      await body();
    });

    try {
      await tester.tap(find.byKey(const ValueKey('enrich-primary-1')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('enrich-more-2')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const ValueKey('enrich-skip-2')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400)); // menu closes

      expect(find.byKey(const ValueKey('enrich-skip-2')), findsNothing);
      expect(find.byKey(const ValueKey('enrich-more-2')), findsNothing);
      expect(batches, 1);
    } finally {
      save.complete();
      await tester.pump();
    }
  });

  testWidgets('buttons show busy while a save runs (W68.9)', (tester) async {
    final save = Completer<void>();
    await showReview(tester, (body) async {
      await save.future;
      await body();
    });
    final primary = find.byKey(const ValueKey('enrich-primary-2'));
    final skip = find.byKey(const ValueKey('enrich-skip-2'));

    try {
      await tester.tap(find.byKey(const ValueKey('enrich-primary-1')));
      await tester.pump();

      expect(tester.widget<FilledButton>(primary).onPressed, isNull);
      expect(find.byType(CircularProgressIndicator), findsWidgets);
    } finally {
      save.complete();
      await tester.pump();
    }

    expect(tester.widget<FilledButton>(primary).onPressed, isNotNull);
    await tester.tap(find.byKey(const ValueKey('enrich-more-2')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.widget<PopupMenuItem<String>>(skip).enabled, isTrue);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('a rejected line comes back when it was not saved', (
    tester,
  ) async {
    await showReview(tester, (body) async {
      try {
        await body();
      } catch (_) {}
    }, onReject: (_, _) => throw StateError('disk full'));
    final reject = find.byKey(const ValueKey('enrich-row-reject-1-José Traça'));
    await tester.tap(reject);
    await tester.pumpAndSettle();
    expect(reject, findsOneWidget);
  });
}
