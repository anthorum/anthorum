// The same repair in many places is one question, with the lines now and after.
import 'package:anthorum/widgets/heal_cards.dart';
import 'package:anthorum/widgets/heal_look.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

HealCard _card(
  String detector,
  String page,
  String source,
  List<(String, String)> edits,
) {
  final record = HealRecord.proposed(
    detector: detector,
    tier: 2,
    at: '2026-12-29T12:00:00Z',
    device: 'test',
    subject: 'daily/$page.typ',
    edits: [
      for (final (before, after) in edits)
        HealEdit(
          path: 'daily/$page.typ',
          start: source.indexOf(before),
          before: before,
          after: after,
        ),
    ],
  );
  return HealCard(record, '', '', examples: healExamples(source, record));
}

HealCard _list(String page, String words) => _card(
  'escaped-bullet',
  page,
  'Day\n\\- $words\n',
  [('\\- $words', '- $words')],
);

HealCard _dead(String page, String label) {
  final line = '- #anthorum.ref-note("gone")[$label]\n';
  return _card('drop-link', page, '- Read this\n$line- Then that\n', [
    (line, ''),
  ]);
}

void main() {
  test('one question for the same repair, one for each guess', () {
    final groups = healGroups([
      _list('a', 'milk'),
      _dead('a', 'Old post'),
      _list('b', 'bread'),
      _card('plus-bullet', 'c', '+ one', [('+ one', '- one')]),
      _dead('b', 'Other post'),
      _card('drop-link', 'c', 'see #anthorum.ref-note("x")[Ana]', [
        ('#anthorum.ref-note("x")[Ana]', 'Ana'),
      ]),
      _card('wiki-link', 'a', '[[Ana]]', [
        ('[[Ana]]', '#a.ref-note("1")[Ana]'),
      ]),
      _card('wiki-link', 'b', '[[Ana]]', [
        ('[[Ana]]', '#a.ref-note("1")[Ana]'),
      ]),
      _card('wiki-link', 'c', '[[Bo]]', [('[[Bo]]', '#a.ref-note("2")[Bo]')]),
    ]);
    expect(groups.map((g) => g.length), [3, 2, 1, 2, 1]);
  });

  testWidgets('one answer for all, or one for each place', (tester) async {
    tester.view.physicalSize = const Size(360, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final accepted = <String>[], declined = <String>[];
    final cards = [_list('a', 'milk'), _list('b', 'bread'), _list('c', 'tea')];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: HealCardsPanel(
              cards: cards,
              onAccept: (c) async =>
                  accepted.addAll(c.map((c) => c.record.subject)),
              onDecline: (c) async =>
                  declined.addAll(c.map((c) => c.record.subject)),
              onLater: (_) async {},
              onNever: (_) async {},
            ),
          ),
        ),
      ),
    );
    expect(find.text('Make it a list'), findsOneWidget);
    expect(find.text('3 places on 3 pages'), findsOneWidget);
    // One example: the sign now, the point after.
    expect(find.text('- milk'), findsOneWidget);
    expect(find.text('milk'), findsOneWidget);
    expect(find.text('•'), findsOneWidget);
    expect(find.textContaining('bread'), findsNothing);
    await tester.tap(find.text('Apply all'));
    expect(accepted, hasLength(3));
    await tester.tap(find.text('Show all 3'));
    await tester.pump();
    expect(find.text('- tea'), findsOneWidget);
    await tester.tap(
      find.byKey(Key('heal-decline-place-${cards[2].record.id}')),
    );
    expect(declined, ['daily/c.typ']);
  });

  testWidgets('a line that goes is crossed out between its neighbours', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: HealCardsPanel(
              cards: [_dead('a', 'Old post')],
              onAccept: (_) async {},
              onDecline: (_) async {},
              onLater: (_) async {},
              onNever: (_) async {},
            ),
          ),
        ),
      ),
    );
    bool crossed(Text text) =>
        text.style?.decoration == TextDecoration.lineThrough;
    final texts = tester.widgetList<Text>(find.text('Old post')).toList();
    expect(texts.map(crossed), [false, true]);
    expect(tester.widgetList<Text>(find.text('Then that')).map(crossed), [
      false,
      false,
    ]);
    expect(find.textContaining('ref-note'), findsNothing);
  });

  test('a page line reads as the page shows it', () {
    for (final (markup, kind, words) in [
      ('- milk', LookKind.bullet, 'milk'),
      (r'\- milk', LookKind.text, '- milk'),
      ('= Plan', LookKind.heading, 'Plan'),
      ('## Plan', LookKind.text, '## Plan'),
      ('- [ ] call **Bo**', LookKind.bullet, '[ ] call **Bo**'),
      (
        '- #anthorum.task(id: "1", text: "call (now)", status: "todo")',
        LookKind.task,
        'call (now)',
      ),
      ('#t.ref-note("x (1)", heading: "H")[Ana]', LookKind.text, 'Ana'),
      ('#link("https://example.org")[the site]', LookKind.text, 'the site'),
      ('a *bold* word', LookKind.text, 'a bold word'),
      (r'costs 2\$ \', LookKind.text, r'costs 2$ '),
      ('2026 was fine', LookKind.text, '2026 was fine'),
      ('#table(columns: 2, [a], [2], [b], [3])', LookKind.table, 'a, 2; b, 3'),
    ]) {
      final line = lookOf(markup).single;
      expect((line.kind, line.words), (kind, words), reason: markup);
    }
    expect(lookOf('\n#import "x.typ" as x\n'), isEmpty);
  });

  test('a table with zero columns still renders its cells', () {
    expect(lookOf('#table(columns: 0, [a])').single.words, 'a');
  });
}
