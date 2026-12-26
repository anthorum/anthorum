import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart' show UnreadableSettings;
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/saved_searches.dart';
import 'package:anthorum_ui/vault_storage.dart';
import '../support/temp_dir.dart';

void main() {
  test('SavedSearch JSON round-trip with all fields', () {
    final search = SavedSearch(
      name: 'My Search',
      query: 'flutter',
      tag: 'dart',
      status: 'todo',
    );
    final json = search.toJson();
    final restored = SavedSearch.fromJson(json);

    expect(restored.name, equals('My Search'));
    expect(restored.query, equals('flutter'));
    expect(restored.tag, equals('dart'));
    expect(restored.status, equals('todo'));
  });

  test('SavedSearch JSON round-trip with null fields', () {
    final search = SavedSearch(name: 'Simple', query: 'test');
    final json = search.toJson();
    final restored = SavedSearch.fromJson(json);

    expect(restored.name, equals('Simple'));
    expect(restored.query, equals('test'));
    expect(restored.tag, isNull);
    expect(restored.status, isNull);
  });

  test('SavedSearch fromJson defensively handles odd types', () {
    final json = {
      'name': 'Test',
      'query': 'search',
      'tag': 123, // Wrong type
      'status': true, // Wrong type
    };
    final search = SavedSearch.fromJson(json);

    expect(search.name, equals('Test'));
    expect(search.query, equals('search'));
    expect(search.tag, isNull);
    expect(search.status, isNull);
  });

  test('SavedSearchStore load missing file returns empty list', () async {
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_saved_searches_',
    );
    addTearDown(() => deleteTempDir(dir));

    final store = SavedSearchStore(LocalVaultStorage(dir));
    final searches = await store.load();

    expect(searches, isEmpty);
  });

  test('SavedSearchStore save and load round-trip', () async {
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_saved_searches_',
    );
    addTearDown(() => deleteTempDir(dir));

    final searches = [
      SavedSearch(name: 'Tagged Notes', query: 'flutter', tag: 'dart'),
      SavedSearch(name: 'Tasks', query: '', status: 'todo'),
    ];

    final store = SavedSearchStore(LocalVaultStorage(dir));
    await store.save(searches);
    final loaded = await store.load();

    expect(loaded.length, equals(2));
    expect(loaded[0].name, equals('Tagged Notes'));
    expect(loaded[0].query, equals('flutter'));
    expect(loaded[0].tag, equals('dart'));
    expect(loaded[1].name, equals('Tasks'));
    expect(loaded[1].status, equals('todo'));
  });

  test('SavedSearchStore tells a damaged file', () async {
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_saved_searches_',
    );
    addTearDown(() => deleteTempDir(dir));
    await Directory('${dir.path}/_system').create();

    await File(
      '${dir.path}/_system/saved-searches.json',
    ).writeAsString('{ invalid json');

    final store = SavedSearchStore(LocalVaultStorage(dir));
    await expectLater(store.load(), throwsA(isA<UnreadableSettings>()));
  });
}
