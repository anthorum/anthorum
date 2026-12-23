import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show loadDecisions, redirectDecisionSource;

import 'support/temp_dir.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('delete writes a redirect from the deleted note id', () async {
    final root = await Directory.systemTemp.createTemp('delete-redirect-');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    await storage.createDirectory('notes');
    await storage.writeText(
      'notes/gone.typ',
      replaceNoteHeader(
        'Body\n',
        const NoteMetadataDraft(id: 'gone-id', title: 'Gone'),
      ),
    );
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(controller.dispose);
    controller.index = await scanVaultStorage(storage);

    expect(await controller.deleteNote('notes/gone.typ'), isTrue);
    final row = (await loadDecisions(storage)).single;
    expect(row.source, redirectDecisionSource);
    expect(row.item, 'gone-id');
    expect(row.target, '');
    expect(row.context, 'delete');
  });

  for (final shared in [false, true]) {
    test(
      'delete screenshot respects other references (shared: $shared)',
      () async {
        final root = await Directory.systemTemp.createTemp('delete-shot-');
        addTearDown(() => deleteTempDir(root));
        final storage = LocalVaultStorage(root);
        final vault = Vault.withStorage(storage);
        await vault.ensureCreated();
        const id = 'shot-0123456789abcdef';
        const path = 'screenshots/$id.typ';
        const asset = 'assets/screenshots/2026/10/$id.png';
        const image = '#tylog.attachment("/$asset", kind: "image")[Sample]';
        await storage.createDirectory('assets/screenshots/2026/10');
        await storage.writeText(asset, 'picture');
        await storage.createDirectory('screenshots');
        await storage.writeText(
          path,
          replaceNoteHeader(
            image,
            const NoteMetadataDraft(
              id: id,
              title: 'Sample',
              kind: 'screenshot',
              date: '2026-10-04',
            ),
          ),
        );
        if (shared) {
          await storage.createDirectory('notes');
          await storage.writeText('notes/copy.typ', image);
        }
        final controller = WorkspaceController(
          taskScheduler: TaskScheduler(),
          reconcileTasks: (_) async {},
        )..vault = vault;
        addTearDown(controller.dispose);
        controller.index = await scanVaultStorage(storage);
        expect(await controller.deleteNote(path), isTrue);
        expect(await storage.exists(path), isFalse);
        expect(await storage.exists(asset), shared);
        await controller.waitForMutationRefresh();
      },
    );
  }

  test('a deleted note leaves the index before the scan ends', () async {
    final root = await Directory.systemTemp.createTemp('delete-at-once-');
    addTearDown(() => deleteTempDir(root));
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    await storage.createDirectory('notes');
    for (final name in ['gone', 'stays']) {
      await storage.writeText(
        'notes/$name.typ',
        replaceNoteHeader(
          'Body\n',
          NoteMetadataDraft(id: '$name-id', title: name),
        ),
      );
    }
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(controller.dispose);
    controller.index = await scanVaultStorage(storage);

    // A scan that began before the deletion must not bring the note back.
    final early = controller.refreshIndex(always: true);
    var deleted = false;
    var cameBack = false;
    controller.addListener(() {
      final listed = controller.index!.notesByPath.containsKey(
        'notes/gone.typ',
      );
      if (!listed) deleted = true;
      if (deleted && listed) cameBack = true;
    });
    expect(await controller.deleteNote('notes/gone.typ'), isTrue);
    expect(controller.index!.notesByPath, isNot(contains('notes/gone.typ')));
    expect(controller.index!.notesByPath, contains('notes/stays.typ'));
    await early;
    await controller.waitForMutationRefresh();
    expect(cameBack, isFalse);
    expect(controller.index!.notesByPath, isNot(contains('notes/gone.typ')));

    // The same path made again (Undo) shows again.
    await storage.writeText('notes/gone.typ', 'Back\n');
    await controller.persistCreatedNote('notes/gone.typ');
    await controller.refreshIndex(always: true);
    await controller.waitForMutationRefresh();
    expect(controller.index!.notesByPath, contains('notes/gone.typ'));
  });
}
