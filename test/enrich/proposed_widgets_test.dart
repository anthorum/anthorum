import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_ui/widgets/proposed_entities.dart';

void main() {
  testWidgets('card shows the proposal and handles create and reject', (
    tester,
  ) async {
    final entity = ProposedEntity(
      key: 'lisbon',
      name: 'Lisbon',
      type: 'place',
      typeVotes: const {'place': 109},
      notes: {for (var i = 0; i < 109; i++) 'note-$i'},
      sources: const {'screenshots'},
      days: const {},
      surfaces: const ['Lisbon'],
      score: 1,
    );
    var created = 0;
    var rejected = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProposedEntityCard(
            entity: entity,
            exampleLine: 'Walking through Lisbon today.',
            onCreate: () => created++,
            onAddToPage: () {},
            onReject: () => rejected++,
            onChangeType: () {},
            onOpenInGraph: () {},
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('proposed-card-lisbon')), findsOneWidget);
    expect(find.text('Lisbon'), findsOneWidget);
    expect(find.text('place · 109 pages · screenshots'), findsOneWidget);
    expect(
      find.textContaining('Walking through Lisbon today.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('proposed-create-lisbon')));
    expect(created, 1);
    await tester.tap(find.byKey(const ValueKey('proposed-more-lisbon')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('proposed-reject-lisbon')));
    await tester.pumpAndSettle();
    expect(rejected, 1);
  });

  group('graph menu item', () {
    final entity = ProposedEntity(
      key: 'lisbon',
      name: 'Lisbon',
      type: 'place',
      typeVotes: const {'place': 1},
      notes: const {'note-1'},
      sources: const {'daily'},
      days: const {},
      surfaces: const ['Lisbon'],
      score: 1,
    );

    Widget card({VoidCallback? onOpenInGraph}) => MaterialApp(
      home: Scaffold(
        body: ProposedEntityCard(
          entity: entity,
          exampleLine: 'Lisbon is sunny.',
          onCreate: () {},
          onAddToPage: () {},
          onReject: () {},
          onChangeType: () {},
          onOpenInGraph: onOpenInGraph,
        ),
      ),
    );

    testWidgets('is absent without a callback', (tester) async {
      await tester.pumpWidget(card());
      await tester.tap(find.byKey(const ValueKey('proposed-more-lisbon')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('proposed-graph-lisbon')), findsNothing);
    });

    testWidgets('calls the callback when tapped', (tester) async {
      var opened = 0;
      await tester.pumpWidget(card(onOpenInGraph: () => opened++));
      await tester.tap(find.byKey(const ValueKey('proposed-more-lisbon')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('proposed-graph-lisbon')));
      await tester.pumpAndSettle();
      expect(opened, 1);
    });
  });

  const entity = ProposedEntity(
    key: 'stravinsky',
    name: 'Stravinsky',
    type: 'person',
    typeVotes: {'person': 4},
    notes: {'a', 'b', 'c', 'd'},
    sources: {'daily', 'screenshots'},
    days: {},
    surfaces: ['Stravinsky'],
    score: 1,
  );
  const mentions = <ProposedMention>[
    (
      path: 'a',
      title: 'First note',
      subtitle: 'Daily',
      line: 'Listening to Stravinsky today.',
    ),
    (
      path: 'b',
      title: 'Second note',
      subtitle: 'Daily',
      line: 'Stravinsky wrote music.',
    ),
    (
      path: 'c',
      title: 'Third note',
      subtitle: 'Screenshot',
      line: 'A recording of Stravinsky.',
    ),
    (
      path: 'd',
      title: 'Fourth note',
      subtitle: 'Screenshot',
      line: 'Reading about Stravinsky.',
    ),
  ];

  testWidgets('sheet shows mentions and uses the selected type', (
    tester,
  ) async {
    String? createdType;
    var rejected = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProposedEntitySheet(
            entity: entity,
            mentions: mentions,
            onCreate: (type) => createdType = type,
            onAddToPage: () {},
            onReject: () => rejected++,
          ),
        ),
      ),
    );

    expect(find.text('Proposed person · 4 pages · 2 sources'), findsOneWidget);
    for (final mention in mentions) {
      expect(find.textContaining(mention.title), findsOneWidget);
      expect(
        find.textContaining(mention.line, findRichText: true),
        findsOneWidget,
      );
    }
    await tester.tap(find.byKey(const ValueKey('proposed-chip-place')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('proposed-sheet-create')),
    );
    await tester.tap(find.byKey(const ValueKey('proposed-sheet-create')));
    expect(createdType, 'place');
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('proposed-sheet-reject')),
      100,
    );
    await tester.tap(find.byKey(const ValueKey('proposed-sheet-reject')));
    expect(rejected, 1);
  });

  testWidgets('sheet preserves spaces around the highlighted name', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProposedEntitySheet(
            entity: entity,
            mentions: mentions,
            onCreate: (_) {},
            onAddToPage: () {},
            onReject: () {},
          ),
        ),
      ),
    );

    expect(
      find.textContaining('Listening to Stravinsky today', findRichText: true),
      findsOneWidget,
    );
  });
}
