import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/atlas.dart';
import 'package:anthorum/atlas_views.dart';
import 'package:anthorum_core/anthorum_core.dart';

class _Storage extends Fake implements VaultStorage {
  @override
  Object get syncIdentity => this;

  final files = <String, String>{};

  @override
  Future<bool> exists(String path) async => files.containsKey(path);
  @override
  Future<String> readText(String path) async => files[path]!;
  @override
  Future<void> createDirectory(String path) async {}
  @override
  Future<void> writeText(String path, String value) async =>
      files[path] = value;
}

ProposedEntity _proposal(String key, {Set<String> notes = const {'a.typ'}}) =>
    ProposedEntity(
      key: key,
      name: key.toUpperCase(),
      type: 'person',
      typeVotes: const {'person': 1},
      notes: notes,
      sources: const {'daily'},
      days: const {},
      surfaces: [key],
      score: 1,
    );

final _index = VaultIndex(
  notesByPath: {
    'a.typ': NoteRef(
      id: 'a',
      path: 'a.typ',
      title: 'A',
      outgoingLinks: const [],
    ),
    'b.typ': NoteRef(
      id: 'b',
      path: 'b.typ',
      title: 'B',
      outgoingLinks: const [],
    ),
  },
  backlinksByTarget: const {},
);

void main() {
  test('proposals become ghosts with edges only to notes in the graph', () {
    final graph = buildAtlasMap(
      const AtlasState(map: 'allFiles'),
      _index,
      proposed: [
        _proposal('alice', notes: {'a.typ', 'missing.typ'}),
        _proposal('bob', notes: {'b.typ'}),
      ],
    );
    final ghosts = graph.nodes.where((node) => node.noteKind == 'proposed');
    expect(ghosts.map((node) => node.path).toSet(), {
      'proposed:alice',
      'proposed:bob',
    });
    expect(ghosts.map((node) => node.title).toSet(), {'ALICE?', 'BOB?'});
    final edges = graph.edges.where(
      (edge) => edge.status == KnowledgeStatus.proposed,
    );
    expect(edges.map((edge) => (edge.from, edge.to)).toSet(), {
      ('proposed:alice', 'a.typ'),
      ('proposed:bob', 'b.typ'),
    });
  });

  test('hidden suggestions and hidden proposed kind omit ghosts', () {
    for (final state in [
      const AtlasState(map: 'allFiles', showSuggestions: false),
      const AtlasState(map: 'allFiles', hiddenKinds: {'proposed'}),
    ]) {
      final graph = buildAtlasMap(
        state,
        _index,
        proposed: [_proposal('alice')],
      );
      expect(graph.nodes.where((node) => node.noteKind == 'proposed'), isEmpty);
      expect(
        graph.edges.where((edge) => edge.status == KnowledgeStatus.proposed),
        isEmpty,
      );
    }
  });

  test('weekly ranking caps ghosts at ten; all proposals removes the cap', () {
    final proposals = [
      for (var i = 11; i >= 0; i--)
        _proposal('p${i.toString().padLeft(2, '0')}'),
    ];
    final weekly = buildAtlasMap(
      const AtlasState(map: 'allFiles'),
      _index,
      proposed: proposals,
    );
    final all = buildAtlasMap(
      const AtlasState(map: 'allFiles', allProposals: true),
      _index,
      proposed: proposals,
    );
    expect(
      weekly.nodes
          .where((node) => node.noteKind == 'proposed')
          .map((node) => node.path)
          .toSet(),
      {
        for (var i = 0; i < 10; i++)
          'proposed:p${i.toString().padLeft(2, '0')}',
      },
    );
    expect(
      all.nodes.where((node) => node.noteKind == 'proposed'),
      hasLength(12),
    );
  });

  test(
    'all proposals state copies, changes the graph key, and survives saved views',
    () async {
      const state = AtlasState();
      final changed = state.copyWith(allProposals: true);
      expect(state.allProposals, isFalse);
      expect(changed.copyWith().allProposals, isTrue);
      expect(changed.graphKey, isNot(state.graphKey));
      final storage = _Storage();
      await writeAtlasViews(storage, [AtlasView(name: 'All', state: changed)]);
      final json = jsonDecode(storage.files[atlasViewsPath]!) as Map;
      expect((json['views'] as List).single['all_proposals'], isTrue);
      expect((await readAtlasViews(storage)).single.state.allProposals, isTrue);
      storage.files[atlasViewsPath] = '{"schema":1,"views":[{"name":"Old"}]}';
      expect(
        (await readAtlasViews(storage)).single.state.allProposals,
        isFalse,
      );
    },
  );
}
