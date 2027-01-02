import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:anthorum_ui/github_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:drift/native.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/page_versions.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum/vault.dart' show Vault, emptyDailyTemplate;
import '../support/memory_vault.dart';
import '../support/scan_inspector.dart';
import '../support/temp_dir.dart';
import 'support/workspace.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final defaultRetryDelays = NextcloudSync.connectionRetryDelays;
  final defaultBusyRetryDelays = NextcloudSync.busyRetryDelays;
  setUp(() {
    NextcloudSync.connectionRetryDelays = const [Duration.zero];
    NextcloudSync.busyRetryDelays = const [Duration.zero];
  });
  tearDown(() => NextcloudSync.busyRetryDelays = defaultBusyRetryDelays);
  tearDown(() => NextcloudSync.connectionRetryDelays = defaultRetryDelays);

  test('save during refresh waits and keeps the edit', () async {
    final root = await Directory.systemTemp.createTemp('mount-race');
    addTearDown(() => deleteTempDir(root));
    final cache = Directory('${root.path}/mounts');
    final mountDir = Directory('${cache.path}/939bb46a04c3/repo-3c48e66eac');
    await mountDir.create(recursive: true);
    await File('${mountDir.path}/note.typ').writeAsString('original');
    await File('${mountDir.path}/.tylog-mount.json').writeAsString(
      jsonEncode({
        'sha': 'old',
        'blobs': {'note.typ': 'old-blob'},
      }),
    );
    final storage = LocalVaultStorage(Directory('${root.path}/vault'));
    final client = _GatedGitHub();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
      mountCacheDirectory: cache,
      githubClientFactory: (_) => client,
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      VaultEntry(id: 'local', name: 'Local', path: '${root.path}/vault'),
      storage: storage,
    );
    await storage.writeText(
      '_system/settings/mounts.json',
      jsonEncode([
        {
          'id': 'repo',
          'name': 'Repo',
          'source': {'kind': 'github', 'repo': 'a/b', 'ref': 'main'},
          'push': true,
        },
      ]),
    );
    await controller.reloadMounts(rescan: false);
    controller.replaceNote('ext/repo/note.typ', 'original');
    controller.edit('edited');
    final refresh = controller.refreshMount(controller.mounts.single);
    await client.started.future;
    var saved = false;
    final save = controller.save(syncAfter: false).then((result) {
      saved = true;
      return result;
    });
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(saved, isFalse);
    client.release.complete();
    await refresh;
    expect(await save, isTrue);
    expect(await File('${mountDir.path}/note.typ').readAsString(), 'edited');
    expect(
      await (await controller.githubOutbox).entriesFor('repo'),
      hasLength(1),
    );
  });

  test(
    'mutateNote preserves a newer open edit during its gated save',
    () async {
      final storage = _GatedWriteStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'mutate-open', name: 'Mutate', path: '/mutate'),
        storage: storage,
      );
      await waitUntil(() => controller.index != null);
      final path = controller.note!;
      storage.armWrite();
      final mutation = controller.mutateNote(
        path,
        (value) => '$value\nmutated',
      );
      await storage.gateReached.future;
      controller.edit('${controller.source}\nnewer');
      storage.releaseWrite();
      // The change is in the file; only the newer words still wait.
      expect(await mutation, isTrue);
      expect(await storage.readText(path), endsWith('mutated'));
      expect(controller.dirty, isTrue);
      expect(controller.source, endsWith('newer'));
      await controller.save(syncAfter: false);
      expect(await storage.readText(path), endsWith('newer'));
    },
  );

  test('mutateNote serializes delayed closed-note read-modify-write', () async {
    final storage = MemoryVault();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'mutate-closed', name: 'Mutate', path: '/mutate'),
      storage: storage,
    );
    await waitUntil(() => controller.index != null);
    final path = 'notes/closed.typ';
    await storage.writeText(path, 'base');
    final first = controller.mutateNote(path, (value) => '$value\nfirst');
    final second = controller.mutateNote(path, (value) => '$value\nsecond');
    expect(await Future.wait([first, second]), [true, true]);
    expect(await storage.readText(path), 'base\nfirst\nsecond');
  });

  // W55.T63: a writer that decides to change nothing (a refused row, a
  // no-op) must not touch the file: no new file time, no sync.
  test('mutateNote with an unchanged result writes nothing', () async {
    final storage = MemoryVault();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'mutate-noop', name: 'Noop', path: '/noop'),
      storage: storage,
    );
    await waitUntil(() => controller.index != null);
    const path = 'notes/closed.typ';
    await storage.writeText(path, 'base');
    storage.writes.clear();

    expect(await controller.mutateNote(path, (value) => value), isTrue);
    expect(storage.writes.where((written) => written == path), isEmpty);

    expect(await controller.mutateNote(path, (value) => '$value!'), isTrue);
    expect(storage.writes.where((written) => written == path), hasLength(1));
    expect(await storage.readText(path), 'base!');
  });

  test(
    'queued old-vault mutation cannot write the replacement vault',
    () async {
      final oldStorage = _GatedWriteStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'mutation-old', name: 'Old', path: '/old'),
        storage: oldStorage,
      );
      await waitUntil(() => controller.index != null);
      final path = controller.note!;
      oldStorage.armWrite();
      final first = controller.mutateNote(path, (value) => '$value\nfirst');
      await oldStorage.gateReached.future;
      final queued = controller.mutateNote(path, (value) => '$value\nqueued');
      final newStorage = MemoryVault();
      final replacement = controller.openVault(
        const VaultEntry(id: 'mutation-new', name: 'New', path: '/new'),
        storage: newStorage,
      );
      oldStorage.releaseWrite();
      await Future.wait([first, queued, replacement]);
      expect(controller.entry?.id, 'mutation-new');
      expect(await newStorage.exists(path), isFalse);
      expect(controller.source, isNot(contains('queued')));
    },
  );

  test(
    'task mutations preserve recurring behavior and surface bad IDs',
    () async {
      final storage = MemoryVault();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'task-mutate', name: 'Tasks', path: '/tasks'),
        storage: storage,
      );
      await waitUntil(() => controller.index != null);
      const path = 'notes/tasks.typ';
      await storage.writeText(
        path,
        '#tylog.task(id: "once", text: "One", status: "todo")\n'
        '#tylog.task(id: "repeat", text: "Repeat", recurrence: "weekly", '
        'status: "todo")\n',
      );
      expect(
        await controller.mutateNote(
          path,
          (source) => replaceTaskStatus(source, 'once', 'done'),
        ),
        isTrue,
      );
      expect(
        await controller.mutateNote(
          path,
          (source) =>
              completeTaskOccurrence(source, 'repeat', '2026-09-09T00:00:00Z'),
        ),
        isTrue,
      );
      final updated = await storage.readText(path);
      expect(updated, contains('status: "done"'));
      expect(updated, contains('2026-09-09T00:00:00Z'));
      expect(
        () => controller.mutateNote(
          path,
          (source) => replaceTaskStatus(source, 'missing', 'done'),
        ),
        throwsStateError,
      );
      await controller.mutateNote(
        path,
        (source) =>
            '$source'
            '#tylog.task(id: "duplicate", text: "Two", status: "todo")\n'
            '#tylog.task(id: "duplicate", text: "Three", status: "todo")\n',
      );
      expect(
        () => controller.mutateNote(
          path,
          (source) => replaceTaskStatus(source, 'duplicate', 'done'),
        ),
        throwsStateError,
      );
    },
  );

  test('mutateNote propagates a storage write failure', () async {
    final storage = _FailingWriteStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'task-failure', name: 'Tasks', path: '/tasks'),
      storage: storage,
    );
    await waitUntil(() => controller.index != null);
    const path = 'notes/fail.typ';
    await storage.writeText(path, 'base');
    storage.failNotes = true;
    expect(
      () => controller.mutateNote(path, (source) => '$source\nchanged'),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('a failed save is reported even if the user kept typing', () async {
    // The revision guard was on the failure branch too, so a save that failed
    // while the user typed one more character was discarded: no status, no
    // notify, and the autosave timer already cancelled. The edit was gone with
    // the UI still showing a save as pending.
    final storage = _FailingWriteStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local box', path: '/not-used'),
      storage: storage,
    );
    await waitUntil(() => controller.index != null);

    controller.edit('#import "/_system/tylog.typ" as tylog\n// first\n');
    storage.failNotes = true;
    final saving = controller.save();
    // The user types again while the write is in flight, moving the revision.
    controller.edit('#import "/_system/tylog.typ" as tylog\n// second\n');
    expect(await saving, isFalse);

    expect(
      controller.status,
      contains('Save failed'),
      reason: 'a write that never landed must say so',
    );
    expect(
      controller.dirty,
      isTrue,
      reason: 'still unsaved, so idle maintenance retries it',
    );
  });

  test('typing without a pause is saved while it goes on', () async {
    final storage = MemoryVault();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local box', path: '/not-used'),
      storage: storage,
    );
    await waitUntil(() => controller.index != null);
    final path = controller.note!;
    // A letter every 0.1 s: the pause that saves never comes.
    var typed = '#import "/_system/tylog.typ" as tylog\n';
    for (var i = 0; i < 25; i++) {
      controller.edit(typed += 'x');
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(await storage.readText(path), contains('xxxxxxxxxx'));
  });

  test('a failed save is tried again without another edit', () async {
    final storage = _FailingWriteStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    )..saveRetry = const Duration(milliseconds: 50);
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local box', path: '/not-used'),
      storage: storage,
    );
    await waitUntil(() => controller.index != null);

    controller.edit('#import "/_system/tylog.typ" as tylog\n// kept\n');
    storage.failNotes = true;
    expect(await controller.save(), isFalse);
    // It fails a second time too, and still goes on.
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(controller.dirty, isTrue);

    storage.failNotes = false;
    await waitUntil(() => !controller.dirty);
    expect(await storage.readText(controller.note!), contains('// kept'));
  });

  test(
    'opening a headerless daily preserves text, snapshots and revisions',
    () async {
      final storage = MemoryVault();
      final database = AnthorumDatabase(NativeDatabase.memory());
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        database: Future.value(database),
        now: () => DateTime(2026, 10, 8, 8, 6),
      );
      addTearDown(controller.dispose);
      addTearDown(database.close);
      const path = 'daily/2026/10/2026-10-08.typ';
      const body =
          r'\- 08:06 '
          '\n';
      expect(utf8.encode(body), hasLength(10));
      await Vault.withStorage(storage).ensureCreated();
      await storage.writeText(path, body);
      await controller.openVault(
        const VaultEntry(id: 'repair-daily', name: 'Daily', path: '/db'),
        storage: storage,
      );
      expect(
        controller.source,
        '${emptyDailyTemplate(path)}$body',
        reason: controller.status,
      );
      expect(await storage.readText(path), controller.source);
      final snapshots = (await storage.list(recursive: true)).where(
        (file) =>
            file.path.startsWith('.anthorum/undo/') && file.path.endsWith(path),
      );
      expect(snapshots, hasLength(1));
      expect(await storage.readText(snapshots.single.path), body);
      expect(controller.vault!.isPendingSyncWrite(path), isTrue);
      expect(await database.select(database.revisions).get(), hasLength(1));
      expect(await database.select(database.outboxEntries).get(), hasLength(1));
      expect(await controller.readNote(path), controller.source);
      expect(await database.select(database.revisions).get(), hasLength(1));
      controller.edit('${controller.source}typed after open');
      expect(await controller.save(), isTrue);
      expect(await storage.readText(snapshots.single.path), body);
      expect(await storage.readText(path), endsWith('typed after open'));
      expect(
        (await storage.list(recursive: true)).where(
          (file) =>
              file.path.startsWith('.anthorum/undo/') &&
              file.path.endsWith(path),
        ),
        hasLength(1),
      );
    },
  );

  test(
    'SAF editor open repairs a headerless daily with an undo copy',
    () async {
      final backing = MemoryVault();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(AndroidTreeVaultStorage.channel, (
        call,
      ) async {
        final args = (call.arguments as Map).cast<String, Object?>();
        final path = args['path'] as String? ?? '';
        switch (call.method) {
          case 'exists' || 'existsNow':
            return backing.exists(path);
          case 'createDirectory':
            await backing.createDirectory(path);
            return null;
          case 'read':
            return backing.readBytes(path);
          case 'write':
            await backing.writeBytes(path, (args['bytes'] as Uint8List));
            return null;
          case 'hash':
            return backing.hash(path);
          case 'delete':
            await backing.delete(path);
            return null;
          case 'stat':
            final entry = await backing.stat(path);
            return entry == null
                ? null
                : {
                    'path': entry.path,
                    'isDirectory': entry.isDirectory,
                    'size': entry.size,
                    'modified': entry.modified?.millisecondsSinceEpoch,
                  };
          case 'list':
            return (await backing.list(
                  path: path,
                  recursive: args['recursive'] == true,
                ))
                .map(
                  (entry) => {
                    'path': entry.path,
                    'isDirectory': entry.isDirectory,
                    'size': entry.size,
                    'modified': entry.modified?.millisecondsSinceEpoch,
                  },
                )
                .toList();
          default:
            throw StateError('Unexpected SAF call: ${call.method}');
        }
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          AndroidTreeVaultStorage.channel,
          null,
        ),
      );
      final storage = AndroidTreeVaultStorage(
        uri: 'content://test/tree',
        name: 'Test',
      );
      final database = AnthorumDatabase(NativeDatabase.memory());
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        database: Future.value(database),
        now: () => DateTime(2026, 10, 8, 8, 6),
      );
      addTearDown(controller.dispose);
      addTearDown(database.close);
      const path = 'daily/2026/10/2026-10-08.typ';
      const body =
          r'\- 08:06 '
          '\n';
      expect(utf8.encode(body), hasLength(10));
      await Vault.withStorage(storage).ensureCreated();
      await storage.writeText(path, body);
      await controller.openVault(
        const VaultEntry(id: 'repair-daily', name: 'Daily', path: '/db'),
        storage: storage,
      );
      expect(
        controller.source,
        '${emptyDailyTemplate(path)}$body',
        reason: controller.status,
      );
      expect(await storage.readText(path), controller.source);
      final snapshots = (await storage.list(recursive: true)).where(
        (file) =>
            file.path.startsWith('.anthorum/undo/') && file.path.endsWith(path),
      );
      expect(snapshots, hasLength(1));
      expect(await backing.exists('.anthorum/undo'), isTrue);
      expect(await storage.readText(snapshots.single.path), body);
      expect(controller.vault!.isPendingSyncWrite(path), isTrue);
      expect(await database.select(database.revisions).get(), hasLength(1));
      expect(await database.select(database.outboxEntries).get(), hasLength(1));
      expect(await controller.readNote(path), controller.source);
      expect(await database.select(database.revisions).get(), hasLength(1));
      controller.edit('${controller.source}typed after open');
      expect(await controller.save(), isTrue);
      expect(await storage.readText(snapshots.single.path), body);
      expect(await storage.readText(path), endsWith('typed after open'));
      expect(
        (await storage.list(recursive: true)).where(
          (file) =>
              file.path.startsWith('.anthorum/undo/') &&
              file.path.endsWith(path),
        ),
        hasLength(1),
      );
    },
  );

  test(
    'failed daily repair preserves repaired bytes and its undo snapshot',
    () async {
      final storage = MemoryVault();
      await Vault.withStorage(storage).ensureCreated();
      const path = 'daily/2026/10/2026-10-08.typ';
      const body =
          r'\- 08:06 '
          '\n';
      await storage.writeText(path, body);
      final database = AnthorumDatabase(NativeDatabase.memory());
      await database.customStatement("""
      CREATE TRIGGER reject_daily_repair BEFORE INSERT ON nodes
      BEGIN SELECT RAISE(ABORT, 'forced database failure'); END
    """);
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        database: Future.value(database),
        now: () => DateTime(2026, 10, 8),
      );
      addTearDown(controller.dispose);
      addTearDown(database.close);
      await controller.openVault(
        const VaultEntry(id: 'repair-failure', name: 'Daily', path: '/db'),
        storage: storage,
      );
      expect(controller.status, contains('Open failed'));
      expect(await storage.readText(path), '${emptyDailyTemplate(path)}$body');
      final snapshot = (await storage.list(recursive: true)).singleWhere(
        (file) =>
            file.path.startsWith('.anthorum/undo/') && file.path.endsWith(path),
      );
      expect(await storage.readText(snapshot.path), body);
      expect(await database.select(database.revisions).get(), isEmpty);
    },
  );

  test(
    'the first edit of a page that came from outside keeps its text as an older version',
    () async {
      const path = 'notes/market.typ';
      const head =
          '#import "/_system/anthorum.typ" as anthorum\n\n'
          '#show: anthorum.note.with(id: "market", title: "Market")\n\n';
      final storage = MemoryVault();
      await Vault.withStorage(storage).ensureCreated();
      await storage.writeText(path, '${head}Open until three.\n');
      final database = AnthorumDatabase(NativeDatabase.memory());
      var now = DateTime(2027, 1, 2, 10);
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        database: Future.value(database),
        now: () => now,
      );
      addTearDown(controller.dispose);
      addTearDown(database.close);
      await controller.openVault(
        const VaultEntry(id: 'outside', name: 'Outside', path: '/db'),
        storage: storage,
      );
      await waitUntil(() => controller.index != null);
      Future<List<String>> versions() async => [
        for (final version in await listPageVersions(
          database: database,
          storage: storage,
          path: path,
          now: await storage.readText(path),
        ))
          version.body,
      ];
      Future<void> write(String body) async {
        controller.replaceNote(path, await storage.readText(path));
        controller.edit('$head$body');
        expect(
          await controller.save(syncAfter: false),
          isTrue,
          reason: controller.status,
        );
      }

      await write('Open until five.\n');
      expect(await versions(), ['Open until five.\n', 'Open until three.\n']);

      // Saves of the app itself stay one version, as before.
      now = now.add(const Duration(seconds: 20));
      await write('Open until six.\nAsk Lena.\n');
      expect(await versions(), [
        'Open until six.\nAsk Lena.\n',
        'Open until three.\n',
      ]);

      // Another program writes between two edits, within the same minute.
      await storage.writeText(path, '${head}Closed on Monday.\n');
      now = now.add(const Duration(seconds: 20));
      await write('Closed on Tuesday.\n');
      expect(await versions(), [
        'Closed on Tuesday.\n',
        'Closed on Monday.\n',
        'Open until six.\nAsk Lena.\n',
        'Open until three.\n',
      ]);
    },
  );

  test('editor save commits the note and durable database queues', () async {
    final storage = MemoryVault();
    final database = AnthorumDatabase(NativeDatabase.memory());
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
      database: Future.value(database),
      now: () => DateTime.fromMillisecondsSinceEpoch(100),
    );
    addTearDown(controller.dispose);
    addTearDown(database.close);
    await controller.openVault(
      const VaultEntry(id: 'database-save', name: 'Database', path: '/db'),
      storage: storage,
    );
    await waitUntil(() => controller.index != null);

    const capture =
        r'\- 08:06 '
        '\n';
    controller.edit(capture);
    expect(await controller.save(syncAfter: false), isTrue);

    expect(
      controller.source,
      '${emptyDailyTemplate(controller.note!)}$capture',
    );
    expect(await storage.readText(controller.note!), controller.source);
    expect(controller.vault!.isPendingSyncWrite(controller.note!), isTrue);
    expect(await database.select(database.nodes).get(), hasLength(1));
    expect(await database.select(database.revisions).get(), hasLength(1));
    expect(await database.select(database.outboxEntries).get(), hasLength(1));
    expect(await database.select(database.derivedInvalidations).get(), isEmpty);
  });

  test(
    'saving a legacy auto-entities note heals disk without changing editor',
    () async {
      final storage = MemoryVault();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'legacy-entities', name: 'Legacy', path: '/db'),
        storage: storage,
      );
      await waitUntil(() => controller.index != null);
      const legacy =
          '#import "/_system/tylog.typ" as tylog\n\n'
          '#show: tylog.note.with(id: "2026-10-22", title: "Day", kind: "daily")\n'
          '= Day\n\nBody\n\n// tylog:auto-entities\n== Mentions\n'
          '- #tylog.ref-note("alice")[Alice]\n#tylog.tag("design")\n';
      controller.edit(legacy);
      expect(await controller.save(syncAfter: false), isTrue);
      expect(
        await storage.readText(controller.note!),
        contains('tags: ("design",)'),
      );
      expect(
        await storage.readText(controller.note!),
        contains('#tylog.ref-note("alice")[Alice]'),
      );
      expect(
        await storage.readText(controller.note!),
        isNot(contains('tylog:auto-entities')),
      );
      expect(controller.source, legacy);
    },
  );

  test('page creation persists; daily stays in memory until edited', () async {
    final storage = MemoryVault();
    final database = AnthorumDatabase(NativeDatabase.memory());
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
      database: Future.value(database),
      now: () => DateTime(2026, 7, 2, 12),
    );
    addTearDown(controller.dispose);
    addTearDown(database.close);
    await controller.openVault(
      const VaultEntry(id: 'database-create', name: 'Database', path: '/db'),
      storage: storage,
    );
    await waitUntil(() => controller.index != null);

    const template = '_system/templates/project.typ';
    await storage.writeText(
      template,
      '#show: tylog.note.with(id: "template", title: "Template", kind: "note")\n'
      'Template body\n',
    );
    final page = await controller.createPage(
      'Project',
      kind: 'project',
      template: template,
      knownIds: <String>{},
      now: DateTime(2026, 7, 2, 12),
    );
    final daily = await controller.ensureTodayNote(DateTime(2026, 7, 3));

    expect(page, 'notes/Project.typ');
    expect(daily, 'daily/2026/07/2026-07-03.typ');
    final nodes = await database.select(database.nodes).get();
    expect(nodes, hasLength(1));
    final project = nodes.singleWhere((node) => node.type == 'project');
    expect(project.title, 'Project');
    expect(project.content, contains('Template body'));
    expect(
      nodes.any((node) => jsonDecode(node.attributesJson)['path'] == daily),
      isFalse,
    );
    expect(await storage.exists(daily), isFalse);
    expect(await database.select(database.revisions).get(), hasLength(1));
    expect(await storage.exists(controller.note!), isFalse);
    expect(await controller.save(syncAfter: false), isTrue);
    expect(await storage.exists(controller.note!), isFalse);
    controller.edit('${controller.source}First edit');
    expect(await controller.save(syncAfter: false), isTrue);
    expect(await storage.exists(controller.note!), isTrue);
    expect(await database.select(database.revisions).get(), hasLength(2));
  });

  test(
    'first save database failure preserves new note bytes and retry markers',
    () async {
      final storage = MemoryVault();
      final database = AnthorumDatabase(NativeDatabase.memory());
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        database: Future.value(database),
      );
      addTearDown(controller.dispose);
      addTearDown(database.close);
      await controller.openVault(
        const VaultEntry(id: 'database-failure', name: 'Database', path: '/db'),
        storage: storage,
      );
      await waitUntil(() => controller.index != null);
      final path = controller.note!;
      controller.edit('${controller.source}Existing content');
      expect(await storage.exists(path), isFalse);

      await database.customStatement('''
      CREATE TRIGGER reject_note_insert
      BEFORE INSERT ON nodes
      BEGIN SELECT RAISE(ABORT, 'forced database failure'); END
    ''');
      await database.customStatement('''
        CREATE TRIGGER reject_note_outbox
        BEFORE INSERT ON outbox_entries
        BEGIN SELECT RAISE(ABORT, 'forced database failure'); END
      ''');

      controller.edit('${controller.source}\nMust survive\n');
      final saved = await controller.save(syncAfter: false);
      expect(saved, isFalse);

      expect(controller.dirty, isTrue);
      expect(controller.status, contains('Save failed'));
      expect(await storage.readText(path), controller.source);
      expect(controller.vault!.isStaleNote(path), isTrue);
      expect(controller.vault!.isPendingSyncWrite(path), isTrue);
    },
  );

  test(
    'created-note database failure preserves the file and retry markers',
    () async {
      final storage = MemoryVault();
      final database = AnthorumDatabase(NativeDatabase.memory());
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        database: Future.value(database),
      );
      addTearDown(controller.dispose);
      addTearDown(database.close);
      await controller.openVault(
        const VaultEntry(
          id: 'database-create-failure',
          name: 'Database',
          path: '/db',
        ),
        storage: storage,
      );
      await waitUntil(() => controller.index != null);
      final initialNodes = await database.select(database.nodes).get();
      final initialRevisions = await database.select(database.revisions).get();
      await database.customStatement('''
      CREATE TRIGGER reject_created_note
      BEFORE INSERT ON nodes
      BEGIN SELECT RAISE(ABORT, 'forced database failure'); END
    ''');

      await expectLater(
        controller.createPage('No Phantom'),
        throwsA(isA<Exception>()),
      );
      expect(await storage.exists('notes/No Phantom.typ'), isTrue);
      expect(controller.vault!.isStaleNote('notes/No Phantom.typ'), isTrue);
      expect(
        controller.vault!.isPendingSyncWrite('notes/No Phantom.typ'),
        isTrue,
      );
      expect(controller.status, contains('Save failed'));
      expect(await database.select(database.nodes).get(), initialNodes);
      expect(await database.select(database.revisions).get(), initialRevisions);

      await storage.writeText(
        'notes/Existing.typ',
        '#show: tylog.note.with(id: "existing", title: "Existing")\n',
      );
      expect(await controller.createPage('Existing'), 'notes/Existing.typ');
      expect(await storage.exists('notes/Existing.typ'), isTrue);
    },
  );

  test(
    'persistCreatedNote preserves an externally materialized file',
    () async {
      final storage = MemoryVault();
      final database = AnthorumDatabase(NativeDatabase.memory());
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        database: Future.value(database),
      );
      addTearDown(controller.dispose);
      addTearDown(database.close);
      await controller.openVault(
        const VaultEntry(
          id: 'database-import-failure',
          name: 'Database',
          path: '/db',
        ),
        storage: storage,
      );
      await waitUntil(() => controller.index != null);
      final initialNodes = await database.select(database.nodes).get();
      await database.customStatement('''
      CREATE TRIGGER reject_imported_note
      BEFORE INSERT ON nodes
      BEGIN SELECT RAISE(ABORT, 'forced database failure'); END
    ''');
      const path = 'articles/Imported.typ';
      await storage.writeText(
        path,
        '#show: tylog.note.with(id: "imported", title: "Imported")\n',
      );

      await expectLater(
        controller.persistCreatedNote(path),
        throwsA(isA<Exception>()),
      );
      expect(await storage.exists(path), isTrue);
      expect(controller.vault!.isStaleNote(path), isTrue);
      expect(controller.status, contains('Save failed'));
      expect(await database.select(database.nodes).get(), initialNodes);
    },
  );

  test('closed-note mutation uses the same durable persistence path', () async {
    final storage = MemoryVault();
    final database = AnthorumDatabase(NativeDatabase.memory());
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
      database: Future.value(database),
    );
    addTearDown(controller.dispose);
    addTearDown(database.close);
    await controller.openVault(
      const VaultEntry(id: 'database-mutation', name: 'Database', path: '/db'),
      storage: storage,
    );
    await waitUntil(() => controller.index != null);
    const path = 'notes/closed.typ';
    await storage.writeText(
      path,
      '#show: tylog.note.with(id: "closed", title: "Closed")\nBody',
    );

    expect(
      await controller.mutateNote(path, (source) => '$source\nChanged'),
      isTrue,
    );

    final closed = await (database.select(
      database.nodes,
    )..where((node) => node.id.equals('closed'))).getSingle();
    expect(closed.id, 'closed');
    expect(await database.select(database.revisions).get(), hasLength(1));
  });

  test('deleting an untouched starter records a durable tombstone', () async {
    final storage = MemoryVault();
    final database = AnthorumDatabase(NativeDatabase.memory());
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
      database: Future.value(database),
    );
    addTearDown(controller.dispose);
    addTearDown(database.close);
    await controller.openVault(
      const VaultEntry(id: 'database-delete', name: 'Database', path: '/db'),
      storage: storage,
    );
    await waitUntil(() => controller.index != null);
    final path = controller.note!;
    controller.edit(controller.source);
    expect(await controller.save(syncAfter: false), isTrue);

    controller.edit('');
    expect(await controller.save(syncAfter: false), isTrue);

    expect(await storage.exists(path), isFalse);
    final node = (await database.select(database.nodes).get()).singleWhere(
      (value) => jsonDecode(value.attributesJson)['path'] == path,
    );
    expect(node.content, isEmpty);
    expect(jsonDecode(node.attributesJson), contains('deletedAtMs'));
    expect(await database.select(database.revisions).get(), hasLength(2));
  });

  test(
    'explicit note deletion removes the file and records a tombstone',
    () async {
      final storage = MemoryVault();
      final database = AnthorumDatabase(NativeDatabase.memory());
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        database: Future.value(database),
      );
      addTearDown(controller.dispose);
      addTearDown(database.close);
      await controller.openVault(
        const VaultEntry(id: 'database-delete', name: 'Database', path: '/db'),
        storage: storage,
      );
      await waitUntil(() => controller.index != null);
      const path = 'articles/paper.typ';
      await storage.writeText(
        path,
        '#show: tylog.note.with(id: "paper", title: "Paper")\nBody',
      );
      // A real change: an unchanged result writes nothing since W55.T63,
      // and this setup needs the note recorded in the database.
      expect(
        await controller.mutateNote(path, (source) => '$source\n'),
        isTrue,
      );
      await storage.delete(path);

      expect(await controller.deleteNote(path), isTrue);

      expect(await storage.exists(path), isFalse);
      final node = await (database.select(
        database.nodes,
      )..where((table) => table.id.equals('paper'))).getSingle();
      expect(node.content, isEmpty);
      expect(jsonDecode(node.attributesJson), contains('deletedAtMs'));
      expect(await database.select(database.revisions).get(), hasLength(2));
    },
  );

  test(
    'a note read requested before an edit cannot replace even a saved edit',
    () async {
      final storage = _SnapshotReadStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(
          id: 'read-edit',
          name: 'Read edit',
          path: '/read-edit',
        ),
        storage: storage,
      );
      await waitUntil(() => controller.index != null);
      final path = controller.note!;
      await storage.writeText(path, controller.source);
      storage.arm(path);
      final reading = controller.readNoteSnapshot(path);
      await storage.reached.future;
      final edited = '${controller.source}\nzzprobe\n';
      controller.edit(edited);
      await controller.save(syncAfter: false);
      storage.release();
      final snapshot = await reading;
      expect(controller.adoptNoteRead(path, snapshot), isFalse);
      expect(controller.source, edited);
    },
  );

  test('note reads retry when a closed-note mutation overlaps', () async {
    final storage = _SnapshotReadStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'stable-read', name: 'Stable', path: '/stable'),
      storage: storage,
    );
    await waitUntil(() => controller.index != null);
    const path = 'notes/closed.typ';
    await storage.writeText(path, 'before');
    storage.arm(path);

    final reading = controller.readNote(path);
    await storage.reached.future;
    expect(await controller.mutateNote(path, (_) => 'after'), isTrue);
    storage.release();

    expect(await reading, contains('after'));
  });

  test(
    'a save of an older snapshot reports false and keeps the newer edit',
    () async {
      final storage = _GatedWriteStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local box', path: '/not-used'),
        storage: storage,
      );
      await waitUntil(() => controller.index != null);

      controller.edit('#import "/_system/tylog.typ" as tylog\n// first\n');
      storage.armWrite();
      final saving = controller.save(syncAfter: false);
      await storage.gateReached.future;
      controller.edit('#import "/_system/tylog.typ" as tylog\n// second\n');
      controller.cancelPendingWork();
      storage.releaseWrite();

      expect(await saving, isFalse);
      expect(controller.dirty, isTrue);
      expect(controller.source, contains('// second'));
      expect(await storage.readText(controller.note!), contains('// first'));
    },
  );

  test(
    'edit() drives dirtyNotifier without notifying general listeners',
    () async {
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local box', path: '/not-used'),
        storage: MemoryVault(),
      );
      await waitUntil(() => controller.index != null);
      final original = controller.source;

      var notifyCount = 0;
      controller.addListener(() => notifyCount++);
      var dirtyFlips = 0;
      controller.dirtyNotifier.addListener(() => dirtyFlips++);

      controller.edit('$original\nfirst edit\n');
      controller.edit('$original\nsecond edit\n'); // already dirty

      expect(notifyCount, 0, reason: 'keystrokes must not trigger a rebuild');
      expect(
        dirtyFlips,
        1,
        reason: 'only the false->true transition should fire',
      );
    },
  );

  test('shouldRolloverToday detects a calendar day change', () {
    final openedAt = DateTime(2026, 7, 15, 23, 55);
    expect(
      shouldRolloverToday(
        openedAt: openedAt,
        now: DateTime(2026, 7, 15, 23, 59),
      ),
      isFalse,
    );
    expect(
      shouldRolloverToday(openedAt: openedAt, now: DateTime(2026, 7, 16, 0, 1)),
      isTrue,
    );
    expect(
      shouldRolloverToday(
        openedAt: DateTime(2026, 12, 31, 23, 59),
        now: DateTime(2027, 1, 1, 0, 1),
      ),
      isTrue,
    );
  });
}

