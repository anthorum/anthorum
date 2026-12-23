import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';

import 'support/temp_dir.dart';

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
          'tags': note.tags,
          'aliases': note.aliases,
          'properties': note.properties,
        },
      ),
    ];
  }
}

String _note(String partOf) =>
    '#import "/_system/tylog.typ" as tylog\n'
    '#show: tylog.note.with(id: "p1", title: "Person", kind: "person", '
    'properties: ("part_of": ($partOf),))\n\nBody\n';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('a table write that restores earlier bytes reaches the index', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_restore_app_');
    addTearDown(() => deleteTempDir(root));
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _Inspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      VaultEntry(id: 'restore', name: 'Restore', path: root.path),
      storage: LocalVaultStorage(root),
    );
    const path = 'notes/p1.typ';
    final file = File('${root.path}/$path');
    final t0 = DateTime.utc(2026, 12, 2, 10);

    Future<List<String>> mutateTo(String partOf, int seconds) async {
      final target = _note(partOf);
      expect(await controller.mutateNote(path, (_) => target), isTrue);
      // Search has the written page before the scan does, and not after it.
      expect(controller.recentWrites.search('body').single.path, path);
      await file.setLastModified(t0.add(Duration(seconds: seconds)));
      await controller.waitForMutationRefresh();
      expect(controller.recentWrites.search('body'), isEmpty);
      return controller.index!.notesByPath[path]!.partOf;
    }

    // Asked twice at once, a healthy folder stays healthy.
    expect(
      await Future.wait([controller.probeStorage(), controller.probeStorage()]),
      [true, true],
    );
    await file.parent.create(recursive: true);
    await file.writeAsString(_note('"org-06",'));
    await controller.refreshIndex(always: true);
    expect(controller.index!.notesByPath[path]!.partOf, ['org-06']);
    expect(await mutateTo('"org-06", "org-01",', 30), ['org-06', 'org-01']);
    expect(await mutateTo('"org-06",', 60), ['org-06']);
  });

  test(
    'a task shows when its page is written, once, and follows undo',
    () async {
      final root = await Directory.systemTemp.createTemp('anthorum_task_app_');
      addTearDown(() => deleteTempDir(root));
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _Inspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        VaultEntry(id: 'tasks', name: 'Tasks', path: root.path),
        storage: LocalVaultStorage(root),
      );
      const path = 'notes/plans.typ';
      await File('${root.path}/$path').create(recursive: true);
      await controller.refreshIndex(always: true);
      String task(String id, String text) =>
          '#tylog.task(id: "$id", text: "$text", due: "2026-10-23")\n';
      List<String> shown() => [
        for (final task in controller.index!.tasks) '${task.text} ${task.due}',
      ];

      controller.showWrittenTasks(path, task('t1', 'Ess'));
      controller.showWrittenTasks(path, task('t1', 'Essay'));
      expect(shown(), ['Essay 2026-10-23']);
      controller.showWrittenTasks('notes/other.typ', 'No tasks here\n');
      expect(shown(), ['Essay 2026-10-23']);
      controller.showWrittenTasks(path, 'Plans\n');
      expect(shown(), isEmpty);
      expect(
        await controller.mutateNote(path, (_) => task('t1', 'Essay')),
        true,
      );
      expect(shown(), ['Essay 2026-10-23']);
    },
  );
}
