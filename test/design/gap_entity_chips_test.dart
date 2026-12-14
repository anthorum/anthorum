import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tylog/widgets/constants.dart';
import 'package:tylog/widgets/entity_header.dart';
import 'package:tylog/widgets/entity_relationships.dart';
import 'package:tylog_core/tylog_core.dart';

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

    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: tyLogTheme(Brightness.light),
        home: Scaffold(
          body: SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: EntityHeader(
                note: northwind,
                onOpenUrl: (_) {},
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
    // The "+ add" the user sees: plain grey, regular weight (not the button's bold blue).
    final style = tester
        .widget<RichText>(
          find
              .descendant(
                of: find
                    .ancestor(
                      of: find.text('+ add'),
                      matching: find.byType(TextButton),
                    )
                    .first,
                matching: find.byType(RichText),
              )
              .first,
        )
        .text
        .style!;
    final scheme = Theme.of(tester.element(find.text('+ add'))).colorScheme;
    expect(style.color, scheme.onSurfaceVariant);
    expect(style.fontWeight, FontWeight.w400);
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
  });
}
