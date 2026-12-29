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
final _tree = ExtensionLine(
  Surface.entityFamilyTree,
  'entity-family-tree',
  (_) async {},
);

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
            extensionActions: [
              (_loans, () {}),
              if (note.kind == 'person') (_tree, () {}),
            ],
            onOpenTimeline: () {},
            onOpenBoard: () {},
            onFillInfo: () {},
            onEditDetails: onEditDetails,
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

  testWidgets('a project offers its own vault, and the way back', (
    tester,
  ) async {
    final pressed = <String>[];
    for (final (key, label) in [
      ('entity-move-out', 'Move to its own vault'),
      ('entity-put-back', 'Put back from its own vault'),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EntityHeader(
              key: ValueKey(key),
              note: const NoteRef(
                id: 'shed',
                path: 'notes/shed.typ',
                title: 'Garden shed',
                kind: 'project',
                outgoingLinks: [],
              ),
              onOpenUrl: (_) {},
              onOpenTimeline: () {},
              onMoveOut: key == 'entity-move-out'
                  ? () => pressed.add('out')
                  : null,
              onPutBack: key == 'entity-put-back'
                  ? () => pressed.add('back')
                  : null,
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('entity-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(pressed, ['out', 'back']);
  });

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
