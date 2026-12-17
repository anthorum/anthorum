import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

NoteRef _note(String kind, [Map<String, Object?> properties = const {}]) =>
    NoteRef(
      id: '$kind-${properties['source'] ?? ''}',
      path: '$kind-${properties['source'] ?? ''}.typ',
      title: kind,
      kind: kind,
      outgoingLinks: const [],
      properties: properties,
    );

void main() {
  test('origin follows the conceptual model', () {
    expect(originOf(_note('daily')), NoteOrigin.typed);
    expect(originOf(_note('note')), NoteOrigin.typed);
    expect(originOf(_note('screenshot')), NoteOrigin.extracted);
    expect(originOf(_note('audio')), NoteOrigin.extracted);
    expect(originOf(_note('article')), NoteOrigin.imported);
    expect(
      originOf(_note('person', {'source': 'contacts'})),
      NoteOrigin.imported,
    );
    expect(
      originOf(_note('place', {'source': 'openlabtwin'})),
      NoteOrigin.institutional,
    );
    expect(
      originOf(_note('equipment', {'source': 'lab'})),
      NoteOrigin.institutional,
    );
  });

  test('note graph nodes carry their origin; hubs are typed', () {
    final notes = [
      _note('daily'),
      _note('audio'),
      _note('place', {'source': 'openlabtwin'}),
    ];
    final graph = buildNoteGraph(
      VaultIndex(
        notesByPath: {
          for (final n in notes)
            n.path: NoteRef(
              id: n.id,
              path: n.path,
              title: n.title,
              kind: n.kind,
              outgoingLinks: const [],
              tags: const ['shared'],
              properties: n.properties,
            ),
        },
        backlinksByTarget: const {},
      ),
    );
    expect(
      {for (final n in graph.nodes) n.path: n.origin},
      {
        'daily-.typ': NoteOrigin.typed,
        'audio-.typ': NoteOrigin.extracted,
        'place-openlabtwin.typ': NoteOrigin.institutional,
        'concept:shared': NoteOrigin.typed,
      },
    );
  });
}
