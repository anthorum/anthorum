import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_repo_map/src/repo_map_graph.dart';
import 'package:anthorum_core/anthorum_core.dart';

RepoMap _map({int extra = 0}) => buildRepoMap(
  {
    'app/main.dart': utf8.encode(
      "import '../ui/page.dart';\nimport '../core/model.dart';\nclass App {}\n",
    ),
    'ui/page.dart': utf8.encode(
      "import '../core/model.dart';\nclass Page {}\n",
    ),
    'core/model.dart': utf8.encode('class Model {}\n'),
    'docs/shot.png': [0, 1, 2],
    for (var i = 0; i < extra; i++) 'tools/t$i/f.py': utf8.encode('x = 1\n'),
  },
  repo: 'me/demo',
  commit: 'abc',
);

void main() {
  test('a small map draws every area under the repository hub', () {
    final graph = repoMapGraph(_map(), const {});
    final ids = {for (final n in graph.nodes) n.path};
    expect(ids, containsAll(['area:app', 'area:ui', 'area:core']));
    expect(ids, contains('repo:me/demo'));
    expect(
      graph.edges.any((e) => e.from == 'area:app' && e.to == 'area:core'),
      isTrue,
    );
    // Entry points (imported by no one) are part of the hub.
    expect(
      graph.edges.any(
        (e) =>
            e.from == 'area:app' &&
            e.to == 'repo:me/demo' &&
            e.kind == GraphEdgeKind.partOf,
      ),
      isTrue,
    );
  });

  test('many areas fold into groups that expand', () {
    final map = _map(extra: 30);
    final folded = repoMapGraph(map, const {});
    final group = folded.nodes.firstWhere((n) => n.path == 'group:tools');
    expect(group.title, contains('more'));
    expect(
      folded.nodes.where((n) => n.path.startsWith('area:tools/')).length,
      lessThan(30),
    );
    final open = repoMapGraph(map, {'group:tools'});
    expect(open.nodes.any((n) => n.path == 'group:tools'), isFalse);
    expect(
      open.nodes.where((n) => n.path.startsWith('area:tools/')).length,
      30,
    );
  });

  test('a narrow screen draws fewer folders, none is lost', () {
    final map = buildRepoMap(
      {
        for (var i = 0; i < 25; i++)
          'top$i/f.py': utf8.encode('x = 1\n' * (i + 1)),
      },
      repo: 'me/demo',
      commit: 'abc',
    );
    expect(repoMapGraph(map, const {}).nodes, hasLength(26));
    final narrow = repoMapGraph(map, const {}, narrow: true);
    expect(narrow.nodes, hasLength(10)); // 8 folders, the rest, the hub
    final rest = narrow.nodes.firstWhere((n) => n.path.startsWith('group:'));
    expect(rest.title, 'Other folders (17)');
    expect(repoMapGraph(map, {rest.path}, narrow: true).nodes, hasLength(26));
  });

  test('an expanded area shows its files; notes link in', () {
    const note = NoteRef(
      id: 'n',
      path: 'notes/n.typ',
      title: 'Design',
      outgoingLinks: [],
    );
    const project = NoteRef(
      id: 'p',
      path: 'projects/demo.typ',
      title: 'Demo',
      kind: 'project',
      outgoingLinks: [],
    );
    final graph = repoMapGraph(
      _map(),
      {'area:app'},
      notes: [project],
      namedBy: note,
      named: ['core/model.dart'],
    );
    final ids = {for (final n in graph.nodes) n.path};
    expect(ids, containsAll(['file:app/main.dart', 'file:core/model.dart']));
    expect(
      graph.edges.any(
        (e) => e.from == 'notes/n.typ' && e.to == 'file:core/model.dart',
      ),
      isTrue,
    );
    expect(
      graph.edges.any(
        (e) => e.from == 'projects/demo.typ' && e.to == 'repo:me/demo',
      ),
      isTrue,
    );
  });

  test('layers put an area above the areas it imports', () {
    final layers = repoLayers(_map());
    double top(String id) => layers.boxes.firstWhere((b) => b.id == id).rect.$2;
    expect(top('area:app'), lessThan(top('area:ui')));
    expect(top('area:ui'), lessThan(top('area:core')));
    expect(layers.width, greaterThan(0));
  });
}
