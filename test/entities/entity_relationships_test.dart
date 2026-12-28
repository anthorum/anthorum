import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/property_pill.dart';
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
    id: 'uni',
    path: 'notes/uni.typ',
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
    partOf: ['lab', 'uni'],
  );
  const paper = NoteRef(
    id: 'paper',
    path: 'notes/paper.typ',
    title: 'Paper',
    kind: 'article',
    outgoingLinks: [],
    partOf: ['lab'],
  );
  final index = VaultIndex(
    notesByPath: {
      for (final note in [lab, university, person, paper]) note.path: note,
    },
    backlinksByTarget: const {},
  );

  testWidgets('parent chips open, remove by id, and offer adding', (
    tester,
  ) async {
    String? opened;
    String? removed;
    var added = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: EntityRelationships(
              note: person,
              index: index,
              onAdd: () => added = true,
              onRemove: (id) => removed = id,
              onOpen: (path) => opened = path,
            ),
          ),
        ),
      ),
    );
    expect(find.byType(PropertyPill), findsNWidgets(2));
    expect(find.byIcon(iconForKind(lab.kind)), findsNothing);
    await tester.tap(find.text('University'));
    expect(opened, university.path);
    await tester.longPress(find.text('Lab'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove from Part of'));
    await tester.pumpAndSettle();
    expect(removed, 'lab');
    await tester.tap(find.byTooltip('Add parent'));
    expect(added, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an empty Contains list offers to add a page', (tester) async {
    var added = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityRelationships(
            note: person,
            index: index,
            onAdd: () {},
            onAddChild: () => added++,
            onRemove: (_) {},
            onOpen: (_) {},
          ),
        ),
      ),
    );
    await tester.tap(find.textContaining('Contains ·'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add a page'));
    await tester.pumpAndSettle();
    expect(added, 1);
    expect(find.text('Add a page'), findsNothing);
  });

  testWidgets('Contains groups kinds and lists a child under each parent', (
    tester,
  ) async {
    String? opened;
    for (final parent in [lab, university]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EntityRelationships(
              note: parent,
              index: index,
              onAdd: () {},
              onRemove: (_) {},
              onOpen: (path) => opened = path,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Contains · ${parent == lab ? 2 : 1}'));
      await tester.pumpAndSettle();
      expect(find.text('Person (1)'), findsOneWidget);
      expect(find.byIcon(iconForKind('person')), findsOneWidget);
      expect(find.text('Paper'), parent == lab ? findsOneWidget : findsNothing);
      await tester.ensureVisible(find.text('Ada'));
      await tester.tap(find.text('Ada'));
      expect(opened, person.path);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('long parent names remain actionable on a 360 dp screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const parent = NoteRef(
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
    final phoneIndex = VaultIndex(
      notesByPath: {parent.path: parent, child.path: child},
      backlinksByTarget: {},
    );
    String? opened;
    String? removed;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityRelationships(
            note: child,
            index: phoneIndex,
            onAdd: () {},
            onRemove: (id) => removed = id,
            onOpen: (path) => opened = path,
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    final parentLabel = tester.widget<Text>(find.text(parent.title));
    expect(parentLabel.maxLines, 1);
    expect(parentLabel.overflow, TextOverflow.ellipsis);
    await tester.tap(find.text(parent.title));
    expect(opened, parent.path);
    await tester.longPress(find.text(parent.title));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove from Part of'));
    await tester.pumpAndSettle();
    expect(removed, parent.id);
    await tester.tap(find.text('Contains · 0'));
    await tester.pumpAndSettle();
    expect(find.text('Nothing in it yet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('legacy project parent can be removed from the saved header', (
    tester,
  ) async {
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('entity-relationship'),
    );
    final file = File('${dir!.path}/person.typ');
    const body = '\n\nBody stays byte-for-byte.\n';
    const source =
        '#import "/_system/tylog.typ" as tylog\n'
        '#show: tylog.note.with(id: "person", title: "Ada", '
        'kind: "person", project: "lab", '
        'properties: (part_of: ("lab", "uni"),))$body';
    await tester.runAsync(() => file.writeAsString(source));
    final legacyPerson = NoteRef(
      id: 'person',
      path: file.path,
      title: 'Ada',
      kind: 'person',
      outgoingLinks: const [],
      project: 'lab',
      partOf: const ['lab', 'uni'],
    );
    var removed = false;
    Future<void>? saveOnRemove;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityRelationships(
            note: legacyPerson,
            index: index,
            onAdd: () {},
            onOpen: (_) {},
            onRemove: (id) {
              removed = true;
              saveOnRemove = tester.runAsync(() async {
                var updated = await file.readAsString();
                updated = replaceNoteFields(updated, const {'project': 'none'});
                updated = replaceNotePartOf(
                  updated,
                  NoteMetadataDraft.fromNote(legacyPerson),
                  const ['uni'],
                );
                await file.writeAsString(updated);
              });
            },
          ),
        ),
      ),
    );
    await tester.longPress(find.text('Lab'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove from Part of'));
    await tester.pump();
    await saveOnRemove;
    final saved = await tester.runAsync(file.readAsString);
    expect(removed, isTrue);
    expect(saved, contains('project: none'));
    expect(saved, contains('"part_of": ("uni",)'));
    expect(saved, endsWith(body));
    await tester.runAsync(() => dir.delete(recursive: true));
  });

  group('incoming links', () {
    final ontology = Ontology([
      kCoreOntology,
      {
        'slots': {
          'organization': {'type': 'entity', 'range': 'organization'},
          'employer': {'type': 'entity', 'range': 'organization', 'max': 1},
        },
        'classes': {
          'person': {
            'fields': ['organization', 'employer'],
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
    const noLinks = NoteRef(
      id: 'unlinked',
      path: 'notes/unlinked.typ',
      title: 'Unlinked',
      kind: 'organization',
      outgoingLinks: [],
    );
    final reverseIndex = VaultIndex(
      notesByPath: {
        for (final note in [acme, beta, ana, bo, cy, paperNote, noLinks])
          note.path: note,
      },
      backlinksByTarget: {
        acme.path: [ana.path, bo.path, cy.path, paperNote.path],
        beta.path: [bo.path],
      },
    );
    String? opened;

    Widget page({
      required NoteRef note,
      VaultIndex? suppliedIndex,
      Ontology? suppliedOntology,
      String Function(String kind)? kindTitle,
      void Function(String kind, String field)? onOpenRelationTable,
    }) => MaterialApp(
      home: Scaffold(
        body: EntityRelationships(
          note: note,
          index: suppliedIndex ?? reverseIndex,
          ontology: suppliedOntology,
          kindTitle: kindTitle,
          onOpenRelationTable: onOpenRelationTable,
          onAdd: () {},
          onRemove: (_) {},
          onOpen: (path) => opened = path,
        ),
      ),
    );

    String kindTitle(String kind) =>
        {'person': 'People', 'paper': 'Papers'}[kind] ?? kind;

    testWidgets('shows reverse chips after Contains in sorted order', (
      tester,
    ) async {
      await tester.pumpWidget(
        page(note: acme, suppliedOntology: ontology, kindTitle: kindTitle),
      );
      expect(find.text('Contains · 0'), findsOneWidget);
      expect(find.text('Papers · 1'), findsOneWidget);
      expect(find.text('People (Employer) · 1'), findsOneWidget);
      expect(find.text('People (Organization) · 3'), findsOneWidget);
      final labels = tester
          .widgetList<Text>(find.byType(Text))
          .map((text) => text.data)
          .whereType<String>()
          .toList();
      expect(
        labels.indexOf('Contains · 0'),
        lessThan(labels.indexOf('People (Organization) · 3')),
      );
      expect(
        labels.indexOf('People (Organization) · 3'),
        lessThan(labels.indexOf('People (Employer) · 1')),
      );
      expect(
        labels.indexOf('People (Employer) · 1'),
        lessThan(labels.indexOf('Papers · 1')),
      );
    });

    testWidgets('omits empty and ontology-free reverse chips', (tester) async {
      await tester.pumpWidget(
        page(note: noLinks, suppliedOntology: ontology, kindTitle: kindTitle),
      );
      expect(find.textContaining('People'), findsNothing);
      await tester.pumpWidget(page(note: acme, kindTitle: kindTitle));
      expect(find.textContaining('People'), findsNothing);
      expect(find.textContaining('Papers'), findsNothing);
    });

    testWidgets('opens the filtered reverse relation sheet', (tester) async {
      await tester.pumpWidget(
        page(
          note: acme,
          suppliedOntology: ontology,
          kindTitle: kindTitle,
          // The button exists only with this callback (rule 5).
          onOpenRelationTable: (_, _) {},
        ),
      );
      await tester.tap(find.text('People (Organization) · 3'));
      await tester.pumpAndSettle();
      expect(find.text('People · 3'), findsOneWidget);
      expect(find.text('Organization is Acme'), findsOneWidget);
      expect(find.text('Ana'), findsOneWidget);
      expect(find.text('Bo'), findsOneWidget);
      expect(find.text('Cy'), findsOneWidget);
      expect(find.text('Open database'), findsOneWidget);
      final labels = tester
          .widgetList<Text>(find.byType(Text))
          .map((text) => text.data)
          .whereType<String>()
          .toList();
      expect(labels.indexOf('Ana'), lessThan(labels.indexOf('Bo')));
      expect(labels.indexOf('Bo'), lessThan(labels.indexOf('Cy')));
    });

    testWidgets('a label equal to its field key uses the field title', (
      tester,
    ) async {
      final duplicateLabelOntology = Ontology([
        kCoreOntology,
        {
          'slots': {
            'organization': {
              'type': 'entity',
              'range': 'organization',
              'label': 'organization',
            },
          },
          'classes': {
            'person': {
              'fields': ['organization'],
            },
          },
        },
      ]);
      await tester.pumpWidget(
        page(
          note: acme,
          suppliedOntology: duplicateLabelOntology,
          kindTitle: kindTitle,
        ),
      );
      await tester.tap(find.text('People · 3'));
      await tester.pumpAndSettle();
      expect(find.text('Organization is Acme'), findsOneWidget);
    });

    testWidgets('unnamed underscore fields use the field title in chips', (
      tester,
    ) async {
      const homeOrgPerson = NoteRef(
        id: 'home-org-person',
        path: 'notes/home-org-person.typ',
        title: 'Dee',
        kind: 'person',
        outgoingLinks: [],
        properties: {
          'organization': '[[acme|Acme]]',
          'home_org': '[[acme|Acme]]',
        },
      );
      final homeOrgIndex = VaultIndex(
        notesByPath: {
          for (final note in [acme, homeOrgPerson]) note.path: note,
        },
        backlinksByTarget: {
          acme.path: [homeOrgPerson.path],
        },
      );
      final homeOrgOntology = Ontology([
        kCoreOntology,
        {
          'slots': {
            'organization': {'type': 'entity', 'range': 'organization'},
            'home_org': {'type': 'entity', 'range': 'organization'},
          },
          'classes': {
            'person': {
              'fields': ['organization', 'home_org'],
            },
          },
        },
      ]);
      await tester.pumpWidget(
        page(
          note: acme,
          suppliedIndex: homeOrgIndex,
          suppliedOntology: homeOrgOntology,
          kindTitle: kindTitle,
        ),
      );
      expect(find.text('People (Home org) · 1'), findsOneWidget);
    });

    testWidgets('keeps a real field label in the chip and sheet', (
      tester,
    ) async {
      final employerOntology = Ontology([
        kCoreOntology,
        {
          'slots': {
            'organization': {'type': 'entity', 'range': 'organization'},
            'employer': {
              'type': 'entity',
              'range': 'organization',
              'label': 'Employer of record',
            },
          },
          'classes': {
            'person': {
              'fields': ['organization', 'employer'],
            },
          },
        },
      ]);
      await tester.pumpWidget(
        page(
          note: acme,
          suppliedOntology: employerOntology,
          kindTitle: kindTitle,
        ),
      );
      await tester.tap(find.text('People (Employer of record) · 1'));
      await tester.pumpAndSettle();
      expect(find.text('Employer of record is Acme'), findsOneWidget);
    });

    testWidgets('opens a person from the reverse relation sheet', (
      tester,
    ) async {
      await tester.pumpWidget(
        page(note: acme, suppliedOntology: ontology, kindTitle: kindTitle),
      );
      await tester.tap(find.text('People (Organization) · 3'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bo'));
      await tester.pumpAndSettle();
      expect(opened, bo.path);
      expect(find.text('People · 3'), findsNothing);
    });

    testWidgets(
      'opens the matching database and hides the button without callback',
      (tester) async {
        (String, String)? table;
        await tester.pumpWidget(
          page(
            note: acme,
            suppliedOntology: ontology,
            kindTitle: kindTitle,
            onOpenRelationTable: (kind, field) => table = (kind, field),
          ),
        );
        await tester.tap(find.text('People (Organization) · 3'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open database'));
        await tester.pumpAndSettle();
        expect(table, ('person', 'organization'));
        expect(find.text('People · 3'), findsNothing);

        await tester.pumpWidget(
          page(note: acme, suppliedOntology: ontology, kindTitle: kindTitle),
        );
        await tester.tap(find.text('People (Organization) · 3'));
        await tester.pumpAndSettle();
        expect(find.text('Open database'), findsNothing);
      },
    );

    testWidgets('recomputes incoming relations only for a new index', (
      tester,
    ) async {
      var titleCalls = 0;
      String countingTitle(String kind) {
        titleCalls++;
        return kindTitle(kind);
      }

      await tester.pumpWidget(
        page(note: acme, suppliedOntology: ontology, kindTitle: countingTitle),
      );
      final firstCount = titleCalls;
      await tester.pumpWidget(
        page(note: acme, suppliedOntology: ontology, kindTitle: countingTitle),
      );
      expect(titleCalls, firstCount);
      await tester.pumpWidget(
        page(
          note: acme,
          suppliedIndex: VaultIndex(
            notesByPath: reverseIndex.notesByPath,
            backlinksByTarget: reverseIndex.backlinksByTarget,
          ),
          suppliedOntology: ontology,
          kindTitle: countingTitle,
        ),
      );
      expect(titleCalls, greaterThan(firstCount));
    });
  });

  testWidgets('an index that changed in place is read again', (tester) async {
    final changing = VaultIndex(
      notesByPath: {
        for (final note in [lab, person]) note.path: note,
      },
      backlinksByTarget: const {},
    );
    Future<void> show(int revision) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityRelationships(
            note: lab,
            index: changing,
            indexRevision: revision,
            onAdd: () {},
            onRemove: (_) {},
            onOpen: (_) {},
          ),
        ),
      ),
    );
    await show(1);
    expect(find.text('Contains · 1'), findsOneWidget);
    changing.notesByPath[paper.path] = paper;
    await show(2);
    expect(find.text('Contains · 2'), findsOneWidget);
  });
}
