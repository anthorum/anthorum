import 'dart:convert';
import 'dart:io';

import 'package:anthorum/ai/ai_settings.dart';
import 'package:anthorum/ai/api_keys.dart';
import 'package:anthorum_ui/atlas.dart';
import 'package:anthorum/atlas_views.dart';
import 'package:anthorum/favorites.dart';
import 'package:anthorum_ui/kind_registry.dart';
import 'package:anthorum/saved_searches.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show AgentWrites, UnreadableSettings, agentWritesPath, writeAgentWrites;
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

/// A settings file that can't be read is never saved over (AUD.4): each
/// reader gets a broken file, then a save, and the bytes must survive.
void main() {
  late Directory dir;
  late LocalVaultStorage storage;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('settings_file');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => deleteTempDir(dir));

  final savers = <String, Future<void> Function()>{
    aiSettingsPath: () => writeAiSettings(
      storage,
      const AiSettings(
        connections: [AiConnection(id: 'new', url: 'http://new/v1')],
      ),
    ),
    atlasViewsPath: () => writeAtlasViews(storage, const [
      AtlasView(name: 'New', state: AtlasState()),
    ]),
    '_system/saved-searches.json': () => SavedSearchStore(
      storage,
    ).save(const [SavedSearch(name: 'New', query: 'new')]),
    kindsSyncPath: () =>
        writeKindRegistryEntry(storage, 'plant', icon: 'star', label: 'Plant'),
    agentWritesPath: () =>
        writeAgentWrites(storage, const AgentWrites(propose: true)),
    '_system/favorites.json': () =>
        setStoredFavorite(FavoritesStore(storage), 'new', true),
  };
  // These files have no schema number.
  const noSchema = {aiSettingsPath, kindsSyncPath, agentWritesPath};

  Future<void> put(String path, String text) async {
    await storage.createDirectory(path.substring(0, path.lastIndexOf('/')));
    await storage.writeText(path, text);
  }

  for (final MapEntry(key: path, value: save) in savers.entries) {
    for (final (what, text) in [
      ('broken', '{"schema":1,"connections":[{"id":"mine"'),
      ('not a map', '["mine"]'),
      if (!noSchema.contains(path)) ('newer', '{"schema":2,"mine":true}'),
    ]) {
      test('$path stays as it is when $what', () async {
        await put(path, text);
        Object? refused;
        try {
          await save();
        } catch (error) {
          refused = error;
        }
        expect(await storage.readText(path), text);
        expect(refused, isNotNull, reason: 'the person must be told');
      });
    }
  }

  test('Start again keeps the damaged file and the next save works', () async {
    await put(atlasViewsPath, '{"mine"');
    try {
      await readAtlasViews(storage);
      fail('should throw');
    } on UnreadableSettings catch (damaged) {
      expect(await storage.readText(await damaged.startAgain()), '{"mine"');
    }
    await savers[atlasViewsPath]!();
    expect((await readAtlasViews(storage)).single.name, 'New');
  });

  test('one odd small-model entry does not empty the AI settings', () async {
    await put(
      aiSettingsPath,
      jsonEncode({
        'connections': [
          {'id': 'mine', 'label': 'Mine', 'url': 'http://mine/v1'},
        ],
        'tasks': {
          'enrich': {
            'slm': {
              'person': {'connection': 'mine', 'model': 7, 'kept': 'yes'},
            },
          },
        },
      }),
    );
    final settings = await readAiSettings(storage);
    expect(settings.connections.single.id, 'mine');
    expect(settings.slm['person']?.connection, 'mine');
  });

  test('an unreadable keys.json is put aside, never lost', () async {
    final file = File('${dir.path}/keys.json');
    for (final text in ['{"old":"sk-1"', '{"older":"sk-0"']) {
      await file.writeAsString(text);
      await mirrorWorkerKey('new', 'sk-2', supportDir: dir.path);
      expect(jsonDecode(await file.readAsString()), {'new': 'sk-2'});
    }
    final kept = [
      for (final f in dir.listSync().whereType<File>())
        if (f.path.contains('.corrupt')) f.readAsStringSync(),
    ];
    expect(kept, unorderedEquals(['{"old":"sk-1"', '{"older":"sk-0"']));
  });
}
