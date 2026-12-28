import 'dart:convert';

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/ai/ai_settings.dart';
import 'package:anthorum_core/anthorum_core.dart';


class _MemoryStorage extends Fake implements VaultStorage {
  @override
  Object get syncIdentity => this;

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

void main() {
  test('a save records the writing device and time (W66.D1)', () async {
    final storage = _MemoryStorage();
    await writeAiSettings(storage, const AiSettings(), device: 'pixel-test');
    final data = jsonDecode(await storage.readText(aiSettingsPath)) as Map;
    final by = data['_written_by'] as Map? ?? <String, dynamic>{};
    expect(by['device'], 'pixel-test');
    expect(DateTime.tryParse(by['at'] as String), isNotNull);
  });

  test('reads writer values and returns null when absent', () async {
    final storage = _MemoryStorage();
    storage.files[aiSettingsPath] = jsonEncode({
      '_written_by': {'device': 'pixel-test', 'at': '2026-12-05T13:14:00Z'},
    });
    final writer = await readAiSettingsWriter(storage);
    expect(writer?.device, 'pixel-test');
    expect(writer?.at, DateTime.utc(2026, 12, 5, 13, 14));

    storage.files[aiSettingsPath] = '{}';
    expect(await readAiSettingsWriter(storage), isNull);
  });
}
