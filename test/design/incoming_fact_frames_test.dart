import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/fact_decision_tile.dart';
import 'package:anthorum_core/anthorum_core.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

Map<String, Object?> _spec(Brightness brightness) =>
    (jsonDecode(
              File(
                'design/figcraft/specs/incoming_fact_decisions_${brightness.name}.json',
              ).readAsStringSync(),
            )
            as Map)
        .cast<String, Object?>();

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
        more: {'source': 'session', 'valid_from': '2026-12-01'},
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

  test('the second line says why the decision waits and what it cites', () {
    expect(
      factDecisionSubtitle(facts.first.$1, 'proposed'),
      'New decision · user · session · from 2026-12-01 · berlogabob/TypstSeq:docs/adr/0007-search-in-library.md',
    );
    expect(
      factDecisionSubtitle(facts.last.$1, 'edited'),
      'Edited since accepted · user · berlogabob/TypstSeq:lib/src/short_commands.dart +1',
    );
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
        frameDigest(_spec(brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
      // Two short lines each, like the topic change tiles.
      expect(
        tester.getSize(find.byType(FactDecisionTile).first).height,
        lessThanOrEqualTo(76),
      );
      await tester.tap(find.byTooltip('Accept decision').first);
      await tester.tap(find.byTooltip('Retract decision').last);
      expect(decided, ['accept fact-a', 'retract fact-b']);
    });
  }
}
