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
        },
      ),
    ];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'exclusive creation preserves existing pages and chooses free paths',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'tylog-create-exclusive-',
      );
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
        VaultEntry(id: 'exclusive', name: 'Exclusive', path: root.path),
        storage: storage,
      );
      for (var i = 0; controller.index == null && i < 400; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(controller.index, isNotNull);

      const title = 'Attention Is All You Need';
      const original = 'notes/Attention Is All You Need.typ';
      await storage.createDirectory('notes');
      await storage.writeText(original, 'Existing note text\n');
      final bytes = await storage.readBytes(original);

      expect(
        await controller.createPage(title, kind: 'paper', exclusive: true),
        'notes/Attention Is All You Need (2).typ',
      );
      expect(await storage.readBytes(original), orderedEquals(bytes));
      expect(
        await controller.createPage(title, kind: 'paper', exclusive: true),
        'notes/Attention Is All You Need (3).typ',
      );
      expect(await storage.readBytes(original), orderedEquals(bytes));
      expect(await controller.createPage(title, kind: 'paper'), original);
      expect(await storage.readBytes(original), orderedEquals(bytes));
    },
  );
}
