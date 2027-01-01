import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/vault_bin.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/delete_vault_dialog.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show groupRolesPath, groupSpacePath;
import 'package:anthorum_core/write_turns.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

/// "Recently deleted" (NU.11): nothing is lost before 30 days, and nothing is
/// removed when the clock or the record cannot be trusted.
void main() {
  late Directory root;
  late Directory folder;
  late VaultRegistry registry;
  late VaultEntry trip;
  var now = DateTime.utc(2026, 12, 27, 12);

  VaultBin timed() =>
      VaultBin(File('${root.path}/deleted.json'), clock: () => now);

  String content(String path) => File(path).readAsStringSync();

  setUp(() async {
    now = DateTime.utc(2026, 12, 27, 12);
    root = await Directory.systemTemp.createTemp('bin');
    addTearDown(() => deleteTempDir(root));
    folder = Directory('${root.path}/vaults/trip')..createSync(recursive: true);
    File('${folder.path}/notes/Plan.typ')
      ..createSync(recursive: true)
      ..writeAsStringSync('plan');
    File('${folder.path}/.anthorum/settings.yml')
      ..createSync(recursive: true)
      ..writeAsStringSync('settings');
    trip = VaultEntry(id: 'trip', name: 'Trip together', path: folder.path);
    registry = VaultRegistry(File('${root.path}/vaults.json'), [
      trip,
      VaultEntry(id: 'mine', name: 'My notes', path: '${root.path}/mine'),
    ], 'trip');
  });

  test('a deleted vault is put back with every file', () async {
    final gone = await timed().remove(registry, trip);
    expect(folder.existsSync(), isFalse);
    expect(registry.entries.map((entry) => entry.id), ['mine']);
    expect(await timed().list(), hasLength(1));
    expect(content('${gone!.to}/notes/Plan.typ'), 'plan');

    final back = await timed().putBack(registry, gone);
    expect(back.id, 'trip');
    expect(content('${folder.path}/notes/Plan.typ'), 'plan');
    expect(content('${folder.path}/.anthorum/settings.yml'), 'settings');
    expect(registry.entries.map((entry) => entry.id), contains('trip'));
    expect(await timed().list(), isEmpty);
    expect(
      Directory('${root.path}/vaults/$deletedFolderName').existsSync(),
      isFalse,
    );
    expect(VaultBin.of(registry).record.path, '${root.path}/deleted.json');
  });

  test('a put back that was stopped half way lists the box again', () async {
    final gone = await timed().remove(registry, trip);
    // The app stopped after the folder was moved, before the box was listed.
    Directory(gone!.to).renameSync(folder.path);

    expect(await timed().purge(registry), 0);
    expect(registry.entries.map((entry) => entry.id), contains('trip'));
    expect(content('${folder.path}/notes/Plan.typ'), 'plan');
    expect(await timed().list(), isEmpty);
  });

  test('it is removed after 30 days and not a day sooner', () async {
    final gone = await timed().remove(registry, trip);
    now = now.add(const Duration(days: 29, hours: 23));
    expect(await timed().purge(registry), 0);
    expect(Directory(gone!.to).existsSync(), isTrue);
    now = now.add(const Duration(hours: 1));
    expect(await timed().purge(registry), 1);
    expect(Directory(gone.to).existsSync(), isFalse);
    expect(await timed().list(), isEmpty);
  });

  test('purge keeps a vault still listed by id', () async {
    final gone = await timed().remove(registry, trip);
    final interrupted = VaultRegistry(File('${root.path}/vaults.json'), [trip], 'trip');
    now = now.add(const Duration(days: 31));
    expect(await timed().purge(interrupted), 0);
    expect(Directory(gone!.to).existsSync(), isTrue);
    expect(await timed().list(), hasLength(1));
  });

  test('a clock that went backwards removes nothing', () async {
    final gone = await timed().remove(registry, trip);
    now = now.add(const Duration(days: 10));
    await timed().purge(registry);
    now = now.subtract(const Duration(days: 5));
    expect(await timed().purge(registry), 0);
    // Deleted while the clock was behind: its 30 days count from the last
    // time seen, so it is not removed early.
    final mine = Directory('${root.path}/mine')..createSync();
    final second = await timed().remove(registry, registry.entries.single);
    now = now.add(const Duration(days: 34));
    await timed().purge(registry);
    expect(Directory(second!.to).existsSync(), isTrue);
    expect(Directory(gone!.to).existsSync(), isFalse);
    expect(mine.existsSync(), isFalse);
  });

  test('a damaged record removes nothing and is kept', () async {
    final gone = await timed().remove(registry, trip);
    final record = File('${root.path}/deleted.json')..writeAsStringSync('{');
    now = now.add(const Duration(days: 90));
    expect(await timed().purge(registry), 0);
    expect(record.readAsStringSync(), '{');
    expect(Directory(gone!.to).existsSync(), isTrue);
  });

  test('a record that names another folder removes nothing there', () async {
    final other = Directory('${root.path}/photos')..createSync();
    final record = File('${root.path}/deleted.json');
    record.writeAsStringSync(
      jsonEncode({
        'version': 1,
        'seenAt': now.toIso8601String(),
        'items': [
          {
            'entry': trip.toJson(),
            'from': trip.path,
            'to': other.path,
            'deletedAt': now.toIso8601String(),
          },
        ],
      }),
    );
    now = now.add(const Duration(days: 31));
    expect(await timed().purge(registry), 0);
    expect(other.existsSync(), isTrue);
  });

  test('an index that was still being written does not stop Undo', () async {
    final gone = await timed().remove(registry, trip);
    for (final late in ['_index/index.json', '_system/index/a.json']) {
      File('${folder.path}/$late')
        ..createSync(recursive: true)
        ..writeAsStringSync('late');
    }
    await timed().putBack(registry, gone!);
    expect(content('${folder.path}/notes/Plan.typ'), 'plan');
    expect(File('${folder.path}/_index/index.json').existsSync(), isFalse);
  });

  test('a list of people that was being written does not stop Undo', () async {
    final roles = File('${folder.path}/$groupRolesPath');
    final read = Completer<void>();
    final goOn = Completer<void>();
    final writing = inWriteTurn(trip.storage, groupSpacePath, () async {
      expect(folder.existsSync(), isTrue);
      read.complete();
      await goOn.future;
      await roles.create(recursive: true);
    });
    await read.future;
    final removing = timed().remove(registry, trip);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    goOn.complete();
    await writing;
    final gone = await removing;

    expect(folder.existsSync(), isFalse);
    await timed().putBack(registry, gone!);
    expect(content('${folder.path}/notes/Plan.typ'), 'plan');
    expect(roles.existsSync(), isTrue);
  });

  test('it is not put back over a folder that is there now', () async {
    final gone = await timed().remove(registry, trip);
    File('${folder.path}/new.typ')
      ..createSync(recursive: true)
      ..writeAsStringSync('new');
    await expectLater(
      timed().putBack(registry, gone!),
      throwsA(isA<StateError>()),
    );
    expect(content('${folder.path}/new.typ'), 'new');
    expect(content('${gone.to}/notes/Plan.typ'), 'plan');
    expect(await timed().list(), hasLength(1));
    // A new first vault goes beside it, so Undo stays possible.
    expect(await timed().freePath(folder.path), '${folder.path} 2');
  });

  test('a vault inside another is not kept inside that one', () async {
    final outer = VaultEntry(
      id: 'outer',
      name: 'All',
      path: '${root.path}/vaults',
    );
    registry.entries.add(outer);
    final gone = await timed().remove(registry, trip);
    expect(gone!.to, startsWith('${root.path}/$deletedFolderName/'));
  });

  test('a vault with another one inside is not deleted', () async {
    final inner = Directory('${folder.path}/inner')..createSync();
    final link = Link('${root.path}/linked')..createSync(inner.path);
    for (final path in [inner.path, link.path]) {
      final other = VaultEntry(id: 'inner', name: 'Recipes', path: path);
      registry.entries.add(other);
      await expectLater(
        timed().remove(registry, trip),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'said',
            contains('Delete “Recipes” first'),
          ),
        ),
      );
      expect(folder.existsSync(), isTrue);
      registry.entries.remove(other);
    }
    const tree = 'content://x/tree/primary%3ANotes';
    VaultEntry picked(String id, String uri) => VaultEntry(
      id: id,
      name: id,
      path: '',
      storageKind: 'android-tree',
      treeUri: uri,
    );
    final outer = picked('outer', tree);
    registry.entries.addAll([outer, picked('beside', '${tree}2')]);
    expect(await VaultBin.inside(registry, outer), isNull);
    registry.entries.add(picked('below', '$tree%2Fbelow'));
    expect((await VaultBin.inside(registry, outer))?.id, 'below');
  });

  test('a deleted vault that took a listed one along is kept', () async {
    final gone = await timed().remove(registry, trip);
    Directory('${gone!.to}/inner').createSync();
    // As an earlier version left it.
    registry.entries.add(
      VaultEntry(id: 'inner', name: 'In', path: '${folder.path}/inner'),
    );
    now = now.add(const Duration(days: 31));
    expect(await timed().purge(registry), 0);
    expect(Directory('${gone.to}/inner').existsSync(), isTrue);
  });

  test('it is found again after an iPhone update moved the app', () async {
    final apps = '${root.path}/Containers/Data/Application';
    Directory('$apps/OLD/Documents').createSync(recursive: true);
    final vault = Directory('$apps/OLD/Library/vaults/trip')
      ..createSync(recursive: true);
    final old = VaultRegistry(File('$apps/OLD/Documents/vaults.json'), [
      VaultEntry(id: 'trip', name: 'Trip', path: vault.path),
    ], 'trip');
    await VaultBin.of(old).remove(old, old.entries.single);
    Directory('$apps/OLD').renameSync('$apps/NEW');
    final updated = VaultRegistry(
      File('$apps/NEW/Documents/vaults.json'),
      [],
      '',
    );
    final held = (await VaultBin.of(updated).list()).single;
    expect(held.to, startsWith('$apps/NEW/'));
    expect(held.from, '$apps/NEW/Library/vaults/trip');
  });

  test('a folder of Android is deleted as before', () {
    const external = VaultEntry(
      id: 'tree',
      name: 'External',
      path: '',
      storageKind: 'android-tree',
      treeUri: 'content://x/tree/primary%3ANotes',
    );
    expect(VaultBin.canHold(external), isFalse);
    expect(
      deleteVaultLines(external, pages: 2, desktop: false),
      contains('It cannot be put back.'),
    );
  });

  test('the question says what leaves and what stays', () {
    final shared = VaultEntry(
      id: 'a',
      name: 'Trip together',
      path: '/x',
      storageKind: 'app-local',
      peers: [
        PeerEntry(nodeId: 'n', name: 'Phone', pairedAt: DateTime.utc(2026)),
      ],
    );
    expect(deleteVaultLines(shared, pages: 8, desktop: false), [
      '8 pages and every file with them leave this phone.',
      'The other device keeps its copy.',
      'It stays in Recently deleted for 30 days.',
    ]);
    const chosen = VaultEntry(id: 'b', name: 'Notes', path: '/home/ada/Notes');
    expect(
      deleteVaultLines(chosen, pages: 1, desktop: true, nextcloudFolder: true),
      [
        '1 page and every file with it leave this computer.',
        'The folder /home/ada/Notes goes, with everything in it.',
        'Nextcloud syncs this folder, so it is removed from your server too.',
        'It stays in Recently deleted for 30 days.',
      ],
    );
  });

  test('the word is delete, whatever its capitals and spaces', () {
    for (final typed in ['delete', 'Delete', ' DELETE ']) {
      expect(isDeleteWord(typed), isTrue);
    }
    for (final typed in ['', 'delet', 'deleted', 'Trip together', 'de lete']) {
      expect(isDeleteWord(typed), isFalse);
    }
  });
}
