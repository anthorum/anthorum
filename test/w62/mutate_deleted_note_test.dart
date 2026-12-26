import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart' show emptyDailyTemplate;

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('condition was not met in time');
    }
    await Future.delayed(const Duration(milliseconds: 5));
  }
}

const _openPath = 'notes/open.typ';
const _closedPath = 'notes/closed.typ';

Future<WorkspaceController> _openFixture(_MemoryStorage storage) async {
  final controller = WorkspaceController(
    taskScheduler: TaskScheduler(),
    inspector: _FakeInspector(),
    reconcileTasks: (_) async {},
  );
  addTearDown(controller.dispose);
  await controller.openVault(
    const VaultEntry(id: 'deleted-note', name: 'Fake', path: '/fake'),
    storage: storage,
  );
  await _waitUntil(() => controller.index != null && !controller.indexing);
  await storage.writeText(
    _openPath,
    '#show: tylog.note.with(id: "open", title: "Open")\nOpen body',
  );
  await storage.writeText(
    _closedPath,
    '#show: tylog.note.with(id: "closed", title: "Closed")\nClosed body',
  );
  await controller.refreshIndex(always: true);
  controller.replaceNote(_openPath, await storage.readText(_openPath));
  expect(controller.index!.notesByPath, contains(_openPath));
  expect(controller.index!.notesByPath, contains(_closedPath));
  expect(controller.note, isNot(_closedPath));
  storage.writes.clear();
  return controller;
}

final _deletedNote = throwsA(
  isA<NoteDeletedException>().having(
    (error) => error.toString(),
    'message',
    'this page was deleted',
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'mutating an externally deleted note removes it from the index',
    () async {
      final storage = _MemoryStorage();
      final controller = await _openFixture(storage);
      await storage.delete(_closedPath);

      await expectLater(
        controller.mutateNote(_closedPath, (source) => '$source x'),
        _deletedNote,
      );
      expect(await storage.exists(_closedPath), isFalse);
      expect(storage.writes, isNot(contains(_closedPath)));
      await _waitUntil(
        () => !controller.index!.notesByPath.containsKey(_closedPath),
      );
      expect(controller.index!.notesByPath, contains(_openPath));
    },
  );

  test('a first line on a day without a page starts its page', () async {
    final storage = _MemoryStorage();
    final controller = await _openFixture(storage);
    final day = await controller.ensureTodayNote(DateTime(2027, 3, 19));
    expect(await storage.exists(day), isFalse);

    expect(
      await controller.mutateNote(day, (source) => '$source\n- Concert\n'),
      isTrue,
    );
    final written = await storage.readText(day);
    expect(written, startsWith(emptyDailyTemplate(day)!));
    expect(written, endsWith('- Concert\n'));
    await _waitUntil(() => controller.index!.notesByPath.containsKey(day));
  });

  test('a change that finds nothing on a day without a page fails', () async {
    final storage = _MemoryStorage();
    final controller = await _openFixture(storage);
    final day = await controller.ensureTodayNote(DateTime(2027, 3, 20));

    await expectLater(
      controller.mutateNote(day, (source) => source),
      _deletedNote,
    );
    expect(await storage.exists(day), isFalse);
  });

  test('mutation queued after deletion reports the note was deleted', () async {
    final storage = _MemoryStorage();
    final controller = await _openFixture(storage);

    final deletion = controller.deleteNote(_closedPath);
    final mutation = controller.mutateNote(
      _closedPath,
      (source) => '$source x',
    );
    final exception = expectLater(mutation, _deletedNote);
    expect(await deletion, isTrue);
    await exception;
    expect(await storage.exists(_closedPath), isFalse);
    expect(storage.writes, isNot(contains(_closedPath)));
  });
}

class _FakeInspector implements TypstInspector {
  int calls = 0;

  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) async {
    calls++;
    final note = scanNote(input.path, input.source);
    return [
      TypstMetadataRecord(
        label: '<tylog-note>',
        value: {
          'schema': 1,
          'entity': 'note',
          'id': note.id,
          'title': note.title,
          'kind': note.kind,
          'date': note.date,
          'tags': note.tags,
          'aliases': note.aliases,
          'properties': note.properties,
        },
      ),
    ];
  }
}

class _MemoryStorage extends VaultStorage {
  final Map<String, Uint8List> _files = {};

  /// Paths written, so a test can assert a write did *not* happen.
  final writes = <String>[];
  final Set<String> _directories = {''};

  @override
  Future<void> createDirectory(String path) async {
    if (path.isEmpty) return;
    final parts = path.split('/');
    for (var i = 1; i <= parts.length; i++) {
      _directories.add(parts.take(i).join('/'));
    }
  }

  @override
  Future<void> delete(String path) async {
    _files.removeWhere((key, _) => key == path || key.startsWith('$path/'));
    _directories.removeWhere((key) => key == path || key.startsWith('$path/'));
  }

  @override
  Future<bool> exists(String path) async =>
      _files.containsKey(path) || _directories.contains(path);

  @override
  Future<String> hash(String path) async =>
      sha256.convert(_files[path]!).toString();

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    final prefix = path.isEmpty ? '' : '$path/';
    bool included(String candidate) {
      if (!candidate.startsWith(prefix) || candidate == path) return false;
      return recursive || !candidate.substring(prefix.length).contains('/');
    }

    return [
      for (final directory in _directories)
        if (included(directory))
          VaultStorageEntry(path: directory, isDirectory: true),
      for (final entry in _files.entries)
        if (included(entry.key))
          VaultStorageEntry(
            path: entry.key,
            isDirectory: false,
            size: entry.value.length,
            modified: DateTime.utc(2026, 7, 14),
          ),
    ];
  }

  @override
  Future<Uint8List> readBytes(String path) async => _files[path]!;

  @override
  Future<VaultStorageEntry?> stat(String path) async {
    final bytes = _files[path];
    if (bytes != null) {
      return VaultStorageEntry(
        path: path,
        isDirectory: false,
        size: bytes.length,
        modified: DateTime.utc(2026, 7, 14),
      );
    }
    return _directories.contains(path)
        ? VaultStorageEntry(path: path, isDirectory: true)
        : null;
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    writes.add(path);
    final slash = path.lastIndexOf('/');
    if (slash > 0) await createDirectory(path.substring(0, slash));
    _files[path] = Uint8List.fromList(bytes);
  }
}
