import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart' show UnreadableSettings;
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/favorites.dart';
import 'package:anthorum_ui/vault_storage.dart';
import '../support/temp_dir.dart';

void main() {
  test('load on a vault without favorites file returns empty list', () async {
    final dir = await Directory.systemTemp.createTemp('anthorum_favorites_');
    addTearDown(() => deleteTempDir(dir));

    final store = FavoritesStore(LocalVaultStorage(dir));

    expect(await store.load(), isEmpty);
  });

  test('save deduplicates ids and load returns saved ids', () async {
    final dir = await Directory.systemTemp.createTemp('anthorum_favorites_');
    addTearDown(() => deleteTempDir(dir));

    final store = FavoritesStore(LocalVaultStorage(dir));
    await store.save(['b', 'a', 'b']);

    final file = File('${dir.path}/_system/favorites.json');
    expect(jsonDecode(await file.readAsString()), {
      'schema': 1,
      'ids': ['b', 'a'],
    });
    expect(await store.load(), ['b', 'a']);
  });

  test('corrupt favorites JSON throws', () async {
    final dir = await Directory.systemTemp.createTemp('anthorum_favorites_');
    addTearDown(() => deleteTempDir(dir));
    await Directory('${dir.path}/_system').create();
    await File('${dir.path}/_system/favorites.json').writeAsString('{ invalid');

    expect(
      FavoritesStore(LocalVaultStorage(dir)).load(),
      throwsA(isA<UnreadableSettings>()),
    );
  });

  test('unsupported favorites schema throws', () async {
    final dir = await Directory.systemTemp.createTemp('anthorum_favorites_');
    addTearDown(() => deleteTempDir(dir));
    await Directory('${dir.path}/_system').create();
    await File('${dir.path}/_system/favorites.json').writeAsString(
      jsonEncode({
        'schema': 2,
        'ids': ['a'],
      }),
    );

    expect(
      FavoritesStore(LocalVaultStorage(dir)).load(),
      throwsA(isA<UnreadableSettings>()),
    );
  });

  test('toggleFavorite adds newest id first', () {
    expect(toggleFavorite(['a'], 'b'), ['b', 'a']);
  });

  test('toggleFavorite removes an existing id', () {
    expect(toggleFavorite(['b', 'a'], 'b'), ['a']);
  });

  test('stored toggle adds newest id and persists it', () async {
    final dir = await Directory.systemTemp.createTemp('anthorum_favorites_');
    addTearDown(() => deleteTempDir(dir));
    final store = FavoritesStore(LocalVaultStorage(dir));
    await store.save(['a', 'b']);

    expect(await setStoredFavorite(store, 'c', true), ['c', 'a', 'b']);
    expect(
      jsonDecode(
        await File('${dir.path}/_system/favorites.json').readAsString(),
      ),
      {
        'schema': 1,
        'ids': ['c', 'a', 'b'],
      },
    );
  });

  test('stored toggle removes an existing id', () async {
    final dir = await Directory.systemTemp.createTemp('anthorum_favorites_');
    addTearDown(() => deleteTempDir(dir));
    final store = FavoritesStore(LocalVaultStorage(dir));
    await store.save(['a', 'b']);

    expect(await setStoredFavorite(store, 'a', false), ['b']);
    expect(await store.load(), ['b']);
  });

  test('a star the screen did not show yet stays', () async {
    final dir = await Directory.systemTemp.createTemp('anthorum_favorites_');
    addTearDown(() => deleteTempDir(dir));
    final store = FavoritesStore(LocalVaultStorage(dir));
    await store.save(['a', 'b']); // Synced; the screen still shows no star.
    expect(await setStoredFavorite(store, 'a', true), ['a', 'b']);
    expect(await store.load(), ['a', 'b']);
  });

  test('stored toggle leaves corrupt file bytes unchanged', () async {
    final dir = await Directory.systemTemp.createTemp('anthorum_favorites_');
    addTearDown(() => deleteTempDir(dir));
    await Directory('${dir.path}/_system').create();
    final file = File('${dir.path}/_system/favorites.json');
    await file.writeAsString('{ invalid');
    final before = await file.readAsBytes();

    await expectLater(
      setStoredFavorite(FavoritesStore(LocalVaultStorage(dir)), 'c', true),
      throwsA(isA<UnreadableSettings>()),
    );
    expect(await file.readAsBytes(), before);
  });
}
