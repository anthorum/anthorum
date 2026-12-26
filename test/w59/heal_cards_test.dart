import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/heal_cards.dart';
import 'package:anthorum_core/anthorum_core.dart';

HealRecord _record(String detector, {bool edits = true}) => HealRecord.proposed(
  detector: detector,
  tier: 1,
  at: '2026-11-29T12:00:00Z',
  device: 'test',
  subject: 'notes/example.typ',
  edits: edits
      ? const [
          HealEdit(
            path: 'notes/example.typ',
            start: 0,
            before: 'old',
            after: 'new',
          ),
        ]
      : const [],
);

Future<void> _pumpPanel(
  WidgetTester tester, {
  List<HealCard> cards = const [],
  List<HealRecord> recent = const [],
  Future<void> Function(HealCard)? onAccept,
  Future<void> Function(HealCard)? onDecline,
  Future<void> Function(HealCard)? onLater,
  Future<void> Function(HealRecord)? onUndo,
}) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: HealCardsPanel(
          cards: cards,
          recent: recent,
          onAccept: onAccept ?? (_) async {},
          onDecline: onDecline ?? (_) async {},
          onLater: onLater ?? (_) async {},
          onUndo: onUndo ?? (_) async {},
        ),
      ),
    ),
  );
}

void main() {
  test('detector labels are short plain labels', () {
    const labels = {
      'empty-target': 'Empty link',
      'journal-date': 'Journal date',
      'literal-code': 'Literal text',
      'case-only': 'Capitalisation',
      'md-path': 'Markdown path',
      'anchor': 'Heading link',
      'redirect': 'Moved page',
      'raw-ref': 'Link in code',
      'same-name': 'Same page',
      'create-page': 'Missing page',
      'needs-import': 'Needs import',
      'drop-link': 'Dead link',
      'deleted-target': 'Deleted page',
    };
    for (final entry in labels.entries) {
      expect(healDetectorLabel(entry.key), entry.value);
    }
    expect(healDetectorLabel('x-y'), 'x-y');
  });

  // FR recheck 2026-12-03: thousands of cards were built at once on the P30.
  testWidgets('cards come 20 at a time behind Show more', (tester) async {
    final cards = [
      for (var i = 0; i < 45; i++)
        HealCard(
          HealRecord.proposed(
            detector: 'same-name',
            tier: 2,
            at: '2026-11-29T12:00:00Z',
            device: 'test',
            subject: 'notes/n$i.typ',
            edits: [
              HealEdit(
                path: 'notes/n$i.typ',
                start: i,
                before: 'a',
                after: 'b',
              ),
            ],
          ),
          'before $i',
          'after $i',
        ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: HealCardsPanel(
              cards: cards,
              recent: const [],
              onAccept: (_) async {},
              onDecline: (_) async {},
              onLater: (_) async {},
              onUndo: (_) async {},
            ),
          ),
        ),
      ),
    );
    final shown = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('heal-card-'),
    );
    expect(shown, findsNWidgets(20));
    expect(find.text('Show more (25 left)'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('heal-more')));
    await tester.tap(find.byKey(const Key('heal-more')));
    await tester.pump();
    expect(shown, findsNWidgets(40));
    await tester.ensureVisible(find.byKey(const Key('heal-more')));
    await tester.tap(find.byKey(const Key('heal-more')));
    await tester.pump();
    expect(shown, findsNWidgets(45));
    expect(find.byKey(const Key('heal-more')), findsNothing);
  });

  testWidgets('empty lists build no visible text or tiles', (tester) async {
    await _pumpPanel(tester);
    expect(find.byType(Text), findsNothing);
    expect(find.byType(ListTile), findsNothing);
  });

  testWidgets('cards show labels, context and accessible actions', (
    tester,
  ) async {
    final first = HealCard(
      _record('journal-date'),
      'see #tylog.ref-note("2023-01-12")[Thu]',
      'see #tylog.date-ref("2023-01-12")[Thu]',
    );
    final second = HealCard(
      _record('create-page'),
      'before page',
      'after page',
    );
    await _pumpPanel(tester, cards: [first, second]);

    for (final card in [first, second]) {
      final id = card.record.id;
      expect(find.byKey(Key('heal-card-$id')), findsOneWidget);
      expect(
        find.text(healDetectorLabel(card.record.detector)),
        findsOneWidget,
      );
      // Once, with its label: the bare text under it said the same again.
      expect(find.textContaining(card.after), findsOneWidget);
      expect(
        find.textContaining(card.before),
        card.record.detector == 'create-page' ? findsNothing : findsOneWidget,
      );
      for (final action in ['accept', 'decline', 'later']) {
        final key = find.byKey(Key('heal-$action-$id'));
        expect(key, findsOneWidget);
        expect(tester.getSize(key).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(key).height, greaterThanOrEqualTo(48));
      }
    }
    expect(find.byTooltip('Accept'), findsNWidgets(2));
    expect(find.byTooltip('Decline'), findsNWidgets(2));
    expect(find.byTooltip('Later'), findsNWidgets(2));
  });

  testWidgets('each action calls its matching callback once', (tester) async {
    final card = HealCard(_record('journal-date'), 'before', 'after');
    final accepted = <HealCard>[];
    final declined = <HealCard>[];
    final deferred = <HealCard>[];
    await _pumpPanel(
      tester,
      cards: [card],
      onAccept: (value) async {
        accepted.add(value);
      },
      onDecline: (value) async {
        declined.add(value);
      },
      onLater: (value) async {
        deferred.add(value);
      },
    );
    for (final action in ['accept', 'decline', 'later']) {
      await tester.tap(find.byKey(Key('heal-$action-${card.record.id}')));
      await tester.pump();
    }
    expect(accepted.map((c) => c.record.id), [card.record.id]);
    expect(declined.map((c) => c.record.id), [card.record.id]);
    expect(deferred.map((c) => c.record.id), [card.record.id]);
  });

  testWidgets('record without edits has no Accept action', (tester) async {
    final card = HealCard(
      _record('needs-import', edits: false),
      'before',
      'after',
    );
    await _pumpPanel(tester, cards: [card]);
    expect(find.byKey(Key('heal-accept-${card.record.id}')), findsNothing);
    expect(find.byTooltip('Accept'), findsNothing);
    expect(find.byKey(Key('heal-decline-${card.record.id}')), findsOneWidget);
    expect(find.byKey(Key('heal-later-${card.record.id}')), findsOneWidget);
  });

  testWidgets('recently auto-fixed records can be undone', (tester) async {
    final record = _record('journal-date');
    final undone = <HealRecord>[];
    await _pumpPanel(
      tester,
      recent: [record],
      onUndo: (value) async {
        undone.add(value);
      },
    );
    expect(find.text('Recently auto-fixed'), findsOneWidget);
    expect(find.text('Journal date'), findsOneWidget);
    final undo = find.byKey(Key('heal-undo-${record.id}'));
    expect(undo, findsOneWidget);
    expect(find.byTooltip('Undo'), findsOneWidget);
    expect(tester.getSize(undo).width, greaterThanOrEqualTo(48));
    expect(tester.getSize(undo).height, greaterThanOrEqualTo(48));
    await tester.tap(undo);
    await tester.pump();
    expect(undone.map((r) => r.id), [record.id]);

    await _pumpPanel(tester);
    expect(find.text('Recently auto-fixed'), findsNothing);
  });

  testWidgets('long context wraps and panel owns no scrollable', (
    tester,
  ) async {
    final card = HealCard(_record('journal-date'), 'x' * 200, 'after');
    await _pumpPanel(tester, cards: [card]);
    expect(tester.takeException(), isNull);
    expect(
      find.byWidgetPredicate((widget) => widget is Scrollable),
      findsNothing,
    );
  });
}
