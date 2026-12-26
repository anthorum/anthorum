import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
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

  test('a known task shows its tick when the page is written', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_tick_');
    addTearDown(() => deleteTempDir(root));
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _Inspector(),
      reconcileTasks: (_) async {},
    )..syntaxOnlyScans = true;
    controller.vault = Vault.withStorage(LocalVaultStorage(root));
    await controller.vault!.ensureCreated();
    addTearDown(controller.dispose);
    const path = 'notes/plans.typ';
    String page(String status) =>
        '#tylog.task(id: "t1", text: "Paint", status: "$status")\n'
        '#tylog.task(id: "t2", text: "Sand")\n';
    await File('${root.path}/$path').create(recursive: true);
    await File('${root.path}/$path').writeAsString(page('todo'));
    await controller.refreshIndex(always: true);
    List<String> shown() => [
      for (final task in controller.index!.tasks) '${task.id} ${task.status}',
    ];
    final before = shown();
    expect(before, unorderedEquals(['t1 todo', 't2 todo']));
    final revision = controller.indexRevision;

    controller.showWrittenTasks(path, page('todo'));
    expect(controller.indexRevision, revision);
    controller.showWrittenTasks(path, page('done'));
    expect(shown(), [
      for (final task in before) task == 't1 todo' ? 't1 done' : task,
    ]);
    expect(controller.indexRevision, revision + 1);
    controller.showWrittenTasks(path, page('todo'));
    expect(shown(), before);
  });

  test('a second task stays while an older scan ends', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_two_tasks_');
    addTearDown(() => deleteTempDir(root));
    final storage = _AfterRead(root);
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _Inspector(),
      reconcileTasks: (_) async {},
    )..syntaxOnlyScans = true;
    controller.vault = Vault.withStorage(storage);
    await controller.vault!.ensureCreated();
    addTearDown(controller.dispose);
    const path = 'notes/plans.typ';
    String task(String id) => '#tylog.task(id: "$id", text: "$id")\n';
    await File('${root.path}/$path').create(recursive: true);
    await File('${root.path}/$path').writeAsString('Plans\n');
    await controller.refreshIndex(always: true);
    List<String> shown() => [
      for (final task in controller.index!.tasks) task.text,
    ];
    final views = <int>[];
    controller.addListener(() => views.add(shown().length));

    // The scan for the first task reads the page, then comes the second.
    final second = Completer<bool>();
    storage.afterRead = (read, source) async {
      if (read != path || !source.contains('"t1"')) return;
      storage.afterRead = null;
      second.complete(
        await controller.mutateNote(path, (now) => '$now${task('t2')}'),
      );
    };
    await controller.mutateNote(path, (now) => '$now${task('t1')}');
    expect(await second.future, isTrue);
    await controller.waitForMutationRefresh();
    expect(shown(), unorderedEquals(['t1', 't2']));
    expect(views.skip(views.indexOf(2)), everyElement(2));
  });
}

/// Runs [afterRead] when a page was read, before the reader goes on.
class _AfterRead extends LocalVaultStorage {
  _AfterRead(super.root);

  Future<void> Function(String path, String source)? afterRead;

  @override
  Future<Uint8List> readBytes(String path) async {
    final bytes = await super.readBytes(path);
    await afterRead?.call(path, utf8.decode(bytes, allowMalformed: true));
    return bytes;
  }
}
