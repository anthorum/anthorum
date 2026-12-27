import 'dart:convert';
import 'dart:typed_data';

import 'package:anthorum/screenshot_import.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/journal_vault.dart';

class _Storage extends MemoryVaultStorage {
  var pageWrites = 0;
  String? other, page;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    // The page is made, then its text fails to arrive.
    if (path.startsWith('screenshots/') && ++pageWrites == 2) {
      page = path;
      if (other case final text?) {
        await super.writeBytes(path, utf8.encode(text));
      }
      throw StateError('refused');
    }
    await super.writeBytes(path, bytes);
  }
}

/// Another import made the page, and the person wrote on it, while the picture
/// was written.
class _LateEdit extends MemoryVaultStorage {
  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    await super.writeBytes(path, bytes);
    if (!path.endsWith('.png')) return;
    final id = path.split('/').last.replaceAll('.png', '');
    await super.writeBytes(
      'screenshots/$id.typ',
      utf8.encode(
        '${starterNoteSource(id: id, title: id, kind: 'screenshot')}\nMy words\n',
      ),
    );
  }
}

void main() {
  test('the day of a picture comes from its name or its camera', () {
    final none = Uint8List(0);
    expect(
      pictureDate('Screenshot_20260312-101500.png', none),
      DateTime(2026, 3, 12),
    );
    expect(pictureDate('IMG-20260312-WA0001.jpg', none), DateTime(2026, 3, 12));
    expect(pictureDate('20260312101500.jpg', none), DateTime(2026, 3, 12));
    expect(pictureDate('2026-03-12 at 10.15.png', none), DateTime(2026, 3, 12));
    expect(pictureDate('20261399.png', none), isNull);
    expect(pictureDate('12020260312.png', none), isNull);
    expect(
      pictureDate('a.jpg', ascii.encode('Exif 2026:03:12 10:15:00\x00')),
      DateTime(2026, 3, 12),
    );
  });

  test('a picture whose page failed can be imported again', () async {
    final storage = _Storage();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = Vault.withStorage(storage);
    addTearDown(workspace.dispose);
    Future<bool> save() => saveScreenshot(
      workspace,
      storage,
      bytes: Uint8List.fromList([1, 2, 3]),
      extension: 'png',
      title: 'Map',
      day: '2026-12-24',
    );
    await expectLater(save(), throwsStateError);
    expect(await save(), isTrue);
    expect(await save(), isFalse);
  });

  test('a picture whose page is only a header is written again', () async {
    final storage = MemoryVaultStorage();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = Vault.withStorage(storage);
    addTearDown(workspace.dispose);
    Future<bool> save() => saveScreenshot(
      workspace,
      storage,
      bytes: Uint8List.fromList([1, 2, 3]),
      extension: 'png',
      title: 'Map',
      day: '2026-12-24',
    );
    expect(await save(), isTrue);
    final page = (await storage.list(
      path: 'screenshots',
    )).singleWhere((file) => file.path.endsWith('.typ')).path;
    final whole = await storage.readText(page);
    // The app was stopped before the picture went into the page.
    final id = page.split('/').last.replaceAll('.typ', '');
    await storage.writeText(
      page,
      starterNoteSource(id: id, title: id, kind: 'screenshot'),
    );
    expect(await save(), isTrue);
    expect(await storage.readText(page), whole);
    // A page with words of its own is never replaced.
    await storage.writeText(page, '$whole\nMy words\n');
    expect(await save(), isFalse);
    expect(await storage.readText(page), contains('My words'));
  });

  test('words typed between two imports of one picture stay', () async {
    final storage = _LateEdit();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = Vault.withStorage(storage);
    addTearDown(workspace.dispose);
    expect(
      await saveScreenshot(
        workspace,
        storage,
        bytes: Uint8List.fromList([1, 2, 3]),
        extension: 'png',
        title: 'Map',
        day: '2026-12-24',
      ),
      isFalse,
    );
    final page = (await storage.list(path: 'screenshots')).single.path;
    expect(await storage.readText(page), contains('My words'));
  });

  test(
    'a failed import leaves what another device wrote on the page',
    () async {
      final storage = _Storage()..other = 'Written on the phone\n';
      final workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        reconcileTasks: (_) async {},
      )..vault = Vault.withStorage(storage);
      addTearDown(workspace.dispose);
      await expectLater(
        saveScreenshot(
          workspace,
          storage,
          bytes: Uint8List.fromList([1, 2, 3]),
          extension: 'png',
          title: 'Map',
          day: '2026-12-24',
        ),
        throwsStateError,
      );
      expect(await storage.readText(storage.page!), storage.other);
    },
  );
}
