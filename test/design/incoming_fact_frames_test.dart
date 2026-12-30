import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/fact_decision_tile.dart';
import 'package:anthorum_core/anthorum_core.dart';

import 'support/frame_digest.dart';
import 'support/frame_spec.dart';
import 'support/screen_compare.dart';

AgentFact _fact(
  String id,
  String statement,
  List<String> cites, {
  Map<String, Object?> more = const {},
}) => AgentFact.fromRecord(
  id: id,
  path: 'notes/records/fact/$id.typ',
  title: statement,
  properties: {
    'statement': statement,
    'agent': 'user',
    'cites': cites,
    ...more,
  },
);

void main() {
  final facts = [
    (
      _fact(
        'fact-a',
        'Search lives inside Library, not as its own tab',
        ['berlogabob/TypstSeq@61e0556:docs/adr/0007-search-in-library.md'],
        more: {
          'reason': 'Seven tabs are too many on a phone.',
          'said': 'I never find search. Put it in Library.',
          'source': 'owner, 1 Dec 2026',
          'agent': 'an-agent',
          'valid_from': '2026-12-01',
        },
      ),
      'proposed',
    ),
    (
      _fact('fact-b', 'Short commands write readable words into notes', [
        'berlogabob/TypstSeq:lib/src/short_commands.dart',
        'berlogabob/TypstSeq:docs/adr/0005-short-commands.md',
      ]),
      'edited',
    ),
  ];

  test('where a decision comes from is one plain sentence', () {
    expect(
      factOrigin(facts.first.$1),
      'From you, 1 Dec 2026. Written down by an-agent.',
    );
    expect(factOrigin(facts.last.$1), 'Written down by you.');
    // A source without a day takes the day it was written down.
    expect(
      factOrigin(
        _fact(
          'fact-c',
          'x',
          const [],
          more: {
            'source': 'PR 1',
            'agent': 'an-agent',
            'recorded_at': '2026-12-02T12:00:00Z',
          },
        ),
      ),
      'From PR 1, 2 Dec 2026. Written down by an-agent.',
    );
    expect(
      factAbout(facts.last.$1),
      'About lib/src/short_commands.dart in TypstSeq and 1 more.',
    );
  });

  testWidgets('the paragraph a decision rests on opens its page', (
    tester,
  ) async {
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FactDecisionTile(
            fact: _fact('fact-n', 'The rent budget is 900', ['note:rent']),
            status: 'proposed',
            rests: const {
              'note:rent': (path: 'notes/rent.typ', text: '- At most *900*.'),
            },
            titleOf: (_) => 'Rent',
            onOpen: opened.add,
            onAccept: () {},
            onRetract: () {},
          ),
        ),
      ),
    );
    expect(find.text('Did you decide this?'), findsOneWidget);
    await tester.tap(find.text('Written in Rent'));
    expect(opened, ['notes/rent.typ']);
    expect(find.text('At most 900.', findRichText: true), findsOneWidget);
  });

  for (final brightness in Brightness.values) {
    testWidgets('incoming_fact_decisions ${brightness.name} frame', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final decided = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: Scaffold(
            body: ListView(
              children: [
                for (final (fact, status) in facts)
                  FactDecisionTile(
                    fact: fact,
                    status: status,
                    onAccept: () => decided.add('accept ${fact.id}'),
                    onRetract: () => decided.add('retract ${fact.id}'),
                  ),
              ],
            ),
          ),
        ),
      );
      final result = compareScreen(
        tester,
        frameDigest(frameSpec('incoming_fact_decisions', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
      await tester.tap(find.byTooltip('Accept decision').first);
      await tester.tap(find.byTooltip('Reject decision').last);
      expect(decided, ['accept fact-a', 'retract fact-b']);
    });
  }

  for (final brightness in Brightness.values) {
    testWidgets('incoming_held_decisions ${brightness.name} frame', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final decided = <String>[];
      final held = [
        (
          _fact('fact-r', 'The rent budget is 900', ['note:rent']),
          {'note:rent': (path: 'notes/rent.typ', text: 'Rent is 950 a month.')},
        ),
        (
          _fact('fact-k', 'The key is outside', ['note:key']),
          <String, ({String path, String text})?>{'note:key': null},
        ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: Scaffold(
            body: ListView(
              children: [
                for (final (fact, now) in held)
                  FactDecisionTile(
                    fact: fact,
                    status: 'held',
                    now: now,
                    onAccept: () => decided.add('accept ${fact.id}'),
                    onRetract: () => decided.add('retract ${fact.id}'),
                  ),
              ],
            ),
          ),
        ),
      );
      final result = compareScreen(
        tester,
        frameDigest(frameSpec('incoming_held_decisions', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
      // A decision whose text is gone can only be dropped.
      await tester.tap(find.byTooltip('Still holds'));
      await tester.tap(find.byTooltip('Drop').last);
      expect(decided, ['accept fact-r', 'retract fact-k']);
    });
  }
}