class _SnapshotReadStorage extends MemoryVault {
  String? _path;
  Completer<void> reached = Completer<void>();
  Completer<void> _release = Completer<void>();

  void arm(String path) {
    _path = path;
    reached = Completer<void>();
    _release = Completer<void>();
  }

  void release() {
    _path = null;
    _release.complete();
  }

  @override
  Future<String> readText(String path) async {
    final result = await super.readText(path);
    if (path == _path) {
      _path = null;
      reached.complete();
      await _release.future;
    }
    return result;
  }
}

/// Fails writes on demand, to prove a lost write is never silent.
class _FailingWriteStorage extends MemoryVault {
  bool failWrites = false;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (failWrites && path.endsWith('.typ')) {
      throw const FileSystemException('disk full');
    }
    return super.writeBytes(path, bytes);
  }
}

class _GatedWriteStorage extends MemoryVault {
  Completer<void> gateReached = Completer<void>();
  Completer<void> _release = Completer<void>();
  var _gateWrite = false;

  void armWrite() {
    gateReached = Completer<void>();
    _release = Completer<void>();
    _gateWrite = true;
  }

  void releaseWrite() {
    _gateWrite = false;
    _release.complete();
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (_gateWrite && path.endsWith('.typ')) {
      _gateWrite = false;
      gateReached.complete();
      await _release.future;
    }
    return super.writeBytes(path, bytes);
  }
}

class _GatedGitHub extends GitHubClient {
  final started = Completer<void>();
  final release = Completer<void>();
  @override
  Future<String> commitSha(String repo, String ref) async {
    started.complete();
    await release.future;
    return 'new';
  }

  @override
  Future<Uint8List> downloadZipball(String repo, String ref) async =>
      Uint8List.fromList(
        ZipEncoder().encode(
          Archive()..addFile(ArchiveFile.string('root/note.typ', 'remote')),
        ),
      );
}
