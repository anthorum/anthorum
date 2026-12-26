import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart' show recordDeletion;

import '../support/temp_dir.dart';

const _notes = 15000;

/// What one index pass may ask of the storage in a vault of 15,000 notes, once
/// everything is indexed. Counts, not times: the same on every machine. A
/// limit is what the pass needed when it was written down (25 Dec 2026): lower
/// it with the change that makes the pass cheaper, never raise it.
const _limits = {
  'nothing changed': (noteReads: 0, vaultLists: 2, stats: 1),
  'one note edited': (noteReads: 3, vaultLists: 2, stats: 1),
  'one note deleted': (noteReads: 0, vaultLists: 2, stats: 1),
  'the pass after a deletion': (noteReads: 0, vaultLists: 2, stats: 1),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('what one publish reads in a vault of 15,000 notes', () async {
    final root = await Directory.systemTemp.createTemp('publish_15k_');
    addTearDown(() => deleteTempDir(root));
    final storage = _CountingStorage(root);
    final database = AnthorumDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _SourceInspector(),
      reconcileTasks: (_) async {},
      databaseForVault: (_) async => database,
      useForegroundService: false,
    );
    addTearDown(controller.dispose);
    // As on a real device: arrived corrections are noted after each pass.
    controller.deviceId = 'this-device';
    await controller.openVault(
      VaultEntry(id: 'big', name: 'Big', path: root.path),
      storage: storage,
    );
    final folder = Directory('${root.path}/notes')..createSync(recursive: true);
    for (var i = 0; i < _notes; i++) {
      File('${folder.path}/n$i.typ').writeAsStringSync(_note(i));
    }
    await controller.refreshIndex(always: true);
    expect(
      controller.index?.notes,
      hasLength(_notes),
      reason: controller.status,
    );
    // The pass that settles what the first one wrote.
    await controller.refreshIndex(always: true);

    Future<void> pass(String name) async {
      storage.reset();
      final watch = Stopwatch()..start();
      await controller.refreshIndex(always: true);
      // Part of a pass goes on after it: wait until the storage is quiet.
      var counts = storage.counts;
      for (var quiet = 0; quiet < 5; quiet++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        if (storage.counts != counts) quiet = -1;
        counts = storage.counts;
      }
      // ignore: avoid_print
      print('$name: $counts, ${watch.elapsedMilliseconds} ms');
      final limit = _limits[name]!;
      expect(
        counts.noteReads,
        lessThanOrEqualTo(limit.noteReads),
        reason: name,
      );
      expect(
        counts.vaultLists,
        lessThanOrEqualTo(limit.vaultLists),
        reason: name,
      );
      expect(counts.stats, lessThanOrEqualTo(limit.stats), reason: name);
    }

    await pass('nothing changed');

    await storage.writeText('notes/n7.typ', '${_note(7)}\nOne more line.');
    await pass('one note edited');

    final gone = controller.index!.notes.firstWhere((n) => n.id == 'n8');
    await recordDeletion(
      storage,
      device: 'other-device',
      path: gone.path,
      source: _note(8),
    );
    await storage.delete(gone.path);
    await pass('one note deleted');
    expect(controller.index!.notes, hasLength(_notes - 1));
    // Receipts are read for two weeks: the next passes must not pay for it.
    await pass('the pass after a deletion');
  }, timeout: const Timeout(Duration(minutes: 5)));
}

String _note(int i) =>
    '#show: tylog.note.with(id: "n$i", title: "Note $i", tags: ("t${i % 50}",))\n'
    '#tylog.ref-note("n${(i + 1) % _notes}")[Next]\nKnowledge body $i';

class _CountingStorage extends LocalVaultStorage {
  _CountingStorage(super.root);

  int _noteReads = 0, _vaultLists = 0, _stats = 0;

  ({int noteReads, int vaultLists, int stats}) get counts =>
      (noteReads: _noteReads, vaultLists: _vaultLists, stats: _stats);

  void reset() => _noteReads = _vaultLists = _stats = 0;

  void _read(String path) {
    if (path.startsWith('notes/')) _noteReads++;
  }

  @override
  Future<Uint8List> readBytes(String path) {
    _read(path);
    return super.readBytes(path);
  }

  @override
  Future<List<Uint8List>> readMany(List<String> paths) {
    paths.forEach(_read);
    return super.readMany(paths);
  }

  @override
  Stream<List<int>> openRead(String path, [int? start, int? end]) {
    _read(path);
    return super.openRead(path, start, end);
  }

  @override
  Future<VaultStorageEntry?> stat(String path) {
    _stats++;
    return super.stat(path);
  }

  /// A listing of the whole vault; one of a settings folder is cheap.
  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) {
    if (path.isEmpty && recursive) _vaultLists++;
    return super.list(path: path, recursive: recursive);
  }
}

/// No Typst engine: what the scan reads from the source is the answer.
class _SourceInspector implements TypstInspector {
  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) async {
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
          'tags': note.tags,
        },
      ),
    ];
  }
}
