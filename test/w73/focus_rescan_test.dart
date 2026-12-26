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

String _note(String id) =>
    '#import "/_system/tylog.typ" as tylog\n'
    '#show: tylog.note.with(id: "$id", title: "$id", kind: "note")\n\nbody\n';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'a note written by another tool appears on focus, at most once a minute',
    () async {
      final root = await Directory.systemTemp.createTemp('tylog-focus-');
      addTearDown(() => deleteTempDir(root));
      final database = AnthorumDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _Inspector(),
        reconcileTasks: (_) async {},
        database: Future.value(database),
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        VaultEntry(id: 'focus', name: 'Focus', path: root.path),
        storage: LocalVaultStorage(root),
      );
      for (var i = 0; controller.index == null && i < 400; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      bool has(String id) =>
          controller.index!.notes.any((note) => note.id == id);

      final start = DateTime(2026, 12, 9, 12);
      await Directory('${root.path}/notes').create(recursive: true);
      await File('${root.path}/notes/a.typ').writeAsString(_note('outside-a'));
      await controller.refreshOnFocus(now: start);
      expect(has('outside-a'), isTrue);

      await File('${root.path}/notes/b.typ').writeAsString(_note('outside-b'));
      await controller.refreshOnFocus(
        now: start.add(const Duration(seconds: 20)),
      );
      expect(has('outside-b'), isFalse);
      await controller.refreshOnFocus(
        now: start.add(const Duration(minutes: 2)),
      );
      expect(has('outside-b'), isTrue);
    },
  );
}
