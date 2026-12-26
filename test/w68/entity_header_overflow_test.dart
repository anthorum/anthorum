import 'dart:io';

import 'package:anthorum_ui/extension.dart';
import 'package:anthorum_ui/surfaces.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/entity_header.dart';
import 'package:anthorum_core/anthorum_core.dart';

const person = NoteRef(
  id: 'ada',
  path: 'people/ada.typ',
  title: 'Ada Lovelace',
  kind: 'person',
  outgoingLinks: [],
);

final event = const NoteRef(
  id: 'jantar',
  path: 'notes/jantar.typ',
  title: 'Jantar',
  kind: 'event',
  properties: {'start': '2026-11-12T20:30'},
  outgoingLinks: [],
).copyWith(date: '2026-11-12');

final _loans = ExtensionLine(Surface.entityLoans, 'entity-loans', (_) async {});

void main() {
  Future<void> pumpHeader(
    WidgetTester tester, {
    required NoteRef note,
    required void Function(String) onOpenUrl,
    required void Function() onEditDetails,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityHeader(
            note: note,
            onOpenUrl: onOpenUrl,
            extensionActions: [(_loans, () {})],
            onOpenTimeline: () {},
            onOpenBoard: () {},
            onFillInfo: () {},
            onEditDetails: onEditDetails,
            familyTree: FamilyTreeHost(
              storage: LocalVaultStorage(Directory.systemTemp),
              index: VaultIndex(
                notesByPath: {person.path: person},
                backlinksByTarget: const {},
              ),
              onOpenBoard: (_, _) {},
            ),
          ),
        ),
      ),
    );
  }

  testWidgets(
    'person header keeps primary actions visible and moves others to overflow',
    (tester) async {
      var edits = 0;
      await pumpHeader(
        tester,
        note: person,
        onOpenUrl: (_) {},
        onEditDetails: () => edits++,
      );

      // Only Timeline and More stay on the chip row (EP.2).
      for (final key in ['entity-timeline', 'entity-more']) {
        expect(find.byKey(Key(key)), findsOneWidget);
      }
      for (final key in [
        'entity-board-button',
        'entity-fill-info',
        'entity-loans',
        'entity-family-tree',
        'entity-edit-details',
        'entity-google-calendar',
      ]) {
        expect(find.byKey(Key(key)), findsNothing);
      }

      await tester.tap(find.byKey(const Key('entity-more')));
      await tester.pumpAndSettle();
      for (final key in [
        'entity-board-button',
        'entity-fill-info',
        'entity-loans',
        'entity-family-tree',
        'entity-edit-details',
      ]) {
        expect(find.byKey(Key(key)), findsOneWidget);
      }
      expect(find.byKey(const Key('entity-google-calendar')), findsNothing);
      await tester.tap(find.byKey(const Key('entity-edit-details')));
      await tester.pumpAndSettle();
      expect(edits, 1);
    },
  );

  testWidgets('event calendar opens its URL from overflow', (tester) async {
    final opened = <String>[];
    await pumpHeader(
      tester,
      note: event,
      onOpenUrl: opened.add,
      onEditDetails: () {},
    );

    expect(find.byKey(const Key('entity-google-calendar')), findsNothing);
    expect(find.byKey(const Key('entity-more')), findsOneWidget);
    await tester.tap(find.byKey(const Key('entity-more')));
    await tester.pumpAndSettle();
    for (final key in [
      'entity-loans',
      'entity-edit-details',
      'entity-google-calendar',
    ]) {
      expect(find.byKey(Key(key)), findsOneWidget);
    }
    expect(find.byKey(const Key('entity-family-tree')), findsNothing);
    await tester.tap(find.byKey(const Key('entity-google-calendar')));
    await tester.pumpAndSettle();
    expect(opened.single, startsWith('https://calendar.google.com/'));
    expect(opened.single, contains('20261112T203000'));
  });

  testWidgets('timeline alone does not need overflow', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityHeader(
            note: person,
            onOpenUrl: (_) {},
            onOpenTimeline: () {},
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('entity-timeline')), findsOneWidget);
    expect(find.byKey(const Key('entity-more')), findsNothing);
  });
}
