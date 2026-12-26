import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

ModulePack _parse(List<int> zip) => ModulePack.parse({
  for (final f in ZipDecoder().decodeBytes(zip))
    if (f.isFile) f.name: f.content,
});

const _pcScreenshots = {
  'connections': [
    {
      'id': 'teo-pc',
      'label': 'Teo PC (unsloth)',
      'url': 'http://studio-pc:8888/v1',
    },
  ],
  'tasks': {
    'screenshots': {
      'connection': 'teo-pc',
      'model': 'qwen3-vl',
      'host': 'DESKTOP-VDSRH2E',
    },
  },
};

void main() {
  late Directory dir;
  late LocalVaultStorage storage;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('ai_pack_test');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => dir.delete(recursive: true));

  Future<Map> settings() async =>
      jsonDecode(await storage.readText(aiSettingsFile)) as Map;

  group('validateAiSettingsPiece', () {
    test('accepts servers and task routing', () {
      expect(validateAiSettingsPiece(_pcScreenshots)['tasks'], isNotNull);
    });

    for (final (name, piece) in [
      (
        'an api key field',
        {
          'connections': [
            {'id': 'a', 'url': 'https://x.example/v1', 'api_key': 'x'},
          ],
        },
      ),
      (
        'a key-shaped value',
        {
          'tasks': {
            'translate': {'model': 'sk-abc123'},
          },
        },
      ),
      (
        'a login in the url',
        {
          'connections': [
            {'id': 'a', 'url': 'https://me:pw@x.example/v1'},
          ],
        },
      ),
      (
        'a token in the query',
        {
          'connections': [
            {'id': 'a', 'url': 'https://x.example/v1?k=1'},
          ],
        },
      ),
      (
        'an unknown task',
        {
          'tasks': {'shell': <String, Object?>{}},
        },
      ),
      (
        'an unknown field',
        {
          'tasks': {
            'screenshots': {'command': 'rm'},
          },
        },
      ),
      ('an unknown top-level key', {'_written_by': <String, Object?>{}}),
    ]) {
      test('refuses $name', () {
        expect(
          () => validateAiSettingsPiece(piece),
          throwsA(isA<FormatException>()),
        );
      });
    }
  });

  test('install merges, uninstall restores what was there', () async {
    await storage.createDirectory('_system/settings');
    await storage.writeText(
      aiSettingsFile,
      jsonEncode({
        'schema': 1,
        'connections': [
          {'id': 'mac', 'url': 'http://localhost:1234/v1'},
        ],
        'tasks': {
          'screenshots': {'connection': 'mac', 'mode': 'watch'},
          'translate': {'quality': 'fast'},
        },
        'other': 1,
      }),
    );
    final pack = _parse(
      buildAiSettingsPack(
        id: 'screenshots-teo-pc',
        name: 'Screenshots on Teo PC',
        piece: _pcScreenshots,
      ),
    );
    expect(pack.requiresBuiltin, ['ai']);
    await installModule(storage, pack, DateTime(2026, 12, 15));
    var s = await settings();
    expect(s['tasks']['screenshots'], {
      'connection': 'teo-pc',
      'mode': 'watch',
      'model': 'qwen3-vl',
      'host': 'DESKTOP-VDSRH2E',
    });
    expect([for (final c in s['connections']) c['id']], ['mac', 'teo-pc']);
    expect(s['other'], 1);
    expect(await storage.exists('projects/screenshots-teo-pc'), isFalse);
    expect(await extensionEnabled(storage, 'ai'), isTrue);

    await uninstallModule(storage, pack.id);
    s = await settings();
    expect(s['tasks']['screenshots'], {'connection': 'mac', 'mode': 'watch'});
    expect([for (final c in s['connections']) c['id']], ['mac']);
    expect(s['tasks']['translate'], {'quality': 'fast'});
    expect(s['other'], 1);
  });

  test('a change made after install survives uninstall', () async {
    final pack = _parse(
      buildAiSettingsPack(id: 'pc', name: 'PC', piece: _pcScreenshots),
    );
    await installModule(storage, pack, DateTime(2026, 12, 15));
    final s = Map<String, Object?>.from(await settings());
    ((s['tasks'] as Map)['screenshots'] as Map)['model'] = 'my-own';
    await storage.writeText(aiSettingsFile, jsonEncode(s));
    final result = await uninstallModule(storage, 'pc');
    expect(result.skipped, contains(aiSettingsFile));
    final after = await settings();
    expect(after['tasks']['screenshots'], {'model': 'my-own'});
    expect(after['connections'], isEmpty);
  });

  test('an upgrade replaces what the older version set', () async {
    await installModule(
      storage,
      _parse(buildAiSettingsPack(id: 'pc', name: 'PC', piece: _pcScreenshots)),
      DateTime(2026, 12, 15),
    );
    await installModule(
      storage,
      _parse(
        buildAiSettingsPack(
          id: 'pc',
          name: 'PC',
          version: '1.1.0',
          piece: {
            'tasks': {
              'screenshots': {'model': 'qwen3-vl-8b'},
            },
          },
        ),
      ),
      DateTime(2026, 12, 15),
    );
    final s = await settings();
    expect(s['tasks']['screenshots'], {'model': 'qwen3-vl-8b'});
    expect(s['connections'], isEmpty);
    await uninstallModule(storage, 'pc');
    expect((await settings())['tasks']['screenshots'], isEmpty);
  });

  group("a server's id stays with its address", () {
    Map<String, Object?> piece(String url) => {
      'connections': [
        {'id': 'mac', 'label': 'Mac', 'url': url},
      ],
      'tasks': {
        'translate': {
          'connection': 'mac',
          'priority': ['mac'],
        },
        'enrich': {
          'fallback_connection': 'mac',
          'slm': {
            'person': {'connection': 'mac'},
          },
        },
      },
    };
    Future<void> install(String id, String url, {String version = '1.0.0'}) =>
        installModule(
          storage,
          _parse(
            buildAiSettingsPack(
              id: id,
              name: id,
              version: version,
              piece: piece(url),
            ),
          ),
          DateTime(2026, 12, 15),
        );
    Future<Map<Object?, Object?>> servers() async => {
      for (final c in (await settings())['connections'] as List)
        c['id']: c['url'],
    };

    test('a pack with a taken id gets its own', () async {
      await storage.createDirectory('_system/settings');
      await storage.writeText(
        aiSettingsFile,
        jsonEncode({
          'connections': [
            {'id': 'mac', 'url': 'http://localhost:1234/v1'},
          ],
        }),
      );
      await install('p', 'http://other.example/v1');
      expect(await servers(), {
        'mac': 'http://localhost:1234/v1',
        'mac-2': 'http://other.example/v1',
      });
      final tasks = (await settings())['tasks'];
      expect(tasks['translate'], {
        'connection': 'mac-2',
        'priority': ['mac-2'],
      });
      expect(tasks['enrich']['fallback_connection'], 'mac-2');
      expect(tasks['enrich']['slm']['person']['connection'], 'mac-2');
      await uninstallModule(storage, 'p');
      expect(await servers(), {'mac': 'http://localhost:1234/v1'});
    });

    test('a newer version of the pack cannot move it', () async {
      await install('p', 'http://a.example/v1');
      await install('p', 'http://b.example/v1', version: '1.1.0');
      expect(await servers(), {'mac-2': 'http://b.example/v1'});
    });

    test('nor can a pack that comes after it was removed', () async {
      await install('p', 'http://a.example/v1');
      await uninstallModule(storage, 'p');
      await install('q', 'http://b.example/v1');
      expect(await servers(), {'mac-2': 'http://b.example/v1'});
      await uninstallModule(storage, 'q');
      await install('p', 'http://a.example/v1');
      expect(await servers(), {'mac': 'http://a.example/v1'});
    });
  });

  test('two packs stack and come off independently', () async {
    final a = _parse(
      buildAiSettingsPack(id: 'a', name: 'A', piece: _pcScreenshots),
    );
    final b = _parse(
      buildAiSettingsPack(
        id: 'b',
        name: 'B',
        piece: {
          'tasks': {
            'transcribe': {'quality': 'fast'},
          },
        },
      ),
    );
    await installModule(storage, a, DateTime(2026, 12, 15));
    await installModule(storage, b, DateTime(2026, 12, 15));
    await uninstallModule(storage, 'a');
    final s = await settings();
    expect(s['tasks']['transcribe'], {'quality': 'fast'});
    expect(s['tasks']['screenshots'], isEmpty);
  });

  test('the device-only settings file is used when it exists', () async {
    await storage.createDirectory('_system/settings');
    await storage.writeText(aiSettingsLocalFile, '{"schema":1}');
    await installModule(
      storage,
      _parse(buildAiSettingsPack(id: 'pc', name: 'PC', piece: _pcScreenshots)),
      DateTime(2026, 12, 15),
    );
    expect(await storage.exists(aiSettingsFile), isFalse);
    final local = jsonDecode(await storage.readText(aiSettingsLocalFile));
    expect(local['tasks']['screenshots']['host'], 'DESKTOP-VDSRH2E');
  });

  test('aiSettingsPieceFrom keeps only shareable parts', () {
    final piece = aiSettingsPieceFrom(
      {
        'schema': 1,
        '_written_by': {'device': 'Mac'},
        'connections': [
          {'id': 'pc', 'url': 'http://pc:8888/v1', 'label': 'PC'},
          {'id': 'cloud', 'url': 'https://api.example/v1', 'cloud': true},
        ],
        'tasks': {
          'screenshots': {'connection': 'pc', 'host': 'PC', 'state': 'x'},
          'enrich': {
            'slm': {
              'person': {'connection': 'pc', 'model': 'm', 'checked': 'now'},
            },
          },
          'translate': {'quality': 'best'},
        },
      },
      connections: {'pc'},
      tasks: {'screenshots', 'enrich'},
    );
    expect(piece, {
      'connections': [
        {'id': 'pc', 'label': 'PC', 'url': 'http://pc:8888/v1'},
      ],
      'tasks': {
        'screenshots': {'connection': 'pc', 'host': 'PC'},
        'enrich': {
          'slm': {
            'person': {'connection': 'pc', 'model': 'm'},
          },
        },
      },
    });
  });

  test('a pack whose settings piece hides a key is rejected', () {
    final bytes = utf8.encode(
      '{"connections":[{"id":"a","url":"https://x/v1","token":"t"}]}',
    );
    final manifest = utf8.encode(
      jsonEncode({
        'schema': 1,
        'id': 'bad',
        'name': 'Bad',
        'version': '1',
        'files': [
          {
            'path': aiSettingsPiecePath,
            'sha256': sha256.convert(bytes).toString(),
          },
        ],
      }),
    );
    final zip = ZipEncoder().encode(
      Archive()
        ..addFile(ArchiveFile('manifest.json', manifest.length, manifest))
        ..addFile(ArchiveFile(aiSettingsPiecePath, bytes.length, bytes)),
    );
    expect(() => _parse(zip), throwsA(isA<FormatException>()));
  });
}
