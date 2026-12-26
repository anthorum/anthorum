import 'dart:convert';
import 'dart:io';

import 'package:anthorum_ui/atlas.dart' show AtlasLens;
import 'package:anthorum/graph_export.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

void main() {
  late Directory dir;
  late LocalVaultStorage storage;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('graph_export');
    storage = LocalVaultStorage(dir);
    await storage.createDirectory('notes');
    for (final (id, kind, text) in [
      ('laser', 'equipment', 'location:: [[bench]]'),
      ('bench', 'place', ''),
      ('scope', 'equipment', 'location:: [[shelf]]'),
      ('shelf', 'place', ''),
    ]) {
      await storage.writeText(
        'notes/$id.typ',
        '#show: anthorum.note.with(\n  id: "$id",\n  title: "$id",\n'
            '  kind: "$kind",\n)\n\n$text\n',
      );
    }
  });
  tearDown(() => deleteTempDir(dir));

  test('only the claims of the notes on screen are exported', () async {
    final index = await scanVaultStorage(storage);
    const shown = NoteGraph(
      nodes: [
        GraphNode(path: 'notes/laser.typ', title: 'laser'),
        GraphNode(path: 'notes/bench.typ', title: 'bench'),
      ],
      edges: [],
    );
    for (final format in ['mermaid', 'graphml']) {
      final text = utf8.decode(
        await graphClaimsFile(storage, index, shown, format),
      );
      expect(text, allOf(contains('laser'), contains('bench')), reason: format);
      expect(text, isNot(contains('scope')), reason: format);
    }
  });

  test('the SVG holds the placed nodes and dashes a suggestion', () {
    final svg = graphSvg(
      const NoteGraph(
        nodes: [
          GraphNode(path: 'a', title: 'Placed A'),
          GraphNode(path: 'b', title: 'Placed B'),
          GraphNode(path: 'c', title: 'Nowhere'),
        ],
        edges: [
          GraphEdge(from: 'a', to: 'b', status: KnowledgeStatus.proposed),
        ],
      ),
      const {'a': Offset.zero, 'b': Offset(50, 50)},
      lens: AtlasLens.kind,
    );
    expect(svg, allOf(contains('Placed A'), contains('Placed B')));
    expect(svg, isNot(contains('Nowhere')));
    expect(svg, contains('dasharray'));
  });
}
