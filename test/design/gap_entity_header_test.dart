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
  testWidgets('entity header typography uses the intended hierarchy', (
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

    void expectStyle(String text, String tokenName, Color color) {
      final finder = find.text(text);
      expect(finder, findsOneWidget);
      final actual = tester.widget<Text>(finder).style!;
      final token = kTypeTokens[tokenName]!;
      expect(actual.fontSize, token.size);
      expect(actual.fontWeight, FontWeight.values[token.weight ~/ 100 - 1]);
      expect(actual.color, color);
    }

    final scheme = Theme.of(tester.element(find.text('Part of'))).colorScheme;
    // The title and kind live in the app bar (EP.1); the header does not
    // repeat them.
    expect(find.text('Northwind Labs'), findsNothing);
    expectStyle('Part of', 'labelMedium', scheme.onSurfaceVariant);
    expectStyle('+ add', 'bodyMedium', scheme.onSurfaceVariant);
    expectStyle('Contains · 3', 'labelLarge', scheme.onSurfaceVariant);
  });
}
