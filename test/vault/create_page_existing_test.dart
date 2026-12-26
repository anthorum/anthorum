import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import '../support/temp_dir.dart';

class _Inspector implements TypstInspector {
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
          'aliases': note.aliases,
        },
      ),
    ];
  }
}

/// Android SAF and Nextcloud match names case-sensitively; APFS does not.
class _CaseSensitiveStorage extends LocalVaultStorage {
  _CaseSensitiveStorage(super.root);

  @override
  Future<bool> exists(String path) async {
    if (!await super.exists(path)) return false;
    final slash = path.lastIndexOf('/');
    final names = await list(path: slash < 0 ? '' : path.substring(0, slash));
    return names.any((entry) => entry.path == path);
  }
}

Future<WorkspaceController> _open(Directory root, VaultStorage storage) async {
  final database = AnthorumDatabase(NativeDatabase.memory());
  final controller = WorkspaceController(
    taskScheduler: TaskScheduler(),
    inspector: _Inspector(),
    reconcileTasks: (_) async {},
    database: Future.value(database),
  );
  addTearDown(database.close);
  addTearDown(controller.dispose);
  await controller.openVault(
    VaultEntry(id: 'existing', name: 'Existing', path: root.path),
    storage: storage,
  );
  for (var i = 0; controller.index == null && i < 400; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  return controller;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('a title beats another page alias, and a case variant is the same '
      'page on case-sensitive storage (A24, 2026-11-29)', () async {
    final root = await Directory.systemTemp.createTemp('tylog-existing-');
    addTearDown(() => deleteTempDir(root));
    final storage = _CaseSensitiveStorage(root);
    String header(String id, String title, String aliases) =>
        '#import "/_system/tylog.typ" as tylog\n\n'
        '#show: tylog.note.with(id: "$id", title: "$title", kind: "note", '
        'date: none, tags: (), aliases: ($aliases), project: none, '
        'properties: (:))\n\n= $title\n';
    await storage.createDirectory('.anthorum');
    await storage.writeText(
      '.anthorum/settings.json',
      '{"name":"Existing","version":5}',
    );
    await storage.createDirectory('notes');
    await storage.writeText('notes/Lighting.typ', header('l', 'Lighting', ''));
    await storage.writeText(
      'notes/Lighting and Color.typ',
      header('lc', 'Lighting and Color', '"lighting",'),
    );
    await storage.writeText('notes/Paris.typ', header('p1', 'Paris', ''));
    await storage.writeText('notes/paris-copy.typ', header('p2', 'paris', ''));
    final paris = await storage.readBytes('notes/Paris.typ');
    final controller = await _open(root, storage);
    await controller.refreshIndex(always: true);

    expect(await controller.openOrCreatePage('lighting'), (
      path: 'notes/Lighting.typ',
      existed: true,
    ));
    // Two pages titled Paris: no unique match, but PARIS.typ is Paris.typ.
    expect(await controller.openOrCreatePage('PARIS'), (
      path: 'notes/Paris.typ',
      existed: true,
    ));
    expect(await controller.createPage('PARIS'), 'notes/Paris.typ');
    expect(await storage.readBytes('notes/Paris.typ'), orderedEquals(paris));
    expect(
      await controller.createPage('PARIS', exclusive: true),
      'notes/PARIS (2).typ',
    );
    expect(await storage.readBytes('notes/Paris.typ'), orderedEquals(paris));
    expect(await storage.list(path: 'notes'), hasLength(5));
  });

  test(
    'opens folded indexed pages and preserves unindexed exact paths',
    () async {
      final root = await Directory.systemTemp.createTemp('tylog-existing-');
      addTearDown(() => deleteTempDir(root));
      final storage = LocalVaultStorage(root);
      final database = AnthorumDatabase(NativeDatabase.memory());
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _Inspector(),
        reconcileTasks: (_) async {},
        database: Future.value(database),
      );
      addTearDown(database.close);
      addTearDown(controller.dispose);
      await controller.openVault(
        VaultEntry(id: 'existing', name: 'Existing', path: root.path),
        storage: storage,
      );
      for (var i = 0; controller.index == null && i < 400; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      final path = await controller.createPage('Lighting');
      await controller.mutateNote(
        path,
        (source) => replaceNoteHeader(
          source,
          NoteMetadataDraft(
            id: scanNote(path, source).id,
            title: 'Lighting',
            aliases: const ['Lights'],
          ),
        ),
      );
      await controller.refreshIndex(always: true);
      final bytes = await storage.readBytes(path);
      expect(await controller.openOrCreatePage('lighting'), (
        path: path,
        existed: true,
      ));
      expect(await controller.openOrCreatePage('lights'), (
        path: path,
        existed: true,
      ));
      expect(await storage.list(path: 'notes'), hasLength(1));
      expect(await storage.readBytes(path), orderedEquals(bytes));

      final created = await controller.openOrCreatePage('Darkness');
      expect(created, (path: 'notes/Darkness.typ', existed: false));

      const unindexed = 'notes/Unindexed.typ';
      const contents = 'keep these bytes exactly';
      await storage.writeText(unindexed, contents);
      final result = await controller.openOrCreatePage('Unindexed');
      expect(result, (path: unindexed, existed: true));
      expect(await storage.readText(unindexed), contents);
    },
  );
}
