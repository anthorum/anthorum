import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

String _note(String id, String title, String kind, [String body = '']) =>
    '''
#show: tylog.note.with(
  id: "$id",
  title: "$title",
  kind: "$kind",
)

$body
''';

void main() {
  late LocalVaultStorage storage;
  late VaultIndex index;
  final ontology = Ontology([
    kCoreOntology,
    {
      'slots': {
        'organization': {'type': 'entity', 'range': 'organization'},
        'employer': {'type': 'entity', 'range': 'organization', 'max': 1},
        'reviewer': {'type': 'entity'},
      },
      'classes': {
        'person': {
          'fields': ['organization', 'employer'],
        },
        'paper': {
          'fields': ['reviewer', 'organization'],
        },
      },
    },
  ]);

  setUpAll(() async {
    final root = await Directory.systemTemp.createTemp('tylog-incoming-');
    addTearDown(() => root.delete(recursive: true));
    storage = LocalVaultStorage(root);
    final notes = {
      'org1': ('Acme', 'organization', ''),
      'org2': ('Beta', 'organization', ''),
      'ana': ('Ana', 'person', 'organization:: ["[[org1|Acme]]"]'),
      'bo': (
        'Bo',
        'person',
        'organization:: ["[[org1|Acme]]", "[[org2|Beta]]"]\nemployer:: "[[org1|Acme]]"',
      ),
      'cy': ('Cy', 'person', 'organization:: ["[[Acme]]"]'),
      'di': ('Di', 'person', 'Nothing in a link field. See [[Acme]].'),
      'p1': ('P1', 'paper', 'organization:: ["[[org1|x]]"]'),
      'ed': ('Ed', 'person', 'part_of:: ["org1"]'),
      'unlinked': ('Unlinked', 'organization', ''),
    };
    for (final entry in notes.entries) {
      await storage.writeText(
        'notes/${entry.key}.typ',
        _note(entry.key, entry.value.$1, entry.value.$2, entry.value.$3),
      );
    }
    index = await scanVaultStorage(storage);
  });

  NoteRef note(String id) => index.notes.singleWhere((n) => n.id == id);

  test('groups reverse entity fields by kind and sorts notes by title', () {
    final relations = incomingRelations(index, note('org1'), ontology);
    expect(
      [for (final relation in relations) (relation.kind, relation.field)],
      [
        ('paper', 'organization'),
        ('person', 'employer'),
        ('person', 'organization'),
      ],
    );
    expect(
      [
        for (final relation in relations)
          relation.notes.map((n) => n.title).toList(),
      ],
      [
        ['P1'],
        ['Bo'],
        ['Ana', 'Bo', 'Cy'],
      ],
    );
    expect(
      relations.expand((relation) => relation.notes).map((n) => n.id),
      isNot(contains('di')),
    );
    expect(
      relations.expand((relation) => relation.notes).map((n) => n.id),
      isNot(contains('ed')),
    );
  });

  test('matches title links and groups links to Beta', () {
    final relations = incomingRelations(index, note('org2'), ontology);
    expect(relations, hasLength(1));
    expect(
      (relations.single.kind, relations.single.field),
      ('person', 'organization'),
    );
    expect(relations.single.notes.map((n) => n.title), ['Bo']);
  });

  test('returns empty when no note links to the target', () {
    expect(incomingRelations(index, note('unlinked'), ontology), isEmpty);
  });

  test('only considers notes in backlinksByTarget for the target path', () {
    final withoutBacklinks = VaultIndex(
      notesByPath: index.notesByPath,
      backlinksByTarget: {...index.backlinksByTarget, note('org1').path: []},
    );
    expect(
      incomingRelations(withoutBacklinks, note('org1'), ontology),
      isEmpty,
    );
  });
}
