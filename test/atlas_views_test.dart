import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart' show UnreadableSettings;
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/atlas.dart';
import 'package:anthorum/atlas_views.dart';
import 'package:anthorum_core/graph.dart';
import 'package:anthorum_core/storage.dart';

void main() {
  late Directory root;
  late LocalVaultStorage storage;
  late File file;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('atlas-views-');
    addTearDown(() => root.delete(recursive: true));
    storage = LocalVaultStorage(root);
    file = File('${root.path}/$atlasViewsPath');
  });

  Future<void> put(String text) async {
    await file.parent.create(recursive: true);
    await file.writeAsString(text);
  }

  const detailed = AtlasView(
    name: 'Research',
    state: AtlasState(
      map: 'allFiles',
      lens: AtlasLens.kind,
      hiddenOrigins: {NoteOrigin.imported},
      hiddenKinds: {'article'},
      hiddenEdges: {GraphEdgeKind.cooccurs},
      showSuggestions: false,
      unlinkedOnly: true,
    ),
    focusId: 'n1',
  );
  const simple = AtlasView(name: 'Local', state: AtlasState());

  test(
    'a missing file reads as empty, a damaged or newer one is told',
    () async {
      expect(await readAtlasViews(storage), isEmpty);
      for (final text in ['not JSON', '{"schema":2,"views":[]}']) {
        await put(text);
        await expectLater(
          readAtlasViews(storage),
          throwsA(isA<UnreadableSettings>()),
        );
      }
      await put('{"schema":1}');
      expect(await readAtlasViews(storage), isEmpty);
    },
  );

  test('round trip preserves fields and view order', () async {
    await writeAtlasViews(storage, [detailed, simple]);
    final views = await readAtlasViews(storage);
    expect(views.map((v) => v.name), ['Research', 'Local']);
    final view = views.first;
    expect(view.state.map, 'allFiles');
    expect(view.state.lens, AtlasLens.kind);
    expect(view.state.hiddenOrigins, {NoteOrigin.imported});
    expect(view.state.hiddenKinds, {'article'});
    expect(view.state.hiddenEdges, {GraphEdgeKind.cooccurs});
    expect(view.state.showSuggestions, isFalse);
    expect(view.state.unlinkedOnly, isTrue);
    expect(view.focusId, 'n1');
    expect(views.last.focusId, isNull);
  });

  test(
    'writes schema, sorted lists, optional focus and formatted JSON',
    () async {
      const sorted = AtlasView(
        name: 'Sorted',
        state: AtlasState(
          hiddenOrigins: {NoteOrigin.typed, NoteOrigin.imported},
          hiddenKinds: {'zeta', 'article'},
          hiddenEdges: {GraphEdgeKind.tag, GraphEdgeKind.link},
        ),
      );
      await writeAtlasViews(storage, [detailed, sorted]);
      final text = await file.readAsString();
      expect(text, endsWith('\n'));
      expect(text, isNot(endsWith('\n\n')));
      final expected = {
        'schema': 1,
        'views': [
          {
            'name': 'Research',
            'map': 'allFiles',
            'lens': 'kind',
            'hidden_origins': ['imported'],
            'hidden_kinds': ['article'],
            'hidden_edges': ['cooccurs'],
            'show_suggestions': false,
            'all_proposals': false,
            'unlinked_only': true,
            'focus': 'n1',
          },
          {
            'name': 'Sorted',
            'map': 'local',
            'lens': 'topic',
            'hidden_origins': ['imported', 'typed'],
            'hidden_kinds': ['article', 'zeta'],
            'hidden_edges': ['link', 'tag'],
            'show_suggestions': true,
            'all_proposals': false,
            'unlinked_only': false,
          },
        ],
      };
      expect(jsonDecode(text), expected);
      expect(
        text,
        '${const JsonEncoder.withIndent('  ').convert(jsonDecode(text))}\n',
      );
      expect(text, isNot(contains('query')));
    },
  );

  test('preserves unknown top-level and view keys', () async {
    await put('{"schema":1,"other":1,"views":[{"name":"Work","note":"x"}]}');
    final views = await readAtlasViews(storage);
    expect(views.single.extra, {'note': 'x'});
    await writeAtlasViews(storage, views);
    final json = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    expect(json['other'], 1);
    expect((json['views'] as List).single['note'], 'x');
  });

  test('repairs unknown values and skips views without names', () async {
    await put(
      jsonEncode({
        'schema': 1,
        'views': [
          {
            'name': 'Repair',
            'map': 'nope',
            'lens': 'sepia',
            'hidden_origins': ['imported', 'unknown'],
            'hidden_kinds': ['article', 42, null],
            'hidden_edges': ['cooccurs', 'unknown'],
          },
          {'name': ''},
          {'map': 'local'},
        ],
      }),
    );
    final views = await readAtlasViews(storage);
    expect(views, hasLength(1));
    final state = views.single.state;
    expect(state.map, 'local');
    expect(state.lens, AtlasLens.topic);
    expect(state.hiddenOrigins, {NoteOrigin.imported});
    expect(state.hiddenKinds, {'article'});
    expect(state.hiddenEdges, {GraphEdgeKind.cooccurs});
  });

  test('creates the graph directory when writing', () async {
    expect(await file.parent.exists(), isFalse);
    await writeAtlasViews(storage, [simple]);
    expect(await file.exists(), isTrue);
  });

  test('case-insensitive duplicate replaces the first in place', () async {
    await writeAtlasViews(storage, [
      const AtlasView(name: 'Work', state: AtlasState()),
      simple,
      const AtlasView(
        name: 'work',
        state: AtlasState(map: 'allFiles'),
      ),
    ]);
    final views = await readAtlasViews(storage);
    expect(views.map((v) => v.name), ['work', 'Local']);
    expect(views.first.state.map, 'allFiles');
  });
}
