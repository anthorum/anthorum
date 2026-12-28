import 'dart:convert';
import 'dart:io';

import 'package:anthorum/anthorum_assets.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/unsaved_text.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/memory_vault.dart';
import '../support/scan_inspector.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a kept text that a full folder refused is not replaced by the next one',
    () async {
      await AnthorumAssets.load();
      final folder = await Directory.systemTemp.createTemp('kept');
      addTearDown(() => folder.delete(recursive: true));
      final disk = MemoryVault();
      await Vault.withStorage(disk).ensureCreated();
      const page = 'daily/2027/03/2027-03-05.typ';
      const entry = VaultEntry(id: 'one', name: 'One', path: '/one');

      Future<WorkspaceController> start() async {
        final database = AnthorumDatabase(NativeDatabase.memory());
        final app = WorkspaceController(
          taskScheduler: TaskScheduler(),
          reconcileTasks: (_) async {},
          database: Future.value(database),
          fetchFeed: (_) async => '',
          inspector: ScanInspector(),
          useForegroundService: false,
          mountCacheDirectory: Directory('${folder.path}/mounts'),
          now: () => DateTime(2027, 3, 5, 12),
        )..unsavedStore = UnsavedTextStore(Directory('${folder.path}/unsaved'));
        await app.openVault(entry, storage: disk);
        expect(app.note, page);
        return app;
      }

      // The folder is full, and the app is closed after typing. Twice.
      for (final line in ['first line', 'second line']) {
        final app = await start();
        disk.full = true;
        app.edit('${app.source}$line\n');
        expect(await app.save(syncAfter: false), isFalse);
        expect(app.keepUnsaved(), isTrue);
        app.dispose();
      }
      disk.full = false;
      final app = await start();
      addTearDown(app.dispose);
      final seen = [
        for (final MapEntry(:key, :value) in disk.files.entries)
          if (!key.startsWith('.anthorum/') ||
              key.startsWith('.anthorum/conflicts/'))
            utf8.decode(value, allowMalformed: true),
      ].join();
      expect(seen, contains('second line'));
      expect(seen, contains('first line'));
    },
  );
}
