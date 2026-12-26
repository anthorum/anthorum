import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/atlas.dart';
import 'package:anthorum/atlas_views.dart';
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/anthorum_core.dart' show NoteRef, VaultIndex;

import 'dart:io';

import '../support/index_links.dart';

NoteRef _note(String path) => NoteRef(
  id: path,
  path: path,
  title: path,
  outgoingLinks: const [],
  modifiedMillis: 0,
);

VaultIndex _index() => withOutgoingLinks(_bare());

VaultIndex _bare() {
  final paths = [
    'projects/thesis/thesis/chapters/01-intro.typ',
    'projects/thesis/thesis/chapters/02-method.typ',
    'notes/papers/baddeley.typ',
    'notes/decisions/0060.typ',
    'notes/unrelated.typ',
    'ext/ux-group/notes/plan.typ',
    'daily/2026/12/2026-12-15.typ',
  ];
  return VaultIndex(
    notesByPath: {for (final p in paths) p: _note(p)},
    backlinksByTarget: const {
      // A chapter cites a paper; a decision links to a chapter.
      'notes/papers/baddeley.typ': [
        'projects/thesis/thesis/chapters/02-method.typ',
      ],
      'projects/thesis/thesis/chapters/01-intro.typ': [
        'notes/decisions/0060.typ',
      ],
      'notes/unrelated.typ': ['daily/2026/12/2026-12-15.typ'],
    },
  );
}

void main() {
  test('scopes list Documents with notes, then mounted spaces', () {
    final scopes = atlasScopes(
      _index(),
      const [
        (label: 'Dissertation', root: 'projects/thesis'),
        (label: 'Empty', root: 'projects/empty'),
      ],
      spaceNames: const {'ux-group': 'UX group project'},
    );
    expect(scopes, const [
      AtlasScope('Dissertation', 'projects/thesis/'),
      AtlasScope('UX group project', 'ext/ux-group/'),
    ]);
  });

  test('a scope keeps its notes and the notes one link away', () {
    final index = _index();
    expect(atlasScopePaths(index, 'projects/thesis/'), {
      'projects/thesis/thesis/chapters/01-intro.typ',
      'projects/thesis/thesis/chapters/02-method.typ',
      'notes/papers/baddeley.typ',
      'notes/decisions/0060.typ',
    });
    const atlas = AtlasState(scope: 'projects/thesis/');
    expect(atlas.activeFilters, 1);
    final filtered = filterIndexForAtlas(index, atlas);
    expect(filtered.notesByPath.length, 4);
    expect(
      filterIndexForAtlas(
        index,
        atlas,
        keep: 'notes/unrelated.typ',
      ).notesByPath.containsKey('notes/unrelated.typ'),
      isTrue,
    );
    expect(
      identical(filterIndexForAtlas(index, const AtlasState()), index),
      isTrue,
    );
  });

  test('a saved view keeps its scope', () async {
    final dir = await Directory.systemTemp.createTemp('atlas-scope-');
    addTearDown(() => dir.delete(recursive: true));
    final storage = LocalVaultStorage(dir);
    await writeAtlasViews(storage, const [
      AtlasView(
        name: 'Thesis',
        state: AtlasState(scope: 'projects/thesis/'),
      ),
      AtlasView(name: 'All', state: AtlasState()),
    ]);
    final views = await readAtlasViews(storage);
    expect(views.first.state.scope, 'projects/thesis/');
    expect(views.last.state.scope, '');
    expect(
      await storage.readText(atlasViewsPath),
      isNot(contains('"scope": ""')),
    );
  });
}
