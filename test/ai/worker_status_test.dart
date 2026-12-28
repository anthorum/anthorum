import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/ai/ai_settings.dart';
import 'package:anthorum_core/anthorum_core.dart';

class _Storage extends Fake implements VaultStorage {
  @override
  Object get syncIdentity => this;

  final files = <String, String>{};

  @override
  Future<bool> existsNow(String path) async =>
      path == '_system/workers' || files.containsKey(path);

  @override
  Future<List<VaultStorageEntry>> listNow({
    String path = '',
    bool recursive = false,
  }) async => [
    for (final p in files.keys) VaultStorageEntry(path: p, isDirectory: false),
  ];

  @override
  Future<Uint8List> readBytesNow(String path) async =>
      Uint8List.fromList(utf8.encode(files[path]!));
}

String _worker(String host, DateTime seen, {List<String>? available}) {
  final studio = <String, Object>{
    'reachable': true,
    'loaded': ['a'],
  };
  if (available != null) {
    studio['available'] = available;
  }
  return jsonEncode({
    'host': host,
    'last_seen': seen.toUtc().toIso8601String(),
    'whisper_models': <String>[],
    'connections': {
      'studio': studio,
    },
  });
}

void main() {
  test('a worker file with available lists every model (W67.G-3)', () {
    final status = WorkerStatus.fromJson(
      jsonDecode(_worker('Mac', DateTime.now(), available: ['a', 'b', 'c'])),
    );
    expect(status.connections['studio']!.loaded, ['a', 'b', 'c']);
  });

  test('an old worker file without available keeps its loaded list', () {
    final status = WorkerStatus.fromJson(
      jsonDecode(_worker('Mac', DateTime.now())),
    );
    expect(status.connections['studio']!.loaded, ['a']);
  });

  test('readWorkers ignores files last seen more than 7 days ago', () async {
    final storage = _Storage();
    final now = DateTime.now();
    storage.files['_system/workers/fresh.json'] = _worker('fresh', now);
    storage.files['_system/workers/six.json'] = _worker(
      'six',
      now.subtract(const Duration(days: 6)),
    );
    storage.files['_system/workers/stale.json'] = _worker(
      'stale',
      now.subtract(const Duration(days: 8)),
    );
    final workers = await readWorkers(storage);
    expect(workers.map((w) => w.host).toList()..sort(), ['fresh', 'six']);
  });
}
