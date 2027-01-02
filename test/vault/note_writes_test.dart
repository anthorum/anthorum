import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum/review_queue.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show loadDecisions, readDeletionReceipts;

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

  test('suggestions for a renamed page lead to the page', () async {
    final storage = LocalVaultStorage(root);
    final workspace = await held(storage);
    await storage.writeText('notes/Talk.typ', _page('Talk', 'Text.'));
    await storage.writeText(
      '_system/enrich/audio/a.json',
      '{"note":"notes/Talk.typ","items":[{"id":"audio:1","text":"Call","kind":"task"}]}',
    );
    await storage.writeText(
      '_system/enrich/fill/Talk.json',
      '{"note":"notes/Talk.typ","title":"Talk","generated_at":"t1","properties":{"role":"x"}}',
    );
    workspace.index = await scanVaultStorage(storage);
    await workspace.requestFill(workspace.index!.notes.single);

    final renamed = await workspace.renameNote('notes/Talk.typ', 'Lecture');
    expect(renamed.succeeded, isTrue);
    final index = await scanVaultStorage(storage);
    final decisions = await loadDecisions(storage, includeEnrichment: false);
    final audio = await loadAudioProposals(storage, decisions, index: index);
    expect(audio.single.note, 'notes/Lecture.typ');
    final fills = await loadFillDrafts(storage, decisions, index: index);
    expect(fills.single.note, 'notes/Lecture.typ');
    // And the computer that has not read the request yet finds the page.
    expect(
      await storage.readText('_system/enrich/fill/requests/Talk.json'),
      contains('notes/Lecture.typ'),
    );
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
}
