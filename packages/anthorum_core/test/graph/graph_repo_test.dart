import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

NoteRef _note(String id, Map<String, Object?> properties) => NoteRef(
  id: id,
  path: '$id.typ',
  title: id,
  outgoingLinks: const [],
  properties: properties,
);

void main() {
  test('repositories the vault works with become hubs in the note graph', () {
    final index = VaultIndex(
      notesByPath: {
        for (final n in [
          _note('project', {'github': 'me/app'}),
          _note('clip1', {'url': 'https://github.com/me/app/issues/1'}),
          _note('clip2', {'url': 'https://github.com/x/lib'}),
          _note('clip3', {'url': 'https://github.com/x/lib/pull/4'}),
          _note('oneoff', {'url': 'https://github.com/y/once'}),
        ])
          n.path: n,
      },
      backlinksByTarget: const {},
    );
    final graph = buildNoteGraph(index);
    final hubs = {
      for (final n in graph.nodes)
        if (n.path.startsWith(repoNodePrefix)) n.path: n,
    };
    // Declared by a project, or clipped twice; a one-off clip adds none.
    expect(hubs.keys, unorderedEquals(['repo:me/app', 'repo:x/lib']));
    expect(hubs['repo:me/app']!.count, 2);
    expect(hubs['repo:me/app']!.kind, GraphNodeKind.work);
    expect(
      graph.edges.where((e) => e.to == 'repo:me/app').map((e) => e.from),
      unorderedEquals(['project.typ', 'clip1.typ']),
    );
  });
}
