import 'dart:convert';
import 'dart:io';

import 'package:anthorum/nextcloud_sync/conflict_choice.dart';
import 'package:anthorum/nextcloud_sync/conflict_merge.dart';
import 'package:anthorum/sync_versions.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:flutter_test/flutter_test.dart';

/// After one tap kept a side: the other copy can come back, and no text goes
/// without a kept copy.
void main() {
  const path = 'notes/Harbor.typ';
  const kept = '= Harbor\nfrom the laptop\n';
  const other = '= Harbor\nfrom this phone\n';

  Future<LocalVaultStorage> vault(String page) async {
    final dir = await Directory.systemTemp.createTemp('conflict-undo');
    addTearDown(() => dir.delete(recursive: true));
    final storage = LocalVaultStorage(dir);
    await storage.writeBytes(path, utf8.encode(page));
    return storage;
  }

  Future<bool> Function(String, String Function(String)) saves(
    LocalVaultStorage storage,
  ) => (path, transform) async {
    final now = utf8.decode(await storage.readBytes(path));
    await storage.writeBytes(path, utf8.encode(transform(now)));
    return true;
  };

  Future<List<String>> copies(LocalVaultStorage storage) async => [
    for (final version in await listSyncVersions(storage))
      if (version.path == path)
        utf8.decode(await storage.readBytes(version.copyPath)),
  ];

  test('Undo puts the other copy back and keeps the one it replaces', () async {
    final storage = await vault(kept);
    final back = await putOtherCopyBack(
      storage: storage,
      path: path,
      kept: kept,
      other: other,
      mutate: saves(storage),
    );
    expect(back, PutBack.done);
    expect(utf8.decode(await storage.readBytes(path)), other);
    expect(await copies(storage), [kept]);
  });

  test('Undo leaves a page that was written in since', () async {
    const typed = '$kept\nand a new line\n';
    final storage = await vault(typed);
    final back = await putOtherCopyBack(
      storage: storage,
      path: path,
      kept: kept,
      other: other,
      mutate: saves(storage),
    );
    expect(back, PutBack.changed);
    expect(utf8.decode(await storage.readBytes(path)), typed);
  });

  test('a save that fails changes nothing', () async {
    final storage = await vault(kept);
    final back = await putOtherCopyBack(
      storage: storage,
      path: path,
      kept: kept,
      other: other,
      mutate: (_, _) async => false,
    );
    expect(back, PutBack.notSaved);
    expect(back.said, isNot(contains('changed since')));
    expect(utf8.decode(await storage.readBytes(path)), kept);
  });

  test('the places of two copies pair what stands for each other', () {
    final places = conflictPlaces(
      conflictBlocks('a\nold\nb\n', 'a\nnew\nb\nmore\n'),
    );
    expect(places, hasLength(2));
    expect(places[0].localText, 'old\n');
    expect(places[0].remoteText, 'new\n');
    expect(places[1].local, isNull);
    expect(places[1].remoteText, 'more\n');
  });

  test('a changed word is shown without the page code around it', () {
    final words = readableChange(
      '  properties: (exit: "Sync for 3 days; release", open-items: "19"),',
      '  properties: (exit: "Sync for 3 days; release", open-items: "16"),',
    );
    expect(words.old, '19');
    expect(words.fresh, '16');
    expect(words.before, isNot(contains('"')));
    expect(words.before, contains('open-items:'));
    // Texts with little in common come back whole.
    final whole = readableChange('- tea with Ines', '- lunch at the harbor');
    expect(
      (whole.before, whole.old, whole.fresh),
      ('', '- tea with Ines', '- lunch at the harbor'),
    );
  });

  test('copies that differ only in signs do not look the same', () {
    for (final (old, fresh) in const [
      ('- the "old" pier at noon', '- the old pier at noon'),
      ('- tea\n- the #harbor\n', '- tea\n- the harbor\n'),
    ]) {
      final words = readableChange(old, fresh);
      expect(words.old, isNot(words.fresh), reason: old);
    }
  });
}
