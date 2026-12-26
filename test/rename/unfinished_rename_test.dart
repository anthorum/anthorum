import 'dart:io';

import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

/// The app is killed after [writes] more writes and deletes in `notes/`.
class _KilledStorage extends LocalVaultStorage {
  _KilledStorage(super.root);

  int? writes;
  var dead = false;

  void _touch(String path) {
    final left = writes;
    if (left != null && path.startsWith('notes/')) {
      if (left == 0) dead = true;
      writes = left - 1;
    }
    if (dead) throw FileSystemException('Killed', path);
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    _touch(path);
    await super.writeBytes(path, bytes);
  }

  @override
  Future<void> appendBytes(String path, List<int> bytes) async {
    _touch(path);
    await super.appendBytes(path, bytes);
  }

  @override
  Future<void> delete(String path) async {
    _touch(path);
    await super.delete(path);
  }
}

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
  const links = 200;
  late Directory root;
  late _KilledStorage storage;
  late WorkspaceController controller;

  String page(String id, String title, String body) => replaceNoteHeader(
    body,
    NoteMetadataDraft(id: id, title: title, kind: 'note'),
  );
  File file(String path) => File('${root.path}/$path');
  List<File> records() {
    final folder = Directory('${root.path}/.anthorum/renames');
    return folder.existsSync()
        ? folder.listSync().whereType<File>().toList()
        : const [];
  }

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 400 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(
      done(),
      isTrue,
      reason: '${controller.status}, ${controller.syncError}',
    );
  }

  Future<void> open() async {
    storage = _KilledStorage(root);
    controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _Inspector(),
      reconcileTasks: (_) async {},
      databaseForVault: (_) async => null,
      useForegroundService: false,
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      VaultEntry(id: 'v', name: 'V', path: root.path),
      storage: storage,
    );
    await until(() => controller.index?.notes.isNotEmpty ?? false);
  }

  /// The links to `Old` and to `New` in all pages.
  (int, int) count() {
    var old = 0, renamed = 0;
    for (var i = 0; i < links; i++) {
      final text = file('notes/from$i.typ').readAsStringSync();
      if (text.contains('[[Old]]')) old++;
      if (text.contains('[[New]]')) renamed++;
    }
    return (old, renamed);
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('unfinished-rename-');
    addTearDown(() => deleteTempDir(root));
    await Vault(root).ensureCreated();
    await Directory('${root.path}/notes').create(recursive: true);
    await file('notes/Old.typ').writeAsString(page('the-id', 'Old', 'Body\n'));
    for (var i = 0; i < links; i++) {
      await file(
        'notes/from$i.typ',
      ).writeAsString(page('from-$i', 'From $i', 'See [[Old]].\n'));
    }
    await open();
  });

  Future<void> renameKilledAfter(int writes) async {
    storage.writes = writes;
    final result = await controller.renameNote('notes/Old.typ', 'New');
    expect(result.succeeded, isFalse);
    expect(records(), hasLength(1));
  }

  test('a rename that is not stopped leaves no record', () async {
    final result = await controller.renameNote('notes/Old.typ', 'New');
    expect(result.succeeded, isTrue, reason: result.message);
    expect(count(), (0, links));
    expect(records(), isEmpty);
  });

  test('stopped half way through the links: the next start finishes', () async {
    // The new file, the old one, then half of the links.
    await renameKilledAfter(2 + links ~/ 2);
    expect(count(), (links ~/ 2, links ~/ 2));

    await open();
    await until(() => records().isEmpty);
    expect(count(), (0, links));
    expect(file('notes/Old.typ').existsSync(), isFalse);
  });

  test('stopped before the old file is gone: one page is left', () async {
    await renameKilledAfter(1);
    expect(file('notes/Old.typ').existsSync(), isTrue);
    expect(file('notes/New.typ').existsSync(), isTrue);

    await open();
    await until(() => records().isEmpty);
    expect(file('notes/Old.typ').existsSync(), isFalse);
    expect(
      scanNote('n', file('notes/New.typ').readAsStringSync()).id,
      'the-id',
    );
    expect(count(), (0, links));
  });

  test('both files are kept when the old one was changed since', () async {
    await renameKilledAfter(1);
    final edited = page('the-id', 'Old', 'Body\nand more\n');
    await file('notes/Old.typ').writeAsString(edited);

    await open();
    await until(() => records().isEmpty);
    expect(file('notes/Old.typ').readAsStringSync(), contains('and more'));
    expect(file('notes/New.typ').existsSync(), isTrue);
    expect(count(), (links, 0));
  });

  test('stopped before anything was written: nothing changes', () async {
    await renameKilledAfter(0);
    await open();
    await until(() => records().isEmpty);
    expect(file('notes/New.typ').existsSync(), isFalse);
    expect(count(), (links, 0));
  });

  test('renamed again since: the links get the title of today', () async {
    await renameKilledAfter(2);
    await file(
      'notes/New.typ',
    ).writeAsString(page('the-id', 'Newer', 'Body\n'));
    await open();
    await until(() => records().isEmpty);
    expect(
      file('notes/from7.typ').readAsStringSync(),
      contains('See [[Newer]].'),
    );
  });

  test('a new page with the old name keeps the links to it', () async {
    await renameKilledAfter(2);
    await file(
      'notes/Old.typ',
    ).writeAsString(page('other', 'Old', 'Another page\n'));
    await open();
    await until(() => records().isEmpty);
    expect(count(), (links, 0));
  });

  test('a damaged record is dropped', () async {
    await Directory('${root.path}/.anthorum/renames').create(recursive: true);
    await file('.anthorum/renames/1.json').writeAsString('{"path": ');
    await open();
    await until(() => records().isEmpty);
    expect(count(), (links, 0));
  });
}
