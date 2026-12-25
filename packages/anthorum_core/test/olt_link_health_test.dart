import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:anthorum_core/scanner.dart';
import 'package:anthorum_core/storage.dart';

class _MemoryStorage extends VaultStorage {
  final Map<String, Uint8List> files = {};

  @override
  Future<bool> exists(String path) async => files.containsKey(path);

  @override
  Future<void> createDirectory(String path) async {}

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async => [
    for (final entry in files.entries)
      if (path.isEmpty || entry.key.startsWith('$path/'))
        VaultStorageEntry(
          path: entry.key,
          isDirectory: false,
          size: entry.value.length,
        ),
  ];

  @override
  Future<VaultStorageEntry?> stat(String path) async {
    final bytes = files[path];
    return bytes == null
        ? null
        : VaultStorageEntry(path: path, isDirectory: false, size: bytes.length);
  }

  @override
  Future<Uint8List> readBytes(String path) async => files[path]!;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    files[path] = Uint8List.fromList(bytes);
  }

  @override
  Future<void> delete(String path) async {
    files.remove(path);
  }

  @override
  Future<String> hash(String path) async => base64Encode(files[path]!);
}

String _note(String id, String body) =>
    '#show: tylog.note.with(id: "$id", title: "$id", kind: "note")\n$body\n';

void main() {
  late _MemoryStorage storage;

  setUp(() => storage = _MemoryStorage());

  test(
    'OpenLabTwin links stay outgoing but are not vault health problems',
    () async {
      await storage.writeText(
        'notes/source.typ',
        _note(
          'source',
          'See [[olt-place-7|Main lab]] and [[olt-activity-3|Workshop]]. '
              'Also [[Missing Page]].',
        ),
      );

      final index = await scanVaultStorage(storage);
      final source = index.notes.singleWhere((note) => note.id == 'source');

      expect(
        index.problems.where(
          (problem) =>
              problem.message.contains('olt-place-7') ||
              problem.message.contains('olt-activity-3'),
        ),
        isEmpty,
      );
      expect(
        source.outgoingLinks,
        containsAll(['olt-place-7', 'olt-activity-3']),
      );

      final missing = index.problems
          .where((problem) => problem.code == 'broken-link')
          .where((problem) => problem.message.endsWith('Missing Page'));
      expect(missing, hasLength(1));
    },
  );

  test('a real olt note still resolves and receives a backlink', () async {
    await storage.writeText(
      'notes/olt-notes.typ',
      _note('olt-notes', 'Target.'),
    );
    await storage.writeText(
      'notes/source.typ',
      _note('source', 'See [[olt-notes]].'),
    );

    final index = await scanVaultStorage(storage);

    expect(
      index.backlinksByTarget['notes/olt-notes.typ'],
      contains('notes/source.typ'),
    );
    expect(
      index.problems.where((problem) => problem.message.contains('olt-notes')),
      isEmpty,
    );
  });

  test('olt without a dash remains a broken link', () async {
    await storage.writeText(
      'notes/source.typ',
      _note('source', 'See [[olt]].'),
    );

    final index = await scanVaultStorage(storage);
    final broken = index.problems.where(
      (problem) =>
          problem.code == 'broken-link' && problem.message.endsWith('olt'),
    );

    expect(broken, hasLength(1));
  });
}
