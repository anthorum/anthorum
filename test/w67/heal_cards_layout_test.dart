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
  bool recent = false,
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
            cards: recent
                ? const []
                : [
                    HealCard(
                      record,
                      record.edits.first.before,
                      record.edits.first.after,
                    ),
                  ],
            recent: recent ? [record] : const [],
            onAccept: (_) async => accepted?.add(record.id),
            onDecline: (_) async {},
            onLater: (_) async {},
            onUndo: (_) async {},
            onOpen: (path) => opened?.add(path),
            titleOf: (path) => 'Alpha note',
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('a card says what, where and why with labelled before/after', (
    tester,
  ) async {
    await _pump(tester, _record('same-name'));
    expect(find.text('Link to the page of the same name'), findsOneWidget);
    expect(find.text('in Alpha note'), findsOneWidget);
    expect(find.text('a page with this name exists'), findsOneWidget);
    expect(find.text('Before: old'), findsOneWidget);
    expect(find.text('After: new'), findsOneWidget);
  });

  testWidgets('create-page shows the start of the new page', (tester) async {
    await _pump(tester, _record('create-page', before: '', after: '#import x'));
    expect(find.text("Create page 'Ghost'"), findsOneWidget);
    expect(find.text('linked from Alpha note'), findsOneWidget);
    expect(find.text('New page starts with: #import x'), findsOneWidget);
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

  testWidgets('recent rows name the note and the change and keep Undo', (
    tester,
  ) async {
    final record = _record('case-only');
    await _pump(tester, record, recent: true);
    expect(
      find.text('Fix capitalisation of link in Alpha note'),
      findsOneWidget,
    );
    expect(find.text('old -> new'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Undo'), findsOneWidget);
    expect(find.byKey(Key('heal-undo-${record.id}')), findsOneWidget);
  });
}
