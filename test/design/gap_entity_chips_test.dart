import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/entity_header.dart';
import 'package:anthorum/widgets/entity_relationships.dart';
import 'package:anthorum_core/anthorum_core.dart';

NoteRef _note(
  String id,
  String title,
  String kind, {
  List<String> partOf = const [],
  Map<String, Object?> properties = const {},
}) => NoteRef(
  id: id,
  path: 'notes/$id.typ',
  title: title,
  kind: kind,
  outgoingLinks: const [],
  partOf: partOf,
  properties: properties,
);

final _ontology = Ontology([
  kCoreOntology,
  {
    'slots': {
      'organization': {
        'type': 'entity',
        'range': 'organization',
        'label': 'Organization',
      },
    },
    'classes': {
      'person': {
        'fields': ['organization'],
      },
    },
  },
]);

void main() {
  testWidgets('entity chips sit on one line (Compact UI, EP.2)', (
    tester,
  ) async {
    final northwind = _note(
      'o1',
      'Northwind Labs',
      'organization',
      partOf: ['hg'],
    );
    final people = [
      for (var i = 0; i < 12; i++)
        _note(
          'p$i',
          ['Mara Voss', 'Ines Okafor', 'Omar Reyes', 'Hana Kovac'][i % 4] +
              (i < 4 ? '' : ' $i'),
          'person',
          properties: {
            'organization': ['[[o1|Northwind Labs]]'],
            if (i < 3) 'employer': '[[o1|Northwind Labs]]',
          },
        ),
    ];
    final notes = [
      northwind,
      _note('hg', 'Harbor Group', 'organization'),
      _note('c1', 'Platform team', 'team', partOf: ['o1']),
      _note('c2', 'Press desk', 'team', partOf: ['o1']),
      _note('c3', 'Archive', 'team', partOf: ['o1']),
      ...people,
      for (var i = 0; i < 4; i++)
        _note(
          'a$i',
          'Paper $i',
          'paper',
          properties: {
            'organization': ['[[o1|Northwind Labs]]'],
          },
        ),
    ];
    final index = VaultIndex(
      notesByPath: {for (final note in notes) note.path: note},
      backlinksByTarget: {
        northwind.path: [
          for (final note in notes)
            if (note.properties.containsKey('organization')) note.path,
        ],
      },
    );

    var addedParent = false;
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Scaffold(
          body: SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: EntityHeader(
                note: northwind,
                onOpenUrl: (_) {},
                onAddParent: () => addedParent = true,
                relationships: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: kSpace12),
                  child: EntityRelationships(
                    note: northwind,
                    index: index,
                    ontology: _ontology,
                    kindTitle: (kind) =>
                        {'person': 'People', 'paper': 'Papers'}[kind] ?? kind,
                    onAdd: () {},
                    onRemove: (_) {},
                    onOpen: (_) {},
                    onOpenRelationTable: (_, _) {},
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final rects = [
      for (final e in find.byType(ActionChip).evaluate())
        tester.getRect(find.byWidget(e.widget)),
    ]..sort((a, b) => a.top.compareTo(b.top));
    // Phone: "+ add" is a More entry, so the one-line row is not cut
    // (persona night N-006).
    expect(find.text('+ add'), findsNothing);
    // One line that scrolls sideways: every chip shares the row's centre,
    // and the row is one tap target tall (no second row of chips).
    expect(rects.length, greaterThan(2));
    for (final rect in rects) {
      expect(rect.center.dy, rects.first.center.dy);
    }
    expect(
      tester.getSize(find.byKey(const Key('entity-chip-row'))).height,
      kMinTapTarget,
    );
    await tester.tap(find.byKey(const Key('entity-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add parent'));
    await tester.pumpAndSettle();
    expect(addedParent, isTrue);
  });
}
