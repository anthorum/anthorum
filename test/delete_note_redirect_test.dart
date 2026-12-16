import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show loadDecisions, redirectDecisionSource;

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
}
