import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/ds/app_sheet.dart';
import 'package:anthorum/widgets/ds/property_pill.dart';
import 'package:anthorum/widgets/entity_relationships.dart';

void main() {
  const lab = NoteRef(
    id: 'lab',
    path: 'notes/lab.typ',
    title: 'Lab',
    kind: 'organization',
    outgoingLinks: [],
  );
  const university = NoteRef(
    id: 'university',
    path: 'notes/university.typ',
    title: 'University',
    kind: 'place',
    outgoingLinks: [],
  );
  const person = NoteRef(
    id: 'person',
    path: 'notes/person.typ',
    title: 'Ada',
    kind: 'person',
    outgoingLinks: [],
    partOf: ['lab', 'university'],
  );

  VaultIndex indexFor(Iterable<NoteRef> notes) => VaultIndex(
    notesByPath: {for (final note in notes) note.path: note},
    backlinksByTarget: const {},
  );

  Widget mount({
    required NoteRef note,
    required VaultIndex index,
    required VoidCallback onAdd,
    required ValueChanged<String> onRemove,
    required ValueChanged<String> onOpen,
  }) => MaterialApp(
    home: Scaffold(
      body: EntityRelationships(
        note: note,
        index: index,
        onAdd: onAdd,
        onRemove: onRemove,
        onOpen: onOpen,
      ),
    ),
  );

  testWidgets(
    'parents are neutral property pills with tap and long-press actions',
    (tester) async {
      String? opened;
      final removed = <String>[];
      await tester.pumpWidget(
        mount(
          note: person,
          index: indexFor([lab, university, person]),
          onAdd: () {},
          onRemove: removed.add,
          onOpen: (path) => opened = path,
        ),
      );

      expect(find.byType(InputChip), findsNothing);
      expect(find.byIcon(Icons.close), findsNothing);
      expect(find.text('Lab'), findsOneWidget);
      expect(find.text('University'), findsOneWidget);
      final pills = tester.widgetList<PropertyPill>(find.byType(PropertyPill));
      expect(
        pills.map((pill) => pill.tone),
        everyElement(PropertyPillTone.neutral),
      );
      expect(find.byIcon(iconForKind('organization')), findsNothing);

      await tester.tap(find.text('University'));
      expect(opened, university.path);

      await tester.longPress(find.text('Lab'));
      await tester.pumpAndSettle();
      final sheet = find.byWidgetPredicate((widget) => widget is AppSheet);
      expect(sheet, findsOneWidget);
      expect(
        find.descendant(of: sheet, matching: find.text('Lab')),
        findsOneWidget,
      );
      final remove = find.byKey(const Key('part-of-remove'));
      expect(remove, findsOneWidget);
      expect(
        find.descendant(of: remove, matching: find.text('Remove from Part of')),
        findsOneWidget,
      );
      await tester.tap(remove);
      await tester.pumpAndSettle();
      expect(removed, ['lab']);
    },
  );

  testWidgets('dismissing the remove sheet does not remove a parent', (
    tester,
  ) async {
    final removed = <String>[];
    await tester.pumpWidget(
      mount(
        note: person,
        index: indexFor([lab, university, person]),
        onAdd: () {},
        onRemove: removed.add,
        onOpen: (_) {},
      ),
    );
    await tester.longPress(find.text('Lab'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(12, 12));
    await tester.pumpAndSettle();
    expect(removed, isEmpty);
  });

  testWidgets('add is a text button and empty parent rows retain their label', (
    tester,
  ) async {
    var added = 0;
    await tester.pumpWidget(
      mount(
        note: person,
        index: indexFor([lab, university, person]),
        onAdd: () => added++,
        onRemove: (_) {},
        onOpen: (_) {},
      ),
    );
    expect(find.text('+ add'), findsOneWidget);
    expect(find.byTooltip('Add parent'), findsOneWidget);
    expect(find.byIcon(Icons.add), findsNothing);
    await tester.tap(find.text('+ add'));
    expect(added, 1);

    const empty = NoteRef(
      id: 'empty',
      path: 'notes/empty.typ',
      title: 'Empty',
      kind: 'person',
      outgoingLinks: [],
    );
    await tester.pumpWidget(
      mount(
        note: empty,
        index: indexFor([empty]),
        onAdd: () {},
        onRemove: (_) {},
        onOpen: (_) {},
      ),
    );
    expect(find.text('Part of'), findsOneWidget);
    expect(find.text('+ add'), findsOneWidget);
    expect(find.byType(PropertyPill), findsNothing);
  });

  testWidgets(
    'unknown parent ids remain visible, inert on tap, and removable',
    (tester) async {
      const orphan = NoteRef(
        id: 'orphan',
        path: 'notes/orphan.typ',
        title: 'Orphan',
        kind: 'person',
        outgoingLinks: [],
        partOf: ['missing-parent'],
      );
      String? opened;
      String? removed;
      await tester.pumpWidget(
        mount(
          note: orphan,
          index: indexFor([orphan]),
          onAdd: () {},
          onRemove: (id) => removed = id,
          onOpen: (path) => opened = path,
        ),
      );
      expect(find.text('missing-parent'), findsOneWidget);
      await tester.tap(find.text('missing-parent'));
      expect(opened, isNull);
      await tester.longPress(find.text('missing-parent'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('part-of-remove')));
      await tester.pumpAndSettle();
      expect(removed, 'missing-parent');
    },
  );

  testWidgets('parent and add controls meet the 48 dp target', (tester) async {
    await tester.pumpWidget(
      mount(
        note: person,
        index: indexFor([lab, university, person]),
        onAdd: () {},
        onRemove: (_) {},
        onOpen: (_) {},
      ),
    );
    final hitTargets = find.byKey(const Key('property-pill-hit'));
    expect(hitTargets, findsNWidgets(2));
    for (final target in hitTargets.evaluate()) {
      expect(
        tester.getSize(find.byWidget(target.widget)).height,
        greaterThanOrEqualTo(kMinTapTarget),
      );
    }
    expect(
      tester.getSize(find.widgetWithText(TextButton, '+ add')).height,
      greaterThanOrEqualTo(kMinTapTarget),
    );
  });

  testWidgets('long parent title stays one line and ellipsized on a phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const longParent = NoteRef(
      id: 'long-parent',
      path: 'notes/long-parent.typ',
      title: 'A very long organization name that cannot fit on a phone chip',
      kind: 'organization',
      outgoingLinks: [],
    );
    const child = NoteRef(
      id: 'child',
      path: 'notes/child.typ',
      title: 'Child',
      outgoingLinks: [],
      partOf: ['long-parent'],
    );
    await tester.pumpWidget(
      mount(
        note: child,
        index: indexFor([longParent, child]),
        onAdd: () {},
        onRemove: (_) {},
        onOpen: (_) {},
      ),
    );
    final title = tester.widget<Text>(find.text(longParent.title));
    expect(title.maxLines, 1);
    expect(title.overflow, TextOverflow.ellipsis);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Contains and incoming relationship chips remain after Part of', (
    tester,
  ) async {
    final ontology = Ontology([
      kCoreOntology,
      {
        'slots': {
          'organization': {'type': 'entity', 'range': 'organization'},
        },
        'classes': {
          'person': {
            'fields': ['organization'],
          },
        },
      },
    ]);
    const child = NoteRef(
      id: 'child',
      path: 'notes/child.typ',
      title: 'Child',
      kind: 'organization',
      outgoingLinks: [],
      partOf: ['lab'],
    );
    const incoming = NoteRef(
      id: 'incoming',
      path: 'notes/incoming.typ',
      title: 'Incoming',
      kind: 'person',
      outgoingLinks: [],
      properties: {
        'organization': ['[[lab|Lab]]'],
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityRelationships(
            note: lab,
            index: VaultIndex(
              notesByPath: {
                for (final n in [lab, child, incoming]) n.path: n,
              },
              backlinksByTarget: {
                lab.path: [incoming.path],
              },
            ),
            ontology: ontology,
            onAdd: () {},
            onRemove: (_) {},
            onOpen: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('Contains · 1'), findsOneWidget);
    expect(find.text('Part of'), findsOneWidget);
    expect(find.text('person · 1'), findsOneWidget);
    expect(find.byType(PropertyPill), findsNothing);
  });
}
