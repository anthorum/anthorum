import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/unsaved_text.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/vault_watcher.dart';
import 'package:anthorum/widgets/recently_deleted_page.dart';
import 'package:anthorum/workspace_controller.dart';

import '../support/memory_vault.dart';
import '../support/scan_inspector.dart';
import '../support/temp_dir.dart';

String _note(String id, [String body = 'body']) =>
    '#import "/_system/tylog.typ" as tylog\n'
    '#show: tylog.note.with(id: "$id", title: "$id", kind: "note")\n\n$body\n';

Future<void> _until(bool Function() done, {int tries = 600}) async {
  for (var i = 0; !done() && i < tries; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// Another program deletes [gone] just when it is read.
class _GoneWhileRead extends MemoryVault {
  _GoneWhileRead(this.gone);
  final String gone;

  @override
  Future<Uint8List> readBytes(String path) async {
    if (path == gone) await delete(path);
    if (!files.containsKey(path)) {
      throw PathNotFoundException(path, const OSError('gone', 2));
    }
    return super.readBytes(path);
  }
}

/// A shared folder whose writes wait for a sync that never lets them through.
class _StuckStorage extends LocalVaultStorage {
  _StuckStorage(super.root);
  bool stuck = false;

  /// It stands for the process that was closed: the next one, in this same
  /// test, does not wait for its writes.
  @override
  String get syncIdentity => '${super.syncIdentity}/.';

  @override
  Future<void> writeBytes(String path, List<int> bytes) =>
      stuck ? Completer<void>().future : super.writeBytes(path, bytes);

  @override
  Future<void> writeText(String path, String text) =>
      stuck ? Completer<void>().future : super.writeText(path, text);
}

class _ReadOnlyFolderStorage extends LocalVaultStorage {
  _ReadOnlyFolderStorage(super.root);

  @override
  Future<void> writeText(String path, String text) =>
      path.startsWith('notes/za/')
      ? Future.error(const FileSystemException('read-only folder'))
      : super.writeText(path, text);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (recursive, linked) in [
    (true, false),
    (false, false),
    (true, true),
    (false, true),
  ]) {
    test('watcher reports notes written outside the app '
        '(${recursive ? 'recursive' : 'per folder'}'
        '${linked ? ', through a linked folder' : ''})', () async {
      if (recursive && Platform.isLinux) return; // inotify has no recursion
      if (linked && Platform.isWindows) return; // links need extra rights
      final temp = await Directory.systemTemp.createTemp('tylog-watch-');
      addTearDown(() => deleteTempDir(temp));
      final real = Directory('${temp.path}/vault');
      await Directory('${real.path}/notes/2026').create(recursive: true);
      var root = real;
      if (linked) {
        await Link('${temp.path}/link').create(real.path);
        root = Directory('${temp.path}/link');
      }
      final batches = <Set<String>>[];
      bool seen(String path) => batches.any((batch) => batch.contains(path));
      final watcher = VaultWatcher.start(
        root,
        batches.add,
        debounce: const Duration(milliseconds: 100),
        recursive: recursive,
      )!;
      addTearDown(watcher.close);
      await Future<void>.delayed(const Duration(milliseconds: 200));

      await File('${real.path}/notes/2026/a.typ').writeAsString(_note('a'));
      // The app's own caches and other file types never count.
      await Directory('${real.path}/.anthorum').create();
      await File('${real.path}/.anthorum/cache.typ').writeAsString('x');
      await Directory('${real.path}/_system').create();
      await File('${real.path}/_system/index.typ').writeAsString('x');
      await File('${real.path}/notes/readme.txt').writeAsString('x');
      // Wait for the note itself: macOS also reports folders made just before
      // the watch started, and those can fill the first batch.
      await _until(() => seen('notes/2026/a.typ'));
      expect(batches.expand((b) => b), contains('notes/2026/a.typ'));
      // Time for the files that must not count to show up, if they did.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(
        batches
            .expand((b) => b)
            .where((p) => p != 'notes' && !p.startsWith('notes/2026')),
        isEmpty,
      );

      // A folder made after the watch started is watched too.
      batches.clear();
      await Directory('${real.path}/work-log/12').create(recursive: true);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await File('${real.path}/work-log/12/b.typ').writeAsString(_note('b'));
      await _until(() => seen('work-log/12/b.typ'));
      expect(batches.expand((b) => b), contains('work-log/12/b.typ'));

      batches.clear();
      await File('${real.path}/notes/2026/a.typ').delete();
      await _until(() => seen('notes/2026/a.typ'));
      expect(batches.expand((b) => b), contains('notes/2026/a.typ'));
    });
  }

  test('a folder that can not be read costs only itself', () async {
    final temp = await Directory.systemTemp.createTemp('anthorum-watch-');
    addTearDown(() => deleteTempDir(temp));
    for (final name in ['a', 'locked/below', 'z']) {
      await Directory('${temp.path}/$name').create(recursive: true);
    }
    final locked = '${temp.path}/locked';
    await Process.run('chmod', ['0', locked]);
    addTearDown(() => Process.run('chmod', ['755', locked]));
    final batches = <Set<String>>[];
    final watcher = VaultWatcher.start(
      temp,
      batches.add,
      debounce: const Duration(milliseconds: 50),
      recursive: false,
    );
    expect(watcher, isNotNull);
    addTearDown(watcher!.close);
    await watcher.ready;
    await File('${temp.path}/z/new.typ').writeAsString(_note('new'));
    await _until(() => batches.any((batch) => batch.contains('z/new.typ')));
    expect(batches.expand((batch) => batch), contains('z/new.typ'));
  }, skip: Platform.isWindows);

  test('relative ignores dot folders and _system', () async {
    final root = await Directory.systemTemp.createTemp('tylog-watch-rel-');
    addTearDown(() => deleteTempDir(root));
    final watcher = VaultWatcher.start(root, (_) {}, recursive: false)!;
    addTearDown(watcher.close);
    final sep = Platform.pathSeparator;
    expect(
      watcher.relative('${watcher.root.path}${sep}notes${sep}a.typ'),
      'notes/a.typ',
    );
    expect(watcher.relative('${watcher.root.path}$sep.git${sep}x'), isNull);
    expect(
      watcher.relative('${watcher.root.path}${sep}_system${sep}x.typ'),
      isNull,
    );
    expect(watcher.relative('/elsewhere/a.typ'), isNull);
  });

  group('controller', () {
    late Directory root;
    late WorkspaceController controller;
    var ahead = Duration.zero;

    setUp(() async {
      ahead = Duration.zero;
      root = await Directory.systemTemp.createTemp('tylog-external-');
      final database = AnthorumDatabase(NativeDatabase.memory());
      controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        database: Future.value(database),
        unsavedFolder: Directory('${root.path}-unsaved'),
        now: () => DateTime.now().add(ahead),
      );
      addTearDown(() async {
        controller.dispose();
        await deleteTempDir(Directory('${root.path}-unsaved'));
        await database.close();
        await deleteTempDir(root);
      });
    });

    Future<void> open({bool watch = false}) async {
      controller.watchVaultFolder = watch;
      await controller.openVault(
        VaultEntry(id: 'ext', name: 'Ext', path: root.path),
        storage: LocalVaultStorage(root),
      );
      await _until(() => controller.index != null);
    }

    bool has(String id) => controller.index!.notes.any((note) => note.id == id);

    test('a note another tool writes appears without a focus change', () async {
      await open(watch: true);
      expect(controller.watchingVault, isTrue);
      await Directory('${root.path}/notes').create(recursive: true);
      await File(
        '${root.path}/notes/claude-log.typ',
      ).writeAsString(_note('claude-log'));
      await _until(() => has('claude-log'), tries: 1000);
      expect(has('claude-log'), isTrue);

      await File('${root.path}/notes/claude-log.typ').delete();
      await _until(() => !has('claude-log'), tries: 1000);
      expect(has('claude-log'), isFalse);
    });

    test('the open note reloads when edited outside and clean', () async {
      await open();
      final path = controller.note!;
      await File('${root.path}/$path').parent.create(recursive: true);
      await File('${root.path}/$path').writeAsString('edited elsewhere\n');
      var notified = 0;
      controller.addListener(() => notified++);
      await controller.applyExternalChanges({path});
      expect(controller.source, 'edited elsewhere\n');
      expect(notified, greaterThan(0));
    });

    test('the open page takes the text a put back wrote into it', () async {
      await open();
      final path = controller.note!;
      await File('${root.path}/$path').parent.create(recursive: true);
      await File('${root.path}/$path').writeAsString('both texts\n');
      await showThingBack(controller, [path]);
      expect(controller.source, 'both texts\n');
    });

    group('the open page is deleted elsewhere:', () {
      const path = 'notes/trip.typ';
      late File file;
      late List<String> left;

      Future<void> openTrip() async {
        await open();
        file = File('${root.path}/$path');
        await file.parent.create(recursive: true);
        await file.writeAsString(_note('trip'));
        controller.replaceNote(path, _note('trip'));
        left = [];
        controller.onPageGone = (path, movedTo) {
          left.add(path);
          if (movedTo != null) left.add(movedTo);
        };
      }

      test('it closes, so typing writes no new page there', () async {
        await openTrip();
        await file.delete();
        await controller.applyExternalChanges({path});
        expect(left, [path]);
        expect(controller.note, isNull);
        controller.edit('typed');
        await controller.save(syncAfter: false);
        expect(await file.exists(), isFalse);
      });

      test('renamed there, it opens under its new name', () async {
        await openTrip();
        await file.rename('${root.path}/notes/Bergen.typ');
        await File(
          '${root.path}/notes/new.typ',
        ).writeAsString(_note('another'));
        await controller.applyExternalChanges({path});
        expect(left, [path, 'notes/Bergen.typ']);
      });

      test('it closes when the file goes while it is being read', () async {
        await openTrip();
        final storage = _GoneWhileRead(path);
        await storage.writeText(Vault.settingsPath, '{}');
        await storage.writeText(path, _note('trip', 'theirs'));
        controller.vault = Vault.withStorage(storage);
        await controller.applyExternalChanges({path});
        expect(left, [path]);
      });

      test('it stays while it holds unsaved words', () async {
        await openTrip();
        controller.edit(_note('trip', 'just typed'));
        await file.delete();
        await controller.applyExternalChanges({path});
        expect(left, isEmpty);
        expect(controller.source, contains('just typed'));
      });

      test('it stays when the editor still holds a word back', () async {
        await openTrip();
        await file.delete();
        // Typed while the folder is read: only the second look finds it.
        var looks = 0;
        controller.flushEditor = () {
          if (++looks == 2) controller.edit(_note('trip', 'just typed'));
        };
        await controller.applyExternalChanges({path});
        expect(left, isEmpty);
        expect(controller.source, contains('just typed'));
      });

      test('it stays when the whole folder is out of reach', () async {
        await openTrip();
        await file.delete();
        await File('${root.path}/${Vault.settingsPath}').delete();
        await controller.applyExternalChanges({path});
        expect(left, isEmpty);
        expect(controller.note, path);
      });
    });

    test('unsaved edits in the open note are kept', () async {
      await open();
      final path = controller.note!;
      controller.edit('typing\n');
      await File('${root.path}/$path').parent.create(recursive: true);
      await File('${root.path}/$path').writeAsString('edited elsewhere\n');
      await controller.applyExternalChanges({path});
      expect(controller.source, 'typing\n');
    });

    test('typing and an outside change in a table both stay', () async {
      await open();
      final path = controller.note!;
      final file = File('${root.path}/$path');
      await file.parent.create(recursive: true);
      await file.writeAsString('Head\n\n#table(columns: 1, [one])\n');
      await controller.applyExternalChanges({path});
      controller.edit('Head typed\n\n#table(columns: 1, [one])\n');
      await file.writeAsString('Head\n\n#table(columns: 1, [two])\n');
      await controller.applyExternalChanges({path});
      expect(await controller.save(syncAfter: false), isTrue);
      expect(await file.readAsString(), contains('Head typed'));
      final kept = [
        await for (final entry in Directory(
          '${root.path}/.anthorum/conflicts',
        ).list(recursive: true))
          if (entry is File) await entry.readAsString(),
      ];
      expect(kept.join(), contains('[two]'));
    });

    test('what the editor still holds back is kept too', () async {
      await open();
      final path = controller.note!;
      controller.edit(_note('today', 'mine'));
      await controller.save(syncAfter: false);
      controller.flushEditor = () {
        controller.flushEditor = null;
        controller.edit(_note('today', 'mine, just typed'));
      };
      await File('${root.path}/$path').writeAsString(_note('today', 'theirs'));
      await controller.applyExternalChanges({path});
      expect(controller.source, contains('mine, just typed'));
      await controller.save(syncAfter: false);
      expect(
        await File('${root.path}/$path').readAsString(),
        contains('mine, just typed'),
      );
      expect(
        await File(
          '${root.path}/${controller.syncConflicts.single.remoteSnapshot}',
        ).readAsString(),
        contains('theirs'),
      );
    });

    test('a change by the app itself keeps what is held back', () async {
      await open();
      final path = controller.note!;
      controller.edit(_note('today', 'mine'));
      controller.flushEditor = () {
        controller.flushEditor = null;
        controller.edit(_note('today', 'mine, just typed'));
      };
      await controller.mutateNote(path, (source) => '$source// added\n');
      expect(
        await File('${root.path}/$path').readAsString(),
        allOf(contains('mine, just typed'), contains('// added')),
      );
    });

    test('typing over a page another tool just changed keeps both', () async {
      await open();
      final path = controller.note!;
      controller.edit(_note('today', 'mine'));
      await controller.save(syncAfter: false);
      controller.edit(_note('today', 'mine, more'));
      await File('${root.path}/$path').writeAsString(_note('today', 'theirs'));
      expect(await controller.save(syncAfter: false), isTrue);
      expect(
        await File('${root.path}/$path').readAsString(),
        contains('mine, more'),
      );
      final conflict = controller.syncConflicts.single;
      expect(conflict.path, path);
      expect(
        await File('${root.path}/${conflict.remoteSnapshot}').readAsString(),
        contains('theirs'),
      );

      // The app's own saves are no conflict.
      controller.edit(_note('today', 'mine, most'));
      await controller.save(syncAfter: false);
      controller.edit(_note('today', 'mine, all'));
      await controller.save(syncAfter: false);
      expect(controller.syncConflicts, hasLength(1));
      expect(controller.syncConflicts.single.id, conflict.id);
    });

    test('a page without the import line makes no conflict', () async {
      await open();
      final path = controller.note!;
      String text(String body) =>
          _note('today', body).replaceFirst(RegExp('#import[^\n]*\n+'), '');
      for (final body in ['one', 'two', 'three']) {
        controller.edit(text(body));
        await controller.save(syncAfter: false);
      }
      expect(controller.syncConflicts, isEmpty);
      expect(
        await File('${root.path}/$path').readAsString(),
        allOf(startsWith('#import'), contains('three')),
      );
    });

    group('the app is closed before the vault takes the text', () {
      Directory unsaved() => Directory('${root.path}-unsaved');

      /// Types, leaves the app and is closed while the save waits for a sync.
      Future<String> closedWhileWaiting() async {
        await open();
        final path = controller.note!;
        controller.edit(_note('today', 'before'));
        await controller.save(syncAfter: false);
        final storage = _StuckStorage(root);
        await controller.openVault(
          VaultEntry(id: 'ext', name: 'Ext', path: root.path),
          storage: storage,
        );
        storage.stuck = true;
        controller.edit(_note('today', 'the last word'));
        controller.keepUnsaved();
        unawaited(controller.save(syncAfter: false));
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(
          await File('${root.path}/$path').readAsString(),
          contains('before'),
        );
        expect(unsaved().listSync(), hasLength(1));
        return path;
      }

      Future<void> startAgain() async {
        final database = AnthorumDatabase(NativeDatabase.memory());
        final next = WorkspaceController(
          taskScheduler: TaskScheduler(),
          inspector: ScanInspector(),
          reconcileTasks: (_) async {},
          database: Future.value(database),
          unsavedFolder: unsaved(),
        );
        addTearDown(database.close);
        final old = controller;
        addTearDown(old.dispose);
        controller = next;
        await open();
      }

      test(
        'a refused save is kept as well, with what was typed after it',
        () async {
          await open();
          final storage = _RefusingStorage(root);
          await controller.openVault(
            VaultEntry(id: 'ext', name: 'Ext', path: root.path),
            storage: storage,
          );
          storage.refuse = true;
          for (final body in ['the first word', 'the last word']) {
            controller.edit(_note('today', body));
            expect(await controller.save(syncAfter: false), isFalse);
          }
          // Killed here: nothing told the app that it ends.
          await startAgain();
          expect(controller.source, contains('the last word'));
          expect(unsaved().listSync(), isEmpty);
        },
      );

      test(
        'a save that works after a refused one leaves nothing kept',
        () async {
          await open();
          final storage = _RefusingStorage(root);
          await controller.openVault(
            VaultEntry(id: 'ext', name: 'Ext', path: root.path),
            storage: storage,
          );
          storage.refuse = true;
          controller.edit(_note('today', 'the last word'));
          expect(await controller.save(syncAfter: false), isFalse);
          expect(unsaved().listSync(), hasLength(1));
          storage.refuse = false;
          expect(await controller.save(syncAfter: false), isTrue);
          expect(unsaved().listSync(), isEmpty);
        },
      );

      test('the next start brings it back', () async {
        final path = await closedWhileWaiting();
        await startAgain();
        expect(controller.source, contains('the last word'));
        expect(
          await File('${root.path}/$path').readAsString(),
          contains('the last word'),
        );
        expect(controller.syncConflicts, isEmpty);
        expect(unsaved().listSync(), isEmpty);
      });

      test(
        'a page changed meanwhile stays, the typed text is a conflict',
        () async {
          final path = await closedWhileWaiting();
          await File(
            '${root.path}/$path',
          ).writeAsString(_note('today', 'from the other device'));
          final newer = await File('${root.path}/$path').readAsString();
          await startAgain();
          expect(controller.source, newer);
          expect(await File('${root.path}/$path').readAsString(), newer);
          final conflict = controller.syncConflicts.single;
          expect(conflict.unsaved, isTrue);
          expect(
            await controller.vault!.storage.readText(conflict.remoteSnapshot!),
            contains('the last word'),
          );
          expect(unsaved().listSync(), isEmpty);
          // The typed text can still be chosen.
          await controller.resolveConflict(
            conflict,
            SyncConflictResolution.keepRemote,
          );
          expect(
            await File('${root.path}/$path').readAsString(),
            contains('the last word'),
          );
          expect(controller.syncConflicts, isEmpty);
        },
      );

      test('a second change keeps the first one in the conflict', () async {
        await open();
        final path = controller.note!;
        final file = File('${root.path}/$path');
        controller.edit(_note('today', 'before'));
        await controller.save(syncAfter: false);
        for (final (mine, other) in [('one', 'first'), ('two', 'second')]) {
          controller.edit(_note('today', mine));
          await file.writeAsString(_note('today', 'the $other change'));
          await controller.save(syncAfter: false);
        }
        final conflict = controller.syncConflicts.single;
        final kept = await controller.vault!.storage.readText(
          conflict.remoteSnapshot!,
        );
        expect(kept, contains('the first change'));
        expect(kept, contains('the second change'));
        expect('#show: tylog.note'.allMatches(kept), hasLength(1));
        expect(await file.readAsString(), contains('two'));
      });

      test('that conflict is decided without a server', () async {
        for (final (resolution, merged, expected) in [
          (SyncConflictResolution.keepLocal, null, 'the last word'),
          (SyncConflictResolution.keepRemote, null, 'from the other app'),
          (SyncConflictResolution.merge, _note('today', 'both'), 'both'),
        ]) {
          await open();
          final path = controller.note!;
          controller.edit(_note('today', 'before'));
          await controller.save(syncAfter: false);
          controller.edit(_note('today', 'the last word'));
          await File(
            '${root.path}/$path',
          ).writeAsString(_note('today', 'from the other app'));
          await controller.save(syncAfter: false);
          final conflict = controller.syncConflicts.single;
          expect(
            await controller.resolveConflict(
              conflict,
              resolution,
              mergedText: merged,
            ),
            isTrue,
          );
          expect(controller.syncConflicts, isEmpty);
          expect(controller.source, contains(expected));
          expect(
            await File('${root.path}/$path').readAsString(),
            contains(expected),
          );
        }
      });

      test(
        'a page that cannot be written does not hold back the others',
        () async {
          await open();
          for (final folder in ['za', 'zb']) {
            await File(
              '${root.path}/notes/$folder/page.typ',
            ).create(recursive: true);
            await File(
              '${root.path}/notes/$folder/page.typ',
            ).writeAsString(_note(folder, 'before'));
            // A store of its own: the kept texts come back in this order.
            UnsavedTextStore(unsaved()).keep('ext', (
              path: 'notes/$folder/page.typ',
              text: _note(folder, 'typed in $folder'),
              known: [_note(folder, 'before')],
            ));
          }
          await controller.openVault(
            VaultEntry(id: 'ext', name: 'Ext', path: root.path),
            storage: _ReadOnlyFolderStorage(root),
          );
          await _until(() => controller.index != null);
          expect(controller.status, isNot(startsWith('Open failed')));
          expect(
            await File('${root.path}/notes/zb/page.typ').readAsString(),
            contains('typed in zb'),
          );
          expect(unsaved().listSync(), hasLength(1));
          expect(
            controller.syncError,
            'Not written yet: notes/za/page.typ. '
            'The typed text is kept for the next start.',
          );
        },
      );

      test('a finished save leaves nothing behind', () async {
        await open();
        controller.edit(_note('today', 'saved'));
        controller.keepUnsaved();
        expect(unsaved().listSync(), hasLength(1));
        await controller.save(syncAfter: false);
        expect(unsaved().listSync(), isEmpty);
        // Nothing new: nothing to keep.
        controller.keepUnsaved();
        expect(unsaved().listSync(), isEmpty);
      });
    });

    test('saves asked for together write once, so what a sync brings after '
        'the first stays', () async {
      final storage = _CountingStorage(root);
      await controller.openVault(
        VaultEntry(id: 'ext', name: 'Ext', path: root.path),
        storage: storage,
      );
      await _until(() => controller.index != null);
      final path = controller.note!;
      controller.edit(_note('today', 'mine'));
      // The autosave, "inactive" and "paused", as when the app is left.
      final saves = [
        for (var i = 0; i < 3; i++) controller.save(syncAfter: false),
      ];
      expect(await Future.wait(saves), [true, true, true]);
      expect(storage.writes[path], 1);
      expect(controller.dirty, isFalse);

      // New text is a new write.
      controller.edit(_note('today', 'more'));
      final first = controller.save(syncAfter: false);
      controller.edit(_note('today', 'most'));
      await Future.wait([first, controller.save(syncAfter: false)]);
      expect(storage.writes[path], 3);
      expect(await File('${root.path}/$path').readAsString(), contains('most'));
    });

    test("the app's own save does not trigger a rescan", () async {
      await open();
      await controller.refreshIndex(always: true, updateStatus: false);
      final path = controller.note!;
      controller.edit(_note('today', 'mine'));
      await controller.save(syncAfter: false);
      final passes = controller.scanPasses;
      await controller.applyExternalChanges({path});
      expect(controller.scanPasses, passes);
    });

    test('on a slow vault, changes from elsewhere wait for one shared pass; '
        'the user\'s own save does not', () async {
      await open();
      await controller.refreshIndex(always: true, updateStatus: false);
      await controller.scanWhenRested();
      final passes = controller.scanPasses;
      controller.lastScanTook = const Duration(seconds: 20);
      await File('${root.path}/notes/one.typ').create(recursive: true);
      await controller.applyExternalChanges({'notes/one.typ'});
      await controller.applyExternalChanges({'notes/one.typ'});
      expect(controller.scanPasses, passes);

      controller.edit(_note('today', 'mine'));
      await controller.save(syncAfter: false);
      await controller.scanWhenRested();
      expect(controller.scanPasses, passes + 1);
      expect(controller.index!.notesByPath, contains('notes/one.typ'));
    });

    test(
      'the first change from elsewhere after the start waits for no rest',
      () async {
        await open();
        await controller.refreshIndex(always: true, updateStatus: false);
        controller.lastScanTook = const Duration(seconds: 20);
        await File('${root.path}/notes/one.typ').create(recursive: true);
        await controller.applyExternalChanges({'notes/one.typ'});
        expect(controller.index!.notesByPath, contains('notes/one.typ'));
      },
    );

    test('a waiting pass runs once the rest is over', () async {
      await open();
      await controller.refreshIndex(always: true, updateStatus: false);
      await controller.scanWhenRested();
      final passes = controller.scanPasses;
      controller.lastScanTook = const Duration(seconds: 2);
      // The rest is four times the pass: eight seconds, seven of them gone.
      ahead = const Duration(seconds: 7);
      await controller.scanWhenRested();
      expect(controller.scanPasses, passes);
      final waited = Stopwatch()..start();
      while (controller.scanPasses == passes &&
          waited.elapsed < const Duration(seconds: 10)) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(controller.scanPasses, passes + 1);
    });

    test('closing the vault stops the watch', () async {
      await open(watch: true);
      expect(controller.watchingVault, isTrue);
      controller.close('closed');
      expect(controller.watchingVault, isFalse);
    });
  });
}

class _CountingStorage extends LocalVaultStorage {
  _CountingStorage(super.root);

  final writes = <String, int>{};

  @override
  Future<void> writeText(String path, String text) {
    writes.update(path, (n) => n + 1, ifAbsent: () => 1);
    return super.writeText(path, text);
  }
}

/// A vault whose pages can't be written: a read-only folder, a full disk.
class _RefusingStorage extends LocalVaultStorage {
  _RefusingStorage(super.root);
  bool refuse = false;

  Future<void> _write(String path, Future<void> Function() write) =>
      refuse && path.endsWith('.typ')
      ? Future.error(FileSystemException('Refused', path))
      : write();

  @override
  Future<void> writeBytes(String path, List<int> bytes) =>
      _write(path, () => super.writeBytes(path, bytes));

  @override
  Future<void> writeText(String path, String text) =>
      _write(path, () => super.writeText(path, text));
}
