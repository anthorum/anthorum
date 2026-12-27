import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum/write_turns.dart';

import '../support/temp_dir.dart';

const _path = 'notes/a.typ';

String _page(String body) => replaceNoteHeader(
  '$body\n',
  const NoteMetadataDraft(id: 'a-1', title: 'A'),
);

/// Calls [onRead] each time the page is read.
class _WatchedStorage extends LocalVaultStorage {
  _WatchedStorage(super.root);
  Future<void> Function()? onRead;

  @override
  Future<Uint8List> readBytes(String path) async {
    if (path == _path) await onRead?.call();
    return super.readBytes(path);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // a real server on this device

  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('anthorum-turns-');
  });
  tearDown(() => deleteTempDir(root));

  test('a board and a sync take turns on one file', () async {
    // A board writes through the storage that tells sync, a sync beside it.
    final vault = Vault(root);
    final gate = Completer<void>();
    final done = <String>[];
    final board = inWriteTurn(vault.markedStorage, 'b.json', () async {
      await gate.future;
      done.add('board');
    });
    final sync = inWriteTurn(
      vault.storage,
      'b.json',
      () async => done.add('sync'),
    );
    await pumpEventQueue();
    expect(done, isEmpty);
    gate.complete();
    await Future.wait([board, sync]);
    expect(done, ['board', 'sync']);
  });

  test('turns on one file follow each other, also after a failure', () async {
    final storage = LocalVaultStorage(root);
    final done = <String>[];
    final gate = Completer<void>();
    final first = inWriteTurn(storage, 'notes/é.typ', () async {
      await gate.future;
      done.add('first');
      throw StateError('failed');
    });
    // The same name with a separate accent, is the same file.
    final second = inWriteTurn(
      storage,
      'notes/e\u0301.typ',
      () async => done.add('second'),
    );
    await inWriteTurn(storage, _path, () async => done.add('other file'));
    expect(done, ['other file']);
    gate.complete();
    await expectLater(first, throwsStateError);
    await second;
    expect(done, ['other file', 'first', 'second']);
  });

  group('a sync writes the page', () {
    late WorkspaceController workspace;
    late LocalVaultStorage storage;
    setUp(() async {
      storage = LocalVaultStorage(root);
      final vault = Vault.withStorage(storage);
      await vault.ensureCreated();
      await storage.writeText(_path, _page('Before.'));
      workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        reconcileTasks: (_) async {},
      )..vault = vault;
    });
    tearDown(() async {
      await workspace.shutdown();
      workspace.dispose();
    });

    /// Holds the page as a sync does and writes [text] after [meanwhile] ran.
    Future<T> during<T>(String text, Future<T> Function() meanwhile) async {
      late Future<T> other;
      await inWriteTurn(storage, _path, () async {
        other = meanwhile();
        // Long enough for the other writer to look at the old text.
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await storage.writeText(_path, text);
      });
      return other;
    }

    test('a change to it goes on top of the synced text', () async {
      final saved = await during(
        _page('Before.\nFrom the phone.'),
        () => workspace.mutateNote(_path, (text) => '${text}Added here.\n'),
      );
      expect(saved, isTrue);
      final text = await storage.readText(_path);
      expect(text, contains('From the phone.'));
      expect(text, contains('Added here.'));
    });

    test('a save of the open page keeps the synced text to choose', () async {
      workspace.replaceNote(_path, _page('Before.'));
      workspace.edit(_page('Typed here.'));
      await during(_page('From the phone.'), workspace.save);
      expect(await storage.readText(_path), contains('Typed here.'));
      final conflict = (await loadSyncConflicts(workspace.vault!)).single;
      expect(conflict.path, _path);
      expect(
        await storage.readText(conflict.remoteSnapshot!),
        contains('From the phone.'),
      );
    });
  });

  test('a download leaves text that was saved while it ran', () async {
    final phoneStorage = _WatchedStorage(Directory('${root.path}/phone'));
    final phone = Vault.withStorage(phoneStorage);
    final here = Vault(Directory('${root.path}/here'));
    for (final vault in [phone, here]) {
      await vault.ensureCreated();
    }
    await phone.saveNote(_path, _page('Before.'));
    final server = VaultDavServer(
      storage: phone.storage,
      password: 'x',
      generation: phone.writeGeneration,
    );
    final port = await server.start();
    addTearDown(server.close);
    Future<void> sync() => NextcloudSync(
      NextcloudConfig(
        serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
        username: 'peer',
        password: 'x',
        kind: 'peer',
        peerId: 'b' * 32,
      ),
    ).sync(here);
    await sync();
    await sync();
    expect(await here.readText(_path), contains('Before.'));

    await phone.saveNote(_path, _page('Before.\nFrom the phone.'));
    phoneStorage.onRead = () async {
      phoneStorage.onRead = null;
      await here.saveNote(_path, _page('Before.\nTyped here.'));
    };
    await expectLater(sync(), throwsA(isA<SyncDeferred>()));
    expect(await here.readText(_path), contains('Typed here.'));

    // The next pass sees both changes.
    await sync();
    final text = await here.readText(_path);
    final open = await loadSyncConflicts(here);
    expect(text, contains('Typed here.'));
    expect(text.contains('From the phone.') || open.isNotEmpty, isTrue);
  });
}
