import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart' show readDeletionReceipts;

import '../support/temp_dir.dart';

/// Refuses the first [refuse] writes of a deletion receipt.
class _RefusingStorage extends LocalVaultStorage {
  _RefusingStorage(super.root);
  int refuse = 0;

  void _check(String path) {
    if (path.startsWith('_system/corrections') && refuse > 0) {
      refuse--;
      throw const FileSystemException('busy');
    }
  }

  @override
  Future<void> createDirectory(String path) {
    _check(path);
    return super.createDirectory(path);
  }
}

String _page(String id, String body) =>
    replaceNoteHeader('$body\n', NoteMetadataDraft(id: id, title: id));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('anthorum-writes-');
  });
  tearDown(() => deleteTempDir(root));

  Future<WorkspaceController> held(LocalVaultStorage storage) async {
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      await workspace.shutdown();
      workspace.dispose();
    });
    return workspace;
  }

  test('a deletion receipt that failed once is written after all', () async {
    final storage = _RefusingStorage(root);
    final workspace = await held(storage);
    await storage.writeText('notes/a.typ', _page('a-1', 'Text.'));
    workspace.index = await scanVaultStorage(storage);
    storage.refuse = 2;
    expect(await workspace.deleteNote('notes/a.typ'), isTrue);
    expect(storage.refuse, 0);
    final receipts = await readDeletionReceipts(storage);
    expect(receipts.values.map((receipt) => receipt.note), ['a-1']);
  });

  test('two ids in another script ask in two files', () async {
    final storage = LocalVaultStorage(root);
    final workspace = await held(storage);
    for (final id in ['Мама', 'Папа', 'plain-1']) {
      await workspace.requestFill(scanNote('notes/$id.typ', _page(id, 'x')));
    }
    final files = [
      for (final file in await storage.list(
        path: '_system/enrich/fill/requests',
      ))
        if (file.path.endsWith('.json')) file.path,
    ];
    expect(files, hasLength(3));
    expect(files.any((path) => path.endsWith('/plain-1.json')), isTrue);
  });

  test('a page of a read-only folder is not changed while open', () async {
    final storage = LocalVaultStorage(root);
    final workspace = await held(storage);
    workspace
      ..note = 'ext/ref/a.typ'
      ..source = 'As it was';
    expect(
      await workspace.mutateNote('ext/ref/a.typ', (text) => '$text, changed'),
      isFalse,
    );
    expect(workspace.source, 'As it was');
  });

  test('after an edit only the changed page is compared with search', () async {
    final database = AnthorumDatabase(NativeDatabase.memory());
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
      database: Future.value(database),
      fetchFeed: (_) async => '',
    );
    addTearDown(() async {
      await workspace.shutdown();
      workspace.dispose();
      await database.close();
    });
    await workspace.openVault(
      VaultEntry(id: 'one', name: 'one', path: root.path),
    );
    final clock = Stopwatch()..start();
    while (workspace.index == null &&
        clock.elapsed < const Duration(seconds: 20)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    Future<void> write(String id, String body) =>
        File('${root.path}/notes/$id.typ').writeAsString(_page(id, body));
    await write('a', 'Apple');
    await write('b', 'Bread');
    await workspace.refreshIndex(always: true);

    Future<Map<String, String>> rows() async => {
      for (final node in await database.select(database.nodes).get())
        if (node.id == 'a' || node.id == 'b')
          node.id: jsonEncode(node.toJson()),
    };
    expect((await rows()).keys, unorderedEquals(['a', 'b']));

    await (database.delete(
      database.nodes,
    )..where((t) => t.id.equals('a'))).go();
    await write('b', 'Butter and jam');
    await workspace.refreshIndex(always: true);
    final after = await rows();
    expect(after.keys, ['b'], reason: 'page a did not change');
    expect(after['b'], contains('Butter and jam'));

    // A full rebuild looks at every page again.
    await workspace.rebuildIndex(force: true);
    expect((await rows()).keys, unorderedEquals(['a', 'b']));
  });
}
