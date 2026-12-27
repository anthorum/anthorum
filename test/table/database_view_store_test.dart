import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_core/anthorum_core.dart' show UnreadableSettings;
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/write_turns.dart';
import 'package:anthorum_ui/table/database_view_store.dart';
import '../support/temp_dir.dart';

/// Says when somebody has looked whether the file is there.
class _Slow extends LocalVaultStorage {
  _Slow(super.root);
  Completer<void>? onExists;

  @override
  Future<bool> exists(String path) async {
    final there = await super.exists(path);
    onExists?.complete();
    onExists = null;
    return there;
  }
}

void main() {
  Future<Directory> tempVault() async {
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_database_views_',
    );
    addTearDown(() => deleteTempDir(dir));
    return dir;
  }

  final next = DatabaseViews([
    DatabaseView(
      id: 'v1',
      name: 'Todo',
      layout: ViewLayout.board,
      group: 'Status',
    ),
  ]);

  test('a sync does not write between the look and the save', () async {
    final storage = _Slow(await tempVault());
    final path = DatabaseViewStore.pathFor('person');
    final store = DatabaseViewStore(storage, 'person');
    await store.load();
    final looked = storage.onExists = Completer();
    final saving = store.save(next);
    await looked.future;
    final synced = await inWriteTurn(storage, path, () async {
      if (await storage.exists(path)) return false;
      await storage.writeText(path, '{"schema":1,"views":[]}');
      return true;
    });
    expect(await saving, ViewSaveResult.saved);
    expect(synced, isFalse);
    expect(await storage.readText(path), next.canonicalJson);
  });

  test('missing file loads defaults without creating a file', () async {
    final dir = await tempVault();
    final storage = LocalVaultStorage(dir);
    final store = DatabaseViewStore(storage, 'person');

    final views = await store.load();

    expect(views.canonicalJson, DatabaseViews.defaults().canonicalJson);
    expect(store.blocked, isFalse);
    expect(await storage.exists(DatabaseViewStore.pathFor('person')), isFalse);
  });

  test('pathFor uses the database views paths', () {
    expect(
      DatabaseViewStore.pathFor('person'),
      '_system/databases/person.views.json',
    );
    expect(
      DatabaseViewStore.pathFor('all'),
      '_system/databases/all.views.json',
    );
  });

  test('save then load round-trip', () async {
    final dir = await tempVault();
    final storage = LocalVaultStorage(dir);
    final store = DatabaseViewStore(storage, 'person');

    expect(await store.save(next), ViewSaveResult.saved);
    expect(
      await storage.readText(DatabaseViewStore.pathFor('person')),
      next.canonicalJson,
    );
    final loaded = await DatabaseViewStore(storage, 'person').load();
    expect(loaded.canonicalJson, next.canonicalJson);
  });

  test('unchanged saves do not create or rewrite the file', () async {
    final dir = await tempVault();
    final storage = LocalVaultStorage(dir);
    final missingStore = DatabaseViewStore(storage, 'person');
    await missingStore.load();
    expect(
      await missingStore.save(DatabaseViews.defaults()),
      ViewSaveResult.unchanged,
    );
    expect(await storage.exists(DatabaseViewStore.pathFor('person')), isFalse);

    final store = DatabaseViewStore(storage, 'person');
    expect(await store.save(next), ViewSaveResult.saved);
    final before = (await storage.stat(DatabaseViewStore.pathFor('person')))!;
    expect(await store.save(next), ViewSaveResult.unchanged);
    final after = (await storage.stat(DatabaseViewStore.pathFor('person')))!;
    expect(after.modified, before.modified);
  });

  for (final contents in ['not json', '[]', '{"schema":2,"views":[]}']) {
    test('corrupt file is blocked: $contents', () async {
      final dir = await tempVault();
      final storage = LocalVaultStorage(dir);
      await storage.createDirectory('_system/databases');
      final path = DatabaseViewStore.pathFor('person');
      await storage.writeText(path, contents);
      final store = DatabaseViewStore(storage, 'person');

      final loaded = await store.load();
      expect(loaded.canonicalJson, DatabaseViews.defaults().canonicalJson);
      expect(store.blocked, isTrue);
      expect(await store.save(next), ViewSaveResult.blocked);
      expect(await storage.readText(path), contents);
    });
  }

  test('unreadable file is blocked and never written', () async {
    final dir = await tempVault();
    final base = LocalVaultStorage(dir);
    await base.createDirectory('_system/databases');
    final path = DatabaseViewStore.pathFor('person');
    await base.writeText(path, 'original');
    final storage = _UnreadableStorage(dir, path);
    final store = DatabaseViewStore(storage, 'person');

    await store.load();
    expect(store.blocked, isTrue);
    expect(await store.save(next), ViewSaveResult.blocked);
    expect(await base.readText(path), 'original');
  });

  test('detects changes made after load and allows reload then save', () async {
    final dir = await tempVault();
    final storage = LocalVaultStorage(dir);
    final path = DatabaseViewStore.pathFor('person');
    final store = DatabaseViewStore(storage, 'person');
    await store.load();
    const outside = '{"schema":1,"views":[{"id":"outside","name":"Outside"}]}';
    await storage.createDirectory('_system/databases');
    await storage.writeText(path, outside);

    expect(await store.save(next), ViewSaveResult.changedOnDisk);
    expect(await storage.readText(path), outside);
    final loaded = await store.load();
    expect(loaded.views.single.name, 'Outside');
    expect(await store.save(next), ViewSaveResult.saved);
  });

  test('unknown keys survive edits to a view', () async {
    final dir = await tempVault();
    final storage = LocalVaultStorage(dir);
    await storage.createDirectory('_system/databases');
    final path = DatabaseViewStore.pathFor('person');
    await storage.writeText(
      path,
      '{"schema":1,"views":[{"id":"a","name":"A","layout":"table","color":"red"}],"future":1}',
    );
    final store = DatabaseViewStore(storage, 'person');
    final loaded = await store.load();
    final renamed = DatabaseViews([
      DatabaseView(
        id: loaded.views.single.id,
        name: 'Renamed',
        layout: loaded.views.single.layout,
        extra: loaded.views.single.extra,
      ),
    ], extra: loaded.extra);

    expect(await store.save(renamed), ViewSaveResult.saved);
    final text = await storage.readText(path);
    expect(text, contains('"color":"red"'));
    expect(text, contains('"future":1'));
  });

  test('save works after the database directory is created', () async {
    final dir = await tempVault();
    final storage = LocalVaultStorage(dir);
    await storage.createDirectory('_system/databases');

    expect(
      await DatabaseViewStore(storage, 'person').save(next),
      ViewSaveResult.saved,
    );
    expect(await storage.exists(DatabaseViewStore.pathFor('person')), isTrue);
  });

  test(
    'a damaged file put aside takes new views; a mended one is kept',
    () async {
      final storage = LocalVaultStorage(await tempVault());
      final path = DatabaseViewStore.pathFor('person');
      await storage.createDirectory('_system/databases');
      await storage.writeText(path, '{"schema": 1, "views"');
      final store = DatabaseViewStore(storage, 'person');
      await store.load();
      expect(store.problem, isA<UnreadableSettings>());
      expect(await store.save(next), ViewSaveResult.blocked);

      await (store.problem! as UnreadableSettings).startAgain();
      expect(await store.save(next), ViewSaveResult.saved);

      await storage.writeText(path, 'cut');
      await store.load();
      await storage.writeText(path, next.canonicalJson); // a sync mended it
      expect(
        await store.save(DatabaseViews.defaults()),
        ViewSaveResult.changedOnDisk,
      );
      expect(await storage.readText(path), next.canonicalJson);
    },
  );

  test('a file of a newer version is not called damaged', () async {
    final storage = LocalVaultStorage(await tempVault());
    await storage.createDirectory('_system/databases');
    await storage.writeText(
      DatabaseViewStore.pathFor('person'),
      '{"schema": 2}',
    );
    final store = DatabaseViewStore(storage, 'person');
    await store.load();
    expect((store.problem! as UnreadableSettings).newer, isTrue);
  });
}

class _UnreadableStorage extends LocalVaultStorage {
  _UnreadableStorage(super.root, this.unreadablePath);

  final String unreadablePath;

  @override
  Future<String> readText(String path) {
    if (path == unreadablePath) {
      throw FileSystemException('Cannot read file', path);
    }
    return super.readText(path);
  }
}
