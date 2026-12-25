import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/ai/ai_settings.dart';
import 'package:anthorum_core/storage.dart';

class _MemStorage extends Fake implements VaultStorage {
  final files = <String, String>{};

  @override
  Future<bool> exists(String path) async => files.containsKey(path);

  @override
  Future<bool> existsNow(String path) async => files.containsKey(path);

  @override
  Future<String> readText(String path) async => files[path]!;

  @override
  Future<Uint8List> readBytesNow(String path) async =>
      Uint8List.fromList(utf8.encode(files[path]!));

  @override
  Future<void> createDirectory(String path) async {}

  @override
  Future<void> writeText(String path, String value) async =>
      files[path] = value;
}

const binding = SlmBinding(
  connection: 'studio-ner',
  model: 'gliner-person',
  kept: true,
  checked: '2026-12-03',
);

Map<String, dynamic> enrichJson(Map<String, Object?> json) =>
    (json['tasks'] as Map<String, dynamic>)['enrich'] as Map<String, dynamic>;

void main() {
  test('default has no SLM bindings in JSON', () {
    const settings = AiSettings();
    expect(settings.slm, isEmpty);
    expect(enrichJson(settings.toJson()).containsKey('slm'), isFalse);
  });

  test('adds and removes a class binding in a copy', () {
    const initial = AiSettings();
    final changed = initial.withSlm('person', binding);
    expect(changed.slm['person']?.connection, 'studio-ner');
    expect(enrichJson(changed.toJson())['slm']['person'], {
      'connection': 'studio-ner',
      'model': 'gliner-person',
      'kept': true,
      'checked': '2026-12-03',
    });

    final partial = initial.withSlm(
      'place',
      const SlmBinding(connection: 'studio-ner'),
    );
    expect(enrichJson(partial.toJson())['slm']['place'], {
      'connection': 'studio-ner',
    });
    final removed = changed.withoutSlm('person');
    expect(removed.slm, isEmpty);
    expect(enrichJson(removed.toJson()).containsKey('slm'), isFalse);
  });

  test('loads bindings and ignores entries without a connection', () {
    final settings = AiSettings.fromJson({
      'tasks': {
        'enrich': {
          'slm': {
            'person': {
              'connection': 'studio-ner',
              'model': 'gliner-person',
              'kept': true,
              'checked': '2026-12-03',
            },
            'place': {'model': 'missing-connection'},
          },
        },
      },
    });
    expect(settings.slm.keys, ['person']);
    expect(settings.slm['person']?.checked, '2026-12-03');
  });

  test(
    'write/read round-trip and preserve enrich and class-entry extras',
    () async {
      final storage = _MemStorage();
      storage.files[aiSettingsPath] = jsonEncode({
        'schema': 1,
        'tasks': {
          'enrich': {
            'connection': 'old-connection',
            'model': 'old-model',
            'fallback_connection': 'fallback',
            'priority': ['priority-id'],
            'slm': {
              'person': {'connection': 'studio-ner', 'note': 'x'},
            },
          },
        },
      });

      await writeAiSettings(storage, const AiSettings(slm: {}));
      final stored = jsonDecode(storage.files[aiSettingsPath]!) as Map;
      final enrich = (stored['tasks'] as Map)['enrich'] as Map;
      // A task with no connection in the settings clears connection, model and
      // fallback (that is how Auto is saved); priority and slm are kept.
      expect(enrich.containsKey('connection'), isFalse);
      expect(enrich.containsKey('fallback_connection'), isFalse);
      expect(enrich['priority'], ['priority-id']);
      expect((enrich['slm'] as Map)['person']['note'], 'x');
      expect(
        (await readAiSettings(storage)).slm['person']?.connection,
        'studio-ner',
      );
    },
  );

  test('removeConnection drops every binding using that connection', () {
    const settings = AiSettings(
      slm: {
        'person': SlmBinding(connection: 'studio-ner'),
        'place': SlmBinding(connection: 'other'),
        'topic': SlmBinding(connection: 'studio-ner'),
      },
    );
    expect(settings.removeConnection('studio-ner').slm.keys, ['place']);
  });

  test(
    'empty settings keep existing file bindings until explicitly removed',
    () async {
      final storage = _MemStorage();
      storage.files[aiSettingsPath] = jsonEncode({
        'tasks': {
          'enrich': {
            'slm': {
              'person': {'connection': 'studio-ner'},
            },
          },
        },
      });
      await writeAiSettings(storage, const AiSettings());
      var enrich = enrichJson(
        jsonDecode(storage.files[aiSettingsPath]!) as Map<String, Object?>,
      );
      expect(enrich['slm']['person']['connection'], 'studio-ner');

      await writeAiSettings(storage, const AiSettings().withoutSlm('person'));
      enrich = enrichJson(
        jsonDecode(storage.files[aiSettingsPath]!) as Map<String, Object?>,
      );
      expect(enrich.containsKey('slm'), isFalse);
    },
  );
}
