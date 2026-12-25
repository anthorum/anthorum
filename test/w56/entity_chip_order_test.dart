import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum/widgets/entity_relationships.dart';

void main() {
  final ontology = Ontology([
    kCoreOntology,
    {
      'slots': {
        'organization': {'type': 'entity', 'range': 'organization'},
        'employer': {'type': 'entity', 'range': 'organization', 'max': 1},
        'mentor': {'type': 'entity', 'range': 'organization'},
      },
      'classes': {
        'person': {
          'fields': ['organization', 'employer', 'mentor'],
        },
        'paper': {
          'fields': ['organization'],
        },
        'event': {
          'fields': ['organization'],
        },
      },
    },
  ]);

  const acme = NoteRef(
    id: 'acme',
    path: 'notes/acme.typ',
    title: 'Acme',
    kind: 'organization',
    outgoingLinks: [],
  );
  const beta = NoteRef(
    id: 'beta',
    path: 'notes/beta.typ',
    title: 'Beta',
    kind: 'organization',
    outgoingLinks: [],
  );
  const ana = NoteRef(
    id: 'ana',
    path: 'notes/ana.typ',
    title: 'Ana',
    kind: 'person',
    outgoingLinks: [],
    properties: {
      'organization': ['[[acme|Acme]]'],
    },
  );
  const bo = NoteRef(
    id: 'bo',
    path: 'notes/bo.typ',
    title: 'Bo',
    kind: 'person',
    outgoingLinks: [],
    properties: {
      'organization': ['[[acme|Acme]]', '[[beta|Beta]]'],
      'employer': '[[acme|Acme]]',
    },
  );
  const cy = NoteRef(
    id: 'cy',
    path: 'notes/cy.typ',
    title: 'Cy',
    kind: 'person',
    outgoingLinks: [],
    properties: {
      'organization': ['[[Acme]]'],
    },
  );
  const di = NoteRef(
    id: 'di',
    path: 'notes/di.typ',
    title: 'Di',
    kind: 'person',
    outgoingLinks: [],
    properties: {'mentor': '[[acme|Acme]]'},
  );
  const paperNote = NoteRef(
    id: 'paper',
    path: 'notes/paper.typ',
    title: 'Paper',
    kind: 'paper',
    outgoingLinks: [],
    properties: {
      'organization': ['[[acme|Acme]]'],
    },
  );
  const launch = NoteRef(
    id: 'launch',
    path: 'notes/launch.typ',
    title: 'Launch',
    kind: 'event',
    outgoingLinks: [],
    properties: {
      'organization': ['[[acme|Acme]]'],
    },
  );
  const noLinks = NoteRef(
    id: 'unlinked',
    path: 'notes/unlinked.typ',
    title: 'Unlinked',
    kind: 'organization',
    outgoingLinks: [],
  );
  final reverseIndex = VaultIndex(
    notesByPath: {
      for (final note in [
        acme,
        beta,
        ana,
        bo,
        cy,
        di,
        paperNote,
        launch,
        noLinks,
      ])
        note.path: note,
    },
    backlinksByTarget: {
      acme.path: [
        ana.path,
        bo.path,
        cy.path,
        di.path,
        paperNote.path,
        launch.path,
      ],
      beta.path: [bo.path],
    },
  );

  String kindTitle(String kind) =>
      {'person': 'People', 'paper': 'Papers', 'event': 'Events'}[kind] ?? kind;

  Widget page(NoteRef note, {VaultIndex? index}) => MaterialApp(
    home: Scaffold(
      body: EntityRelationships(
        note: note,
        index: index ?? reverseIndex,
        ontology: ontology,
        kindTitle: kindTitle,
        onAdd: () {},
        onRemove: (_) {},
        onOpen: (_) {},
      ),
    ),
  );

  List<String?> chipLabels(WidgetTester tester) => tester
      .widgetList<ActionChip>(find.byType(ActionChip))
      .map((chip) => (chip.label as Text).data)
      .toList();

  testWidgets('orders relationship chips by incoming count and field count', (
    tester,
  ) async {
    await tester.pumpWidget(page(acme));

    expect(chipLabels(tester), [
      'Contains · 0',
      'People (Organization) · 3',
      'People (Employer) · 1',
      'People (Mentor) · 1',
      'Events · 1',
      'Papers · 1',
    ]);
    expect(find.text('Contains 0'), findsNothing);
  });

  testWidgets('shows a plain kind chip when a kind has one incoming field', (
    tester,
  ) async {
    await tester.pumpWidget(page(beta));

    expect(chipLabels(tester), ['Contains · 0', 'People · 1']);
  });

  testWidgets('shows the child count in Contains', (tester) async {
    const parent = NoteRef(
      id: 'proj',
      path: 'notes/proj.typ',
      title: 'Project',
      kind: 'project',
      outgoingLinks: [],
    );
    const childPerson = NoteRef(
      id: 'child-person',
      path: 'notes/child-person.typ',
      title: 'Ada',
      kind: 'person',
      outgoingLinks: [],
      partOf: ['proj'],
    );
    const childOrganization = NoteRef(
      id: 'child-organization',
      path: 'notes/child-organization.typ',
      title: 'Acme Child',
      kind: 'organization',
      outgoingLinks: [],
      partOf: ['proj'],
    );
    final childrenIndex = VaultIndex(
      notesByPath: {
        parent.path: parent,
        childPerson.path: childPerson,
        childOrganization.path: childOrganization,
      },
      backlinksByTarget: const {},
    );
    await tester.pumpWidget(page(parent, index: childrenIndex));

    expect(find.text('Contains · 2'), findsOneWidget);
  });
}
