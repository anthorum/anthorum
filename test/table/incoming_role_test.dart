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
      },
      'classes': {
        'person': {
          'fields': ['organization'],
        },
        'paper': {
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
  const ana = NoteRef(
    id: 'ana',
    path: 'notes/ana.typ',
    title: 'Ana',
    kind: 'person',
    outgoingLinks: [],
    properties: {
      'organization': ['[[acme|Acme]]'],
      'role': 'Engineer',
    },
  );
  const bo = NoteRef(
    id: 'bo',
    path: 'notes/bo.typ',
    title: 'Bo',
    kind: 'person',
    outgoingLinks: [],
    properties: {
      'organization': ['[[acme|Acme]]'],
      'role': '  Lead ',
    },
  );
  const cy = NoteRef(
    id: 'cy',
    path: 'notes/cy.typ',
    title: 'Cy',
    kind: 'person',
    outgoingLinks: [],
    properties: {
      'organization': ['[[acme|Acme]]'],
    },
  );
  const dee = NoteRef(
    id: 'dee',
    path: 'notes/dee.typ',
    title: 'Dee',
    kind: 'person',
    outgoingLinks: [],
    properties: {
      'organization': ['[[acme|Acme]]'],
      'role': '',
    },
  );
  const eli = NoteRef(
    id: 'eli',
    path: 'notes/eli.typ',
    title: 'Eli',
    kind: 'person',
    outgoingLinks: [],
    properties: {
      'organization': ['[[acme|Acme]]'],
      'role': 5,
    },
  );
  const paper = NoteRef(
    id: 'paper',
    path: 'notes/paper.typ',
    title: 'Paper',
    kind: 'paper',
    outgoingLinks: [],
    properties: {
      'organization': ['[[acme|Acme]]'],
    },
  );
  final index = VaultIndex(
    notesByPath: {
      for (final note in [acme, ana, bo, cy, dee, eli, paper]) note.path: note,
    },
    backlinksByTarget: {
      acme.path: [ana.path, bo.path, cy.path, dee.path, eli.path, paper.path],
    },
  );

  testWidgets('incoming rows show trimmed role, fallback kind, and open note', (
    tester,
  ) async {
    String? opened;
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityRelationships(
            note: acme,
            index: index,
            ontology: ontology,
            kindTitle: (kind) => kind == 'person' ? 'People' : kind,
            onAdd: () {},
            onRemove: (_) {},
            onOpen: (path) => opened = path,
          ),
        ),
      ),
    );

    await tester.tap(find.text('People · 5'));
    await tester.pumpAndSettle();
    final sheet = find.byType(BottomSheet);
    expect(
      find.descendant(of: sheet, matching: find.text('People · 5')),
      findsOneWidget,
    );

    final expected = <String, String>{
      'Ana': 'Engineer',
      'Bo': 'Lead',
      'Cy': 'Person',
      'Dee': 'Person',
      'Eli': 'Person',
    };
    for (final entry in expected.entries) {
      final row = find.ancestor(
        of: find.descendant(of: sheet, matching: find.text(entry.key)),
        matching: find.byType(ListTile),
      );
      expect(
        find.descendant(of: row, matching: find.text(entry.key)),
        findsOneWidget,
      );
      final tile = tester.widget<ListTile>(row);
      expect((tile.subtitle! as Text).data, entry.value);
    }
    final personTitles = ['Ana', 'Bo', 'Cy', 'Dee', 'Eli'];
    for (var i = 0; i < personTitles.length - 1; i++) {
      expect(
        tester.getTopLeft(find.text(personTitles[i])).dy,
        lessThan(tester.getTopLeft(find.text(personTitles[i + 1])).dy),
      );
    }

    await tester.tap(find.text('Cy'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(opened, cy.path);
  });

  testWidgets('paper without a role keeps the kind label', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityRelationships(
            note: acme,
            index: index,
            ontology: ontology,
            kindTitle: (kind) => kind == 'person' ? 'People' : kind,
            onAdd: () {},
            onRemove: (_) {},
            onOpen: (_) {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('paper · 1'));
    await tester.pumpAndSettle();
    final sheet = find.byType(BottomSheet);
    final row = find.ancestor(
      of: find.descendant(of: sheet, matching: find.text('Paper')),
      matching: find.byType(ListTile),
    );
    // The title and the subtitle both read "Paper": both finds reach one tile.
    final tile = tester.widget<ListTile>(row.first);
    expect((tile.title! as Text).data, 'Paper');
    expect((tile.subtitle! as Text).data, 'Paper');
  });
}
