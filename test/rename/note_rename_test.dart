import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart' show loadSyncConflicts;
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/unsaved_text.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart' show VaultEntry;
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_core/models.dart' show VaultIndex;
import 'package:anthorum_core/storage.dart' show indexDirtyPath;
import 'package:anthorum_core/anthorum_core.dart'
    show Mount, MountSource, loadDecisions, redirectDecisionSource;

import '../support/typst_compile.dart';

class _Workspace extends WorkspaceController {
  _Workspace()
    : super(taskScheduler: TaskScheduler(), reconcileTasks: (_) async {});
  int refreshes = 0;
  @override
  Future<void> refreshIndex({
    bool updateStatus = true,
    bool always = false,
  }) async {
    refreshes++;
  }
}

/// A disk where `Idea.typ` and `idea.typ` are one file.
class _AnyCaseStorage extends LocalVaultStorage {
  _AnyCaseStorage(super.root);
  @override
  Future<bool> exists(String path) async =>
      await super.exists(path) ||
      (await list(
        path: path.substring(0, path.lastIndexOf('/')),
      )).any((entry) => entry.path.toLowerCase() == path.toLowerCase());
}

/// Another program, or a write that does not go through, during a rename.
class _BusyStorage extends LocalVaultStorage {
  _BusyStorage(super.root);
  Future<void> Function(String path)? afterWrite;
  Future<void> Function(String path)? beforeWrite;
  Future<void> Function(String path)? beforeDelete;
  Future<void> Function(String path)? beforeExists;
  String? refused;
  bool Function(String path)? refuses;

  void _check(String path) {
    if (path == refused || (refuses?.call(path) ?? false)) {
      throw FileSystemException('Refused', path);
    }
  }

  @override
  Future<void> writeText(String path, String text) async {
    _check(path);
    await beforeWrite?.call(path);
    await super.writeText(path, text);
    await afterWrite?.call(path);
  }

  @override
  Future<bool> exists(String path) async {
    await beforeExists?.call(path);
    return super.exists(path);
  }

  @override
  Future<void> delete(String path) async {
    await beforeDelete?.call(path);
    await super.delete(path);
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    _check(path);
    await super.writeBytes(path, bytes);
  }
}

