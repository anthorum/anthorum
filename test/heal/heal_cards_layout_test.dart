import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/heal_cards.dart';
import 'package:anthorum_core/anthorum_core.dart';

HealRecord _record(
  String detector, {
  String before = 'old',
  String after = 'new',
}) => HealRecord.proposed(
  detector: detector,
  tier: 1,
  at: '2026-11-29T12:00:00Z',
  device: 'test',
  subject: 'notes/a.typ',
  edits: [
    HealEdit(path: 'notes/a.typ', start: 0, before: before, after: after),
  ],
  evidence: const {'target': 'Ghost'},
);

Future<void> _pump(
  WidgetTester tester,
  HealRecord record, {
  List<String>? opened,
  List<String>? accepted,
}) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: HealCardsPanel(
            cards: [
              HealCard(
                record,
                record.edits.first.before,
                record.edits.first.after,
              ),
            ],
            onAccept: (_) async => accepted?.add(record.id),
            onDecline: (_) async {},
            onLater: (_) async {},
            onOpen: (path) => opened?.add(path),
            titleOf: (path) => 'Alpha note',
            titleOfTarget: (target) => target == 'abc' ? 'Harbour' : null,
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('a card says what, where and what will change', (tester) async {
    await _pump(
      tester,
      _record(
        'same-name',
        before: '#anthorum.ref-note("gost")[the harbour]',
        after: '#anthorum.ref-note("abc")[the harbour]',
      ),
    );
    expect(find.text('Repair a link'), findsOneWidget);
    expect(find.text('in Alpha note'), findsOneWidget);
    expect(
      find.text(
        '“the harbour” leads nowhere now. '
        '“the harbour” will open the page “Harbour”.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('You can undo it later under Did by itself.'),
      findsOneWidget,
    );
    expect(find.textContaining('ref-note'), findsNothing);
  });

  testWidgets('a new page is named, not shown as code', (tester) async {
    await _pump(tester, _record('create-page', before: '', after: '#import x'));
    expect(find.text('Make a page called “Ghost”'), findsOneWidget);
    expect(find.text('linked from Alpha note'), findsOneWidget);
    expect(find.textContaining('#import'), findsNothing);
  });

  testWidgets('a repair by a model shows its code only when asked', (
    tester,
  ) async {
    await _pump(tester, _record('model-fix'));
    expect(find.text('Before: old'), findsNothing);
    await tester.tap(find.text('Show the code'));
    await tester.pumpAndSettle();
    expect(find.text('Before: old'), findsOneWidget);
    expect(find.text('After: new'), findsOneWidget);
  });

  test('every repair has words of its own, without code', () {
    for (final detector in [...detectorTier.keys, 'model-fix']) {
      final s = healSentence(
        _record(
          detector,
          before: '- #tylog.ref-note("a-1")[Ana (old)]',
          after: '- #tylog.ref-note("a-2")[Ana (old)]',
        ),
        'Alpha note',
      );
      expect(s.what, isNot('Repair this page'), reason: detector);
      for (final text in [s.what, s.where, s.change]) {
        expect(text, isNot(matches(r'ref-note|a-1|Typst|Markdown|detector')));
      }
    }
  });

  test('healWords reads as the page does', () {
    for (final (markup, words) in [
      ('| a | 2 |\n|---|:-:|\n| b | 3 |', 'a, 2; b, 3'),
      ('#anthorum.ref-note("x (1)", heading: "H")[Ana]', 'Ana'),
      ('see [[id-1|Ana]] and [[Bo]]', 'see Ana and Bo'),
      ('## Plan', 'Plan'),
      (r'\- milk', 'milk'),
      ('- [ ] call **Bo**', 'call Bo'),
      ('[the site](https://example.org)', 'the site'),
      (r'costs 2\$ \', r'costs 2$'),
      ('2026 was fine', '2026 was fine'),
      ('', ''),
    ]) {
      expect(healWords(markup), words, reason: markup);
    }
    expect(healWords('x' * 200), '${'x' * 60}…');
  });

  testWidgets(
    'actions are text buttons with their keys; the title opens the note',
    (tester) async {
      final opened = <String>[];
      final accepted = <String>[];
      final record = _record('same-name');
      await _pump(tester, record, opened: opened, accepted: accepted);
      expect(find.widgetWithText(TextButton, 'Apply'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Reject'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Later'), findsOneWidget);
      expect(find.byKey(Key('heal-accept-${record.id}')), findsOneWidget);
      await tester.tap(find.text('in Alpha note'));
      expect(opened, ['notes/a.typ']);
      await tester.tap(find.widgetWithText(TextButton, 'Apply'));
      expect(accepted, [record.id]);
    },
  );
}
