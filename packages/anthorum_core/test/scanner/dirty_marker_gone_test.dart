import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/maintenance.dart';
import 'package:anthorum_core/storage.dart';

const _ghostMarker = '$indexDirtyPath/1-1.json';
const _notePath = 'notes/a.typ';

class _MarkerStorage extends LocalVaultStorage {
  _MarkerStorage(super.root);

  bool listGhostMarker = false;
  String? failReadPath;
  bool failGoneMarkerDelete = false;
  int markerReads = 0;
  int markerDeletes = 0;

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    final entries = await super.list(path: path, recursive: recursive);
    if (listGhostMarker &&
        recursive &&
        !entries.any((e) => e.path == _ghostMarker)) {
      entries.add(
        const VaultStorageEntry(path: _ghostMarker, isDirectory: false),
      );
    }
    return entries;
  }

  @override
  Future<String> readText(String path) {
    if (path.startsWith('$indexDirtyPath/')) {
      markerReads++;
      if (path == failReadPath) {
        throw FileSystemException('marker read failed', path);
      }
    }
    return super.readText(path);
  }

  @override
  Future<void> delete(String path) async {
    if (path.startsWith('$indexDirtyPath/')) {
      markerDeletes++;
      if (failGoneMarkerDelete) {
        failGoneMarkerDelete = false;
        await super.delete(path); // Simulate another scan removing it first.
        throw FileSystemException('marker disappeared before delete', path);
      }
    }
    return super.delete(path);
  }
}

Future<Directory> _root() =>
    Directory.systemTemp.createTemp('dirty-marker-gone-');

Future<void> _buildInitialIndex(_MarkerStorage storage) async {
  await storage.writeText(_notePath, '= Old\n');
  await VaultMaintenance(
    storage,
    publishDonor: false,
  ).run(validate: false, buildSearch: false, sweep: false).toList();
}

void main() {
  test('a stop in the middle of a write does not stop later scans', () async {
    final root = await _root();
    addTearDown(() => root.delete(recursive: true));
    final storage = _MarkerStorage(root);
    await _buildInitialIndex(storage);
    final folder = Directory('${root.path}/$indexDirtyPath')
      ..createSync(recursive: true);
    // Its temporary file, and a marker whose text never reached the disk.
    File(
      '${folder.path}/.tylog-1798131071244733128621.tmp',
    ).writeAsStringSync('');
    File('${folder.path}/1-2.json').writeAsStringSync('');
    // Same size and time as before: only a forced read sees the new text.
    final note = File('${root.path}/$_notePath');
    final stamp = note.lastModifiedSync();
    note
      ..writeAsStringSync('= New\n')
      ..setLastModifiedSync(stamp);
    final maintenance = VaultMaintenance(storage, publishDonor: false);
    await maintenance
        .run(validate: false, buildSearch: false, sweep: false)
        .toList();
    expect(
      maintenance.lastBuiltIndex!.notesByPath[_notePath]!.contentHash,
      await storage.hash(_notePath),
    );
    expect(File('${folder.path}/1-2.json').existsSync(), isFalse);
  });

  test(
    'a listed marker that is gone is skipped and changed note is indexed',
    () async {
      final root = await _root();
      addTearDown(() => root.delete(recursive: true));
      final storage = _MarkerStorage(root);
      await _buildInitialIndex(storage);
      await storage.writeText(_notePath, '= New content\n');
      for (final entry in await storage.list(recursive: true)) {
        if (entry.path.startsWith('$indexDirtyPath/')) {
          await storage.delete(entry.path);
        }
      }
      storage.listGhostMarker = true;

      final events = await VaultMaintenance(
        storage,
        publishDonor: false,
      ).run(validate: false, buildSearch: false, sweep: false).toList();
      final index = events.whereType<MaintenanceIndexed>().single.index;
      expect(
        index.notesByPath[_notePath]!.contentHash,
        await storage.hash(_notePath),
      );
    },
  );

  test('a readable dirty marker still causes its note to be re-read', () async {
    final root = await _root();
    addTearDown(() => root.delete(recursive: true));
    final storage = _MarkerStorage(root);
    await _buildInitialIndex(storage);
    await storage.writeText(_notePath, '= New content\n');
    final marker = (await storage.list(
      recursive: true,
    )).singleWhere((entry) => entry.path.startsWith('$indexDirtyPath/'));

    final events = await VaultMaintenance(
      storage,
      publishDonor: false,
    ).run(validate: false, buildSearch: false, sweep: false).toList();
    expect(
      events
          .whereType<MaintenanceIndexed>()
          .single
          .index
          .notesByPath[_notePath]!
          .contentHash,
      await storage.hash(_notePath),
    );
    expect(await storage.exists(marker.path), isFalse);
  });

  test('a marker read failure is not treated as a gone marker', () async {
    final root = await _root();
    addTearDown(() => root.delete(recursive: true));
    final storage = _MarkerStorage(root);
    await _buildInitialIndex(storage);
    await storage.writeText(_notePath, '= New content\n');
    final marker = (await storage.list(
      recursive: true,
    )).singleWhere((entry) => entry.path.startsWith('$indexDirtyPath/'));
    storage.failReadPath = marker.path;

    await expectLater(
      VaultMaintenance(
        storage,
        publishDonor: false,
      ).run(validate: false, buildSearch: false, sweep: false).toList(),
      throwsA(isA<FileSystemException>()),
    );
    expect(await storage.exists(marker.path), isTrue);
  });

  test(
    'a committed marker gone before deletion does not fail the scan',
    () async {
      final root = await _root();
      addTearDown(() => root.delete(recursive: true));
      final storage = _MarkerStorage(root);
      await _buildInitialIndex(storage);
      await storage.writeText(_notePath, '= New content\n');
      storage.failGoneMarkerDelete = true;

      final events = await VaultMaintenance(
        storage,
        publishDonor: false,
      ).run(validate: false, buildSearch: false, sweep: false).toList();
      expect(
        events
            .whereType<MaintenanceIndexed>()
            .single
            .index
            .notesByPath[_notePath]!
            .contentHash,
        await storage.hash(_notePath),
      );
    },
  );
}