void _compile(Directory root, String path) {
  final result = Process.runSync('typst', [
    'compile',
    '--root',
    root.path,
    '${root.path}/$path',
    '${root.path}/out.pdf',
  ]);
  expect(result.exitCode, 0, reason: '${result.stderr}\n$path');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late VaultStorage storage;
  late _Workspace workspace;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('tylog-rename-');
    storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    workspace = _Workspace()..vault = vault;
  });
  tearDown(() async {
    workspace.dispose();
    await root.delete(recursive: true);
  });

  Future<void> seed() async {
    await storage.writeText(
      'notes/old-stem.typ',
      replaceNoteHeader(
        'Body\n',
        const NoteMetadataDraft(
          id: 'stable-id',
          title: 'проаерка',
          aliases: ['old alias'],
          properties: {'custom': 'preserved'},
        ),
      ),
    );
    await storage.writeText(
      'notes/title-ref.typ',
      '#import "/_system/tylog.typ" as tylog\n'
          'Before #tylog.ref-note("проаерка", heading: "Section")[проаерка] after\n'
          '// #tylog.ref-note("проаерка")[проаерка]\n',
    );
    await storage.writeText(
      'notes/stem-ref.typ',
      '#import "/_system/tylog.typ" as tylog\n'
          '#tylog.ref-note("old-stem")[Custom label] and '
          '#tylog.ref-note("old alias")[проаерка]\n',
    );
    await storage.writeText('notes/unrelated.typ', 'Unrelated *bytes*\r\n');
    workspace.index = await scanVaultStorage(storage);
    workspace.linkResolver = LinkResolver(workspace.index!.notes);
  }

  // Most disks hold two names that differ in case as one file.
  test('a rename that only changes case keeps the file', () async {
    await seed();
    await storage.writeText(
      'notes/idea.typ',
      replaceNoteHeader(
        'Body\n',
        const NoteMetadataDraft(id: 'idea-id', title: 'idea'),
      ),
    );
    workspace.vault = Vault.withStorage(_AnyCaseStorage(root));
    workspace.index = await scanVaultStorage(storage);
    workspace.linkResolver = LinkResolver(workspace.index!.notes);
    final result = await workspace.renameNote('notes/idea.typ', 'Idea');
    expect(result.succeeded, isTrue, reason: result.message);
    expect(result.path, 'notes/idea.typ');
    final renamed = scanNote(
      'notes/idea.typ',
      await storage.readText('notes/idea.typ'),
    );
    expect((renamed.title, renamed.id), ('Idea', 'idea-id'));
  });

  test('titles longer than a file name make, rename and tell apart', () async {
    await seed();
    final start = 'Очень длинное название ' * 12;
    final first = await workspace.createPage('$startодин');
    final second = await workspace.createPage('$startдва');
    expect(first, isNot(second));
    workspace.index = await scanVaultStorage(storage);
    workspace.linkResolver = LinkResolver(workspace.index!.notes);
    final result = await workspace.renameNote(
      'notes/old-stem.typ',
      '$startтри',
    );
    expect(result.succeeded, isTrue, reason: result.message);
    for (final (path, end) in [
      (first, 'один'),
      (second, 'два'),
      (result.path!, 'три'),
    ]) {
      final note = scanNote(path, await storage.readText(path));
      expect(note.title, '$start$end');
    }
    expect(await storage.exists('notes/old-stem.typ'), isFalse);
  });

  test('an extension page is neither renamed nor deleted', () async {
    const path = 'ext/pack/page.typ';
    await seed();
    await storage.writeText(
      path,
      replaceNoteHeader(
        'Body\n',
        const NoteMetadataDraft(id: 'pack-page', title: 'Page'),
      ),
    );
    workspace.mounts = [
      Mount(
        id: 'pack',
        name: 'Pack',
        source: MountSource(kind: 'github'),
        push: true,
      ),
    ];
    workspace.index = VaultIndex(
      notesByPath: {path: scanNote(path, await storage.readText(path))},
      backlinksByTarget: {},
    );
    final before = await storage.readText(path);
    final result = await workspace.renameNote(path, 'Other');
    expect(result.failure, RenameNoteFailure.unavailable);
    expect(await workspace.deleteNote(path), isFalse);
    expect(await storage.readText(path), before);
    expect(await storage.exists('ext/pack/Other.typ'), isFalse);
  });

  test('a link in a read-only extension page does not stop a rename', () async {
    await seed();
    const linking = 'ext/pack/page.typ';
    await storage.writeText(
      linking,
      'See #tylog.ref-note("проаерка")[проаерка]\n',
    );
    final before = await storage.readText(linking);
    // The extension page comes before the others.
    workspace.index = VaultIndex(
      notesByPath: {
        linking: scanNote(linking, before),
        ...workspace.index!.notesByPath,
      },
      backlinksByTarget: {
        'notes/old-stem.typ': [
          linking,
          'notes/title-ref.typ',
          'notes/stem-ref.typ',
        ],
      },
    );
    workspace.linkResolver = LinkResolver(workspace.index!.notes);
    final result = await workspace.renameNote('notes/old-stem.typ', 'New');
    expect(result.succeeded, isTrue, reason: result.message);
    expect(await storage.readText(linking), before);
    expect(
      await storage.readText('notes/title-ref.typ'),
      contains('ref-note("New"'),
    );
  });

  test('rename keeps computed values, unknown fields and escapes', () async {
    const header =
        '#import "/_system/tylog.typ" as tylog\n'
        '#show: tylog.note.with(\n'
        '  id: "stable-id", // mine\n'
        '  title: "Old",\n'
        '  cover: image("/assets/a.png"),\n'
        '  properties: (\n'
        '    born: datetime(year: 2026, month: 1, day: 1),\n'
        '    "og:title": "first\\nsecond",\n'
        '  ),\n'
        ')\n\n'
        'mood:: good\n\nBody\n';
    await storage.writeText('notes/Old.typ', header);
    workspace.index = await scanVaultStorage(storage);
    workspace.linkResolver = LinkResolver(workspace.index!.notes);
    final result = await workspace.renameNote('notes/Old.typ', 'New');
    expect(result.succeeded, isTrue, reason: result.message);
    expect(
      await storage.readText(result.path!),
      header.replaceFirst('title: "Old"', 'title: "New"'),
    );
  });

  test(
    'rename preserves identity and surgically rewrites indexed backlinks',
    () async {
      await seed();
      final before = await storage.readBytes('notes/unrelated.typ');
      workspace.replaceNote(
        'notes/title-ref.typ',
        await storage.readText('notes/title-ref.typ'),
      );
      workspace.edit('${workspace.source}Unsaved edit\n');
      const title = 'Проверка "quotes" # [label]';
      final result = await workspace.renameNote(
        'notes/old-stem.typ',
        ' $title ',
      );
      expect(result.succeeded, isTrue, reason: result.message);
      // Windows-forbidden `"` becomes `-` in the file name (W48 safeNoteFileName).
      expect(result.path, 'notes/Проверка -quotes- # [label].typ');
      expect(await storage.exists('notes/old-stem.typ'), isFalse);
      final renamed = scanNote(
        result.path!,
        await storage.readText(result.path!),
      );
      expect(renamed.title, title);
      expect(renamed.id, 'stable-id');
      expect(renamed.aliases, ['old alias']);
      final redirects = (await loadDecisions(
        storage,
      )).where((row) => row.source == redirectDecisionSource);
      expect(redirects, hasLength(2));
      expect(
        redirects.map((row) => (row.item, row.target, row.context)),
        containsAll([
          ('проаерка', 'stable-id', 'rename'),
          ('old-stem', 'stable-id', 'rename'),
        ]),
      );
      expect(renamed.properties['custom'], 'preserved');
      expect(
        await storage.readText('notes/title-ref.typ'),
        '#import "/_system/tylog.typ" as tylog\n'
        'Before #tylog.ref-note("Проверка \\"quotes\\" # [label]", heading: "Section")[Проверка "quotes" \\# \\[label\\]] after\n'
        '// #tylog.ref-note("проаерка")[проаерка]\nUnsaved edit\n',
      );
      final stem = await storage.readText('notes/stem-ref.typ');
      expect(stem, contains('[Custom label]'));
      expect(stem, isNot(contains('"old-stem"')));
      expect(stem, isNot(contains('"old alias"')));
      expect(workspace.source, await storage.readText('notes/title-ref.typ'));
      expect(workspace.dirty, isFalse);
      expect(workspace.savedRevision, workspace.editRevision);
      expect(await storage.readBytes('notes/unrelated.typ'), before);
      expect(workspace.refreshes, greaterThan(0));
      for (final path in [
        result.path!,
        'notes/title-ref.typ',
        'notes/stem-ref.typ',
      ]) {
        _compile(root, path);
      }
      final markers = await storage.list(path: indexDirtyPath);
      expect(markers, isNotEmpty);
    },
  );

  test('renaming the open note keeps its buffer and path consistent', () async {
    await seed();
    workspace.replaceNote(
      'notes/old-stem.typ',
      await storage.readText('notes/old-stem.typ'),
    );
    workspace.edit('${workspace.source}Latest buffer\n');
    final result = await workspace.renameNote(
      'notes/old-stem.typ',
      'Corrected',
    );
    expect(result.succeeded, isTrue);
    expect(workspace.note, 'notes/Corrected.typ');
    expect(workspace.source, await storage.readText(workspace.note!));
    expect(workspace.source, contains('Latest buffer'));
    expect(workspace.dirty, isFalse);
    expect(scanNote(workspace.note!, workspace.source).id, 'stable-id');
    _compile(root, workspace.note!);
  });

  test('rename refuses title and file collisions and invalid titles', () async {
    await seed();
    await storage.writeText(
      'notes/different.typ',
      replaceNoteHeader(
        'Other\n',
        const NoteMetadataDraft(id: 'other', title: 'Taken'),
      ),
    );
    workspace.index = await scanVaultStorage(storage);
    final before = await storage.readBytes('notes/old-stem.typ');
    expect(
      (await workspace.renameNote('notes/old-stem.typ', 'Taken')).failure,
      RenameNoteFailure.collision,
    );
    await storage.writeText('notes/Unindexed.typ', 'Do not overwrite\n');
    expect(
      (await workspace.renameNote('notes/old-stem.typ', 'Unindexed')).failure,
      RenameNoteFailure.collision,
    );
    for (final title in [' ', 'bad/name', r'bad\name', 'bad\nname']) {
      expect(
        (await workspace.renameNote('notes/old-stem.typ', title)).failure,
        RenameNoteFailure.invalidTitle,
      );
    }
    expect(await storage.readBytes('notes/old-stem.typ'), before);
    expect(await storage.readText('notes/Unindexed.typ'), 'Do not overwrite\n');
  });

  Future<_BusyStorage> busy() async {
    await seed();
    final storage = _BusyStorage(root);
    workspace.vault = Vault.withStorage(storage);
    return storage;
  }

  Future<void> append(String path, String text) async {
    final file = File('${root.path}/$path');
    await file.writeAsString(text, mode: FileMode.append);
  }

  for (final open in [false, true]) {
    test(
      'text added from outside during a rename is kept, open: $open',
      () async {
        final busyStorage = await busy();
        const old = 'notes/old-stem.typ';
        if (open) {
          workspace.replaceNote(old, await storage.readText(old));
          workspace.edit('${workspace.source}Typed here\n');
          expect(await workspace.save(syncAfter: false), isTrue);
        }
        var added = false;
        busyStorage.afterWrite = (path) async {
          if (path != 'notes/Corrected.typ' || added) return;
          added = true;
          await append(old, 'Added outside\n');
        };
        final result = await workspace.renameNote(old, 'Corrected');
        expect(result.succeeded, isTrue, reason: result.message);
        expect(await storage.exists(old), isFalse);
        final page = await storage.readText(result.path!);
        if (!open) {
          expect(page, contains('Added outside'));
          return;
        }
        expect(page, contains('Typed here'));
        final conflict = (await loadSyncConflicts(workspace.vault!)).single;
        expect(conflict.path, result.path);
        expect(
          await storage.readText(conflict.remoteSnapshot!),
          contains('Added outside'),
        );
      },
    );
  }

  group('a new title that keeps the file, with text from outside', () {
    const path = 'notes/old-stem.typ';
    late _BusyStorage busyStorage;

    setUp(() async {
      busyStorage = await busy();
      workspace.replaceNote(path, await storage.readText(path));
      workspace.edit('${workspace.source}Typed here\n');
      expect(await workspace.save(syncAfter: false), isTrue);
      await append(path, 'Added outside\n');
    });

    Future<List<String>> copies() async => [
      for (final entry in await storage.list(path: '.anthorum/conflicts'))
        if (!entry.path.endsWith('.json')) await storage.readText(entry.path),
    ];

    test('keeps that text before the page is written', () async {
      List<String>? atWrite;
      busyStorage.afterWrite = (written) async {
        if (written == path) atWrite ??= await copies();
      };
      final result = await workspace.renameNote(path, 'Old-Stem');
      expect(result.succeeded, isTrue, reason: result.message);
      expect(result.path, path);
      expect(atWrite, contains(contains('Added outside')));
      expect(await storage.readText(path), contains('Typed here'));
      final conflict = (await loadSyncConflicts(workspace.vault!)).single;
      expect(
        await storage.readText(conflict.remoteSnapshot!),
        contains('Added outside'),
      );
    });

    test('writes nothing when that text cannot be kept', () async {
      busyStorage.refuses = (written) =>
          written.startsWith('.anthorum/conflicts/');
      final result = await workspace.renameNote(path, 'Old-Stem');
      expect(result.succeeded, isFalse);
      expect(await storage.readText(path), contains('Added outside'));
    });

    test('keeps it also when the conflicts are read meanwhile', () async {
      busyStorage.beforeWrite = (written) async {
        // As a sync or the start screen does; the copy equals the page still.
        if (written == path) await loadSyncConflicts(workspace.vault!);
      };
      final result = await workspace.renameNote(path, 'Old-Stem');
      expect(result.succeeded, isTrue, reason: result.message);
      expect(await copies(), contains(contains('Added outside')));
    });
  });

  test(
    'letters typed while the old file goes are kept in the new one',
    () async {
      final busyStorage = await busy();
      const old = 'notes/old-stem.typ';
      workspace.replaceNote(old, await storage.readText(old));
      var held = '';
      workspace.flushEditor = () {
        final typed = held;
        held = '';
        if (typed.isNotEmpty) workspace.edit('${workspace.source}$typed');
      };
      Future<bool>? autosave;
      busyStorage.beforeDelete = (path) async {
        if (path != old) return;
        workspace.edit('${workspace.source}Typed late\n');
        // What the timer does when it ends now.
        autosave = workspace.save(syncAfter: false);
        held = 'Still in the keyboard\n';
      };
      final result = await workspace.renameNote(old, 'Corrected');
      expect(result.succeeded, isTrue, reason: result.message);
      expect(await autosave, isTrue);
      expect(await workspace.save(syncAfter: false), isTrue);
      expect(await storage.exists(old), isFalse);
      final page = await storage.readText('notes/Corrected.typ');
      expect(page, contains('Typed late\nStill in the keyboard\n'));
      expect(scanNote('notes/Corrected.typ', page).title, 'Corrected');
      expect(workspace.note, 'notes/Corrected.typ');
      expect(workspace.source, page);
      expect(await loadSyncConflicts(workspace.vault!), isEmpty);
    },
  );

  test('text kept under the old name during a rename does not bring the old '
      'page back', () async {
    final busyStorage = await busy();
    final kept = UnsavedTextStore(Directory('${root.path}-kept'));
    addTearDown(() => kept.folder.delete(recursive: true));
    workspace
      ..entry = const VaultEntry(id: 'v', name: 'V', path: '')
      ..unsavedStore = kept;
    const old = 'notes/old-stem.typ';
    workspace.replaceNote(old, await storage.readText(old));
    busyStorage.beforeDelete = (path) async {
      if (path != old) return;
      // The person types on and leaves the app.
      workspace.edit('${workspace.source}Typed late\n');
      expect(workspace.keepUnsaved(), isTrue);
    };
    final result = await workspace.renameNote(old, 'Corrected');
    expect(result.succeeded, isTrue, reason: result.message);
    final (_, page) = (await kept.left('v')).single;
    expect(page.path, 'notes/Corrected.typ');
    expect(page.text, contains('Typed late'));
    expect(await workspace.save(syncAfter: false), isTrue);
    expect(await kept.left('v'), isEmpty);
  });

  test('a rename of the open page waits for the change before it', () async {
    final busyStorage = await busy();
    const old = 'notes/old-stem.typ';
    workspace.replaceNote(old, await storage.readText(old));
    final gate = Completer<void>();
    final written = <String>[];
    busyStorage.beforeWrite = (path) async {
      written.add(path);
      if (path == old) await gate.future;
    };
    final change = workspace.mutateNote(old, (text) => '${text}Added\n');
    final renamed = workspace.renameNote(old, 'Corrected');
    while (!written.contains(old)) {
      await Future<void>.delayed(Duration.zero);
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(written.where((path) => path.contains('renames')), isEmpty);
    gate.complete();
    expect(await change, isTrue);
    expect((await renamed).succeeded, isTrue);
    expect(await storage.readText('notes/Corrected.typ'), contains('Added\n'));
  });

  test('a save that asks for the old file during the rename does not write it '
      'again', () async {
    final busyStorage = await busy();
    const old = 'notes/old-stem.typ';
    workspace.replaceNote(old, await storage.readText(old));
    final gate = Completer<void>();
    busyStorage.beforeExists = (path) async {
      if (path == old) await gate.future;
    };
    // Nothing is typed: it only looks whether the file is there.
    final saving = workspace.save(syncAfter: false);
    busyStorage.beforeExists = null;
    final result = await workspace.renameNote(old, 'Corrected');
    expect(result.succeeded, isTrue, reason: result.message);
    gate.complete();
    await saving;
    expect(await storage.exists(old), isFalse);
  });

  test('a page that never stops changing keeps its name', () async {
    final busyStorage = await busy();
    const old = 'notes/old-stem.typ';
    var lines = 0;
    busyStorage.afterWrite = (path) async {
      if (path == 'notes/Corrected.typ') await append(old, 'line ${lines++}\n');
    };
    final result = await workspace.renameNote(old, 'Corrected');
    expect(result.failure, RenameNoteFailure.writeFailed);
    expect(await storage.exists('notes/Corrected.typ'), isFalse);
    expect(await storage.readText(old), contains('line ${lines - 1}\n'));
  });

  test('a failed rename leaves no page name in the app log', () async {
    final busyStorage = await busy();
    final log = AppLog.instance = AppLog(File('${root.path}/app.log'));
    addTearDown(() => AppLog.instance = null);
    busyStorage.afterWrite = (path) async {
      if (path == 'notes/Corrected.typ') {
        throw FileSystemException('Cannot write file', '${root.path}/$path');
      }
    };
    final result = await workspace.renameNote('notes/old-stem.typ', 'Corrected');
    expect(result.failure, RenameNoteFailure.writeFailed);
    await log.record('end', 'end', null);
    final written = await log.file.readAsString();
    expect(written, contains('Cannot write file'));
    expect(written, isNot(contains('Corrected.typ')));
  });

  for (final late in [false, true]) {
    test('a page that takes the name meanwhile is kept, late: $late', () async {
      final busyStorage = await busy();
      const old = 'notes/old-stem.typ', taken = 'notes/Corrected.typ';
      var done = false;
      busyStorage.afterWrite = (path) async {
        // Before the page gets there, or once it is there and the old file
        // has changed, so the rename writes a second time.
        if (done || (late ? path != taken : !path.contains('rename'))) return;
        done = true;
        await File('${root.path}/$taken').writeAsString('Of a sync\n');
        if (late) await append(old, 'Added\n');
      };
      final before = await storage.readText(old);
      final result = await workspace.renameNote(old, 'Corrected');
      expect(done, isTrue);
      expect(result.failure, RenameNoteFailure.collision);
      expect(await storage.readText(taken), 'Of a sync\n');
      expect(await storage.readText(old), late ? '${before}Added\n' : before);
    });
  }

  test(
    'giving a rename up leaves the page another program put there',
    () async {
      final busyStorage = await busy();
      const old = 'notes/old-stem.typ', taken = 'notes/Corrected.typ';
      var writes = 0;
      busyStorage.afterWrite = (path) async {
        if (path != taken) return;
        await append(old, 'line ${writes++}\n');
        if (writes == 20) {
          await File('${root.path}/$taken').writeAsString('Of a sync\n');
        }
      };
      final result = await workspace.renameNote(old, 'Corrected');
      expect(result.succeeded, isFalse);
      expect(await storage.readText(taken), 'Of a sync\n');
      expect(await storage.readText(old), contains('line 19\n'));
    },
  );

  test('old links still open when a rename stops half way', () async {
    final busyStorage = await busy();
    busyStorage.refused = 'notes/title-ref.typ';
    final result = await workspace.renameNote(
      'notes/old-stem.typ',
      'Corrected',
    );
    expect(result.failure, RenameNoteFailure.writeFailed);
    final redirects = (await loadDecisions(
      storage,
    )).where((row) => row.source == redirectDecisionSource);
    expect(redirects.map((row) => (row.item, row.target)), {
      ('проаерка', 'stable-id'),
      ('old-stem', 'stable-id'),
    });
    workspace.index = await scanVaultStorage(storage);
    for (final old in ['проаерка', 'old-stem']) {
      final page = await workspace.existingPage(old);
      expect(page?.path, 'notes/Corrected.typ');
    }
    expect(await workspace.existingPage('never a page'), isNull);
  });

  group('links by title', () {
    testWidgets('follow a renamed note', (tester) async {
      late List<String> changedNotes;
      await tester.runAsync(() async {
        final old = replaceNoteHeader(
          'Old body\n',
          const NoteMetadataDraft(
            id: 'renamed-id',
            title: 'Old Name',
            kind: 'organization',
          ),
        );
        await storage.writeText('notes/old.typ', old);
        final a =
            '#import "/_system/tylog.typ" as tylog\n'
            '#show: tylog.note.with(id: "a", title: "A", kind: "note")\n'
            'See [[Old Name]] and [[Old Name|the lab]].\n';
        final b = replaceNoteHeader(
          'B body\n',
          const NoteMetadataDraft(
            id: 'b',
            title: 'B',
            kind: 'note',
            properties: {
              'organization': ['[[Old Name]]'],
            },
          ),
        );
        final c = replaceNoteHeader(
          'C body\n',
          const NoteMetadataDraft(
            id: 'c',
            title: 'C',
            kind: 'note',
            properties: {
              'part_of': ['Old Name'],
            },
          ),
        );
        final d = replaceNoteHeader(
          'D body\n',
          const NoteMetadataDraft(
            id: 'd',
            title: 'D',
            kind: 'note',
            properties: {
              'part_of': ['renamed-id'],
              'organization': ['[[renamed-id|Old Name]]'],
            },
          ),
        );
        final e =
            '#import "/_system/tylog.typ" as tylog\n'
            '#show: tylog.note.with(id: "e", title: "E", kind: "note")\n'
            '`[[Old Name]]`\n';
        await storage.writeText('notes/a.typ', a);
        await storage.writeText('notes/b.typ', b);
        await storage.writeText('notes/c.typ', c);
        await storage.writeText('notes/d.typ', d);
        await storage.writeText('notes/e.typ', e);
        workspace.index = await scanVaultStorage(storage);

        final result = await workspace.renameNote('notes/old.typ', 'New Name');
        expect(result.succeeded, isTrue, reason: result.message);

        final afterA = await storage.readText('notes/a.typ');
        final afterB = await storage.readText('notes/b.typ');
        final afterC = await storage.readText('notes/c.typ');
        final afterD = await storage.readText('notes/d.typ');
        final afterE = await storage.readText('notes/e.typ');
        expect(afterA, contains('See [[New Name]] and [[New Name|the lab]].'));
        expect(scanNote('notes/b.typ', afterB).properties['organization'], [
          '[[New Name]]',
        ]);
        final scannedC = scanNote('notes/c.typ', afterC);
        expect(scannedC.partOf, contains('renamed-id'));
        expect(afterC, contains('"part_of": ("renamed-id",)'));
        expect(afterC, isNot(contains('Old Name')));
        expect(afterD, d);
        expect(afterE, e);
        changedNotes = [afterA, afterB, afterC];

        final index = await scanVaultStorage(storage, force: true);
        expect(resolveLinkPath(index, 'New Name'), result.path);
        expect(resolveLinkPath(index, 'renamed-id'), result.path);
      });
      for (final changed in changedNotes) {
        await expectTypstCompiles(tester, changed);
      }
    });

    testWidgets('an alias link stays as written', (tester) async {
      await tester.runAsync(() async {
        final old = replaceNoteHeader(
          'Old body\n',
          const NoteMetadataDraft(
            id: 'renamed-id',
            title: 'Old Name',
            kind: 'organization',
            aliases: ['ON'],
          ),
        );
        final a =
            '#import "/_system/tylog.typ" as tylog\n'
            '#show: tylog.note.with(id: "a", title: "A", kind: "note")\n'
            'See [[ON]] and [[Old Name]].\n';
        final c = replaceNoteHeader(
          'C body\n',
          const NoteMetadataDraft(
            id: 'c',
            title: 'C',
            kind: 'note',
            properties: {
              'part_of': ['ON'],
            },
          ),
        );
        await storage.writeText('notes/old.typ', old);
        await storage.writeText('notes/a.typ', a);
        await storage.writeText('notes/c.typ', c);
        workspace.index = await scanVaultStorage(storage);

        final result = await workspace.renameNote('notes/old.typ', 'New Name');
        expect(result.succeeded, isTrue, reason: result.message);

        expect(
          await storage.readText('notes/a.typ'),
          a.replaceFirst('[[Old Name]]', '[[New Name]]'),
        );
        expect(await storage.readText('notes/c.typ'), c);
        final index = await scanVaultStorage(storage, force: true);
        expect(resolveLinkPath(index, 'ON'), result.path);
      });
    });
  });
}
