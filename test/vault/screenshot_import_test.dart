import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/screenshot_import.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';

import '../support/temp_dir.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a picture becomes one page with its file; the same one again none',
    () async {
      final root = await Directory.systemTemp.createTemp('anthorum-shot-');
      final storage = LocalVaultStorage(root);
      final vault = Vault.withStorage(storage);
      await vault.ensureCreated();
      final workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        reconcileTasks: (_) async {},
      )..vault = vault;
      addTearDown(() async {
        await workspace.shutdown();
        workspace.dispose();
        await deleteTempDir(root);
      });
      Future<bool> save(List<int> bytes) => saveScreenshot(
        workspace,
        storage,
        bytes: Uint8List.fromList(bytes),
        extension: 'png',
        title: 'Poster',
        day: '2026-03-04',
      );

      expect(await save([1, 2, 3]), isTrue);
      expect(await save([1, 2, 3]), isFalse);
      expect(await save([4]), isTrue);

      final pages = [
        for (final file in await storage.list(path: 'screenshots'))
          if (file.path.endsWith('.typ')) file.path,
      ];
      expect(pages, hasLength(2));
      final assets = await storage.list(path: 'assets/screenshots/2026/03');
      expect(assets, hasLength(2));
      for (final path in pages) {
        final text = await storage.readText(path);
        final note = scanNote(path, text);
        expect(
          (note.kind, note.title, note.date),
          ('screenshot', 'Poster', '2026-03-04'),
        );
        expect(note.properties['status'], 'inbox');
        expect(text, contains('/assets/screenshots/2026/03/${note.id}.png'));
      }
    },
  );
}
