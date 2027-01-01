// Deleting a whole trip or book: what goes, what stays, Undo, a write that is
// refused halfway, and a paired device.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/removed_by_hand.dart';
import 'package:anthorum/sync_review.dart';
import 'package:anthorum/thing_delete.dart';
import 'package:anthorum/thing_bin.dart';
import 'package:anthorum/things.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/dav.dart';
import '../support/temp_dir.dart';
import '../sync/support/webdav_server.dart' show nextcloudConfig;

/// A folder that does not answer for one file.
class _OneUnread extends LocalVaultStorage {
  _OneUnread(super.root);
  String? unread;

  @override
  Future<bool> exists(String path) => path == unread
      ? throw FileSystemException('No answer', path)
      : super.exists(path);
}

String _page(
  String id, {
  String kind = 'note',
  String? partOf,
  String body = '',
}) =>
    '#import "/_system/anthorum.typ" as anthorum\n'
    '#show: anthorum.note.with(id: "$id", title: "$id", kind: "$kind"'
    '${partOf == null ? '' : ', properties: ("part_of": ($partOf,))'})\n\n'
    '= $id\n\n$body\n';

String _in(String id) => '"[[$id|$id]]"';

/// A trip with [chapters] chapters of a book, pictures, a page it shares with
/// a second project and a page that only links to it.
Future<void> _fill(Vault vault, {int chapters = 3}) async {
  await vault.ensureCreated();
  Future<void> put(String id, String source) =>
      vault.saveNote('notes/$id.typ', source);
  await put('trip', _page('trip', kind: 'trip'));
  await put('other', _page('other', kind: 'project'));
  await put(
    'days',
    _page(
      'days',
      partOf: _in('trip'),
      body: '#image("/assets/map.png") #image("/assets/shared.png")',
    ),
  );
  await put('both', _page('both', partOf: '${_in('trip')}, ${_in('other')}'));
  await put('below', _page('below', partOf: _in('both')));
  await put(
    'linker',
    _page('linker', body: 'See [[trip]]. #image("/assets/shared.png")'),
  );
  await put('manual', _page('manual', kind: 'paper', partOf: _in('trip')));
  for (var i = 0; i < chapters; i++) {
    await put(
      'c$i',
      _page(
        'c$i',
        kind: 'chapter',
        partOf: _in('manual'),
        body: '#image("/assets/books/manual/$i.png")',
      ),
    );
    await vault.storage.writeBytes(
      'assets/books/manual/$i.png',
      Uint8List.fromList([0, 1, i % 256, 255]),
    );
  }
  for (final name in ['map', 'shared']) {
    await vault.storage.writeBytes(
      'assets/$name.png',
      Uint8List.fromList(utf8.encode(name)),
    );
  }
}

/// Every file of the person, with its bytes.
Future<Map<String, String>> _snapshot(Vault vault) async => {
  for (final entry in await vault.storage.list(recursive: true))
    if (!entry.isDirectory &&
        (entry.path.startsWith('notes/') || entry.path.startsWith('assets/')))
      entry.path: base64.encode(await vault.storage.readBytes(entry.path)),
};

Future<(Vault, Iterable<NoteRef>, NoteRef)> _open(
  Directory folder, {
  int chapters = 3,
}) async {
  final vault = Vault(folder);
  await _fill(vault, chapters: chapters);
  final index = await scanVaultStorage(vault.storage);
  return (vault, index.notes, index.notesByPath['notes/trip.typ']!);
}

class _Refusing extends LocalVaultStorage {
  _Refusing(super.root, this.path);

  final String path;

  @override
  Future<void> delete(String path) => path == this.path
      ? throw const FileSystemException('refused')
      : super.delete(path);
}

class _NoRoom extends LocalVaultStorage {
  _NoRoom(super.root, this.path);

  final String path;

  @override
  Future<void> writeBytes(String path, List<int> bytes) => path == this.path
      ? throw const FileSystemException('No space left on device')
      : super.writeBytes(path, bytes);
}

/// Another program has a file of the kept copies open.
class _CopiesStay extends LocalVaultStorage {
  _CopiesStay(super.root);

  @override
  Future<void> delete(String path) =>
      RegExp(r'^\.anthorum/undo/thing-\d+$').hasMatch(path)
      ? throw const FileSystemException('in use')
      : super.delete(path);
}

Future<bool> _delete(Vault vault, String path, String seen) async {
  if (await vault.readText(path) != seen) return false;
  await vault.deleteNote(path);
  return true;
}

void main() {
  late Directory root;
  setUp(() async => root = await Directory.systemTemp.createTemp('thing-'));
  tearDown(() => deleteTempDir(root));

  test('a thing holds its pages, a book its chapters', () async {
    final (_, notes, trip) = await _open(root);
    final things = Things(notes);
    expect(things.holds(trip), 'Trip · 4 pages'); // days, both, below, manual
    final manual = notes.firstWhere((n) => n.id == 'manual');
    expect(things.holds(manual), 'Book · 3 chapters');
    expect(things.inside(notes.firstWhere((n) => n.id == 'c0')), isTrue);
    expect(things.inside(manual), isFalse);
    expect(things.belongs(manual), 'in trip');
  });

  test(
    'the whole thing goes, and Undo brings every file back exactly',
    () async {
      final (vault, notes, trip) = await _open(root);
      final before = await _snapshot(vault);
      final plan = await planThingDelete(vault, notes, trip);
      expect(plan.pages.toSet(), {
        for (final id in ['trip', 'days', 'manual', 'c0', 'c1', 'c2'])
          'notes/$id.typ',
      });
      expect(plan.pages.last, 'notes/trip.typ');
      // The picture another page shows stays.
      expect(plan.files.toSet(), {
        'assets/map.png',
        for (var i = 0; i < 3; i++) 'assets/books/manual/$i.png',
      });
      expect(plan.pictures, 4);
      // The page of a second project, and what is below it.
      expect(plan.stay, 2);

      final removed = await deleteThingFiles(
        vault,
        plan,
        device: 'phone',
        deletePage: (path, seen) => _delete(vault, path, seen),
      );
      final after = await _snapshot(vault);
      expect(after.keys.toSet(), {
        for (final id in ['other', 'both', 'below', 'linker']) 'notes/$id.typ',
        'assets/shared.png',
      });
      expect(after['notes/linker.typ'], before['notes/linker.typ']);
      expect(after['notes/both.typ'], before['notes/both.typ']);

      expect(await removed.restore(), isEmpty);
      expect(await _snapshot(vault), before);
      expect(await readRemoved(vault.storage), isEmpty);
      expect(await keptThings(vault.storage), isEmpty);
    },
  );

  test(
    'the page of a project in its own vault stays, with what is in it',
    () async {
      final vault = Vault(root);
      await _fill(vault);
      await vault.saveNote(
        'notes/shed.typ',
        _page(
          'shed',
          kind: 'project',
          partOf: _in('trip'),
        ).replaceFirst('properties: (', 'properties: ("own_vault": "v1", '),
      );
      await vault.saveNote(
        'notes/roof.typ',
        _page('roof', partOf: _in('shed')),
      );
      final index = await scanVaultStorage(vault.storage);
      expect(ownVaultOf(index.notesByPath['notes/shed.typ']!), 'v1');
      final plan = await planThingDelete(
        vault,
        index.notes,
        index.notesByPath['notes/trip.typ']!,
      );
      expect(plan.pages, isNot(contains('notes/shed.typ')));
      expect(plan.pages, isNot(contains('notes/roof.typ')));
      expect(plan.pages, contains('notes/days.typ'));
      // With the two of the other project.
      expect(plan.stay, 4);
    },
  );

  test('a page refused halfway leaves everything as it was', () async {
    final (vault, notes, trip) = await _open(root);
    final before = await _snapshot(vault);
    final plan = await planThingDelete(vault, notes, trip);
    var asked = 0;
    await expectLater(
      deleteThingFiles(
        vault,
        plan,
        device: 'phone',
        deletePage: (path, seen) async =>
            ++asked == 3 ? false : _delete(vault, path, seen),
      ),
      throwsA(isA<ThingNotDeleted>().having((e) => e.lost, 'lost', isEmpty)),
    );
    expect(await _snapshot(vault), before);
  });

  test('a file that cannot be deleted leaves everything as it was', () async {
    final (made, notes, trip) = await _open(root);
    final before = await _snapshot(made);
    final plan = await planThingDelete(made, notes, trip);
    // Refused after every page and one file are gone.
    final vault = Vault.withStorage(_Refusing(root, plan.files[1]));
    await expectLater(
      deleteThingFiles(
        vault,
        plan,
        device: 'phone',
        deletePage: (path, seen) => _delete(vault, path, seen),
      ),
      throwsA(isA<ThingNotDeleted>().having((e) => e.lost, 'lost', isEmpty)),
    );
    expect(await _snapshot(made), before);
  });

  test(
    'a book that is mostly the vault ends the same on a paired device',
    () async {
      for (final deleter in ['a', 'b']) {
        final dir = await Directory('${root.path}/$deleter').create();
        final a = Vault(await Directory('${dir.path}/a').create());
        await _fill(a, chapters: 40);
        final server = VaultDavServer(
          storage: a.storage,
          password: 'secret',
          generation: a.writeGeneration,
          onWritten: (_) {},
          onNotify: () {},
        );
        final config = NextcloudConfig(
          serverUrl:
              'http://127.0.0.1:${await server.start()}${VaultDavServer.rootPath}',
          username: 'peer',
          password: 'secret',
          kind: 'peer',
          peerId: 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6',
        );
        addTearDown(server.close);
        final b = Vault(await Directory('${dir.path}/b').create());
        await b.ensureCreated();
        await NextcloudSync(config).sync(b);
        await NextcloudSync(config).sync(b);

        final here = deleter == 'a' ? a : b;
        final index = await scanVaultStorage(here.storage);
        final plan = await planThingDelete(
          here,
          index.notes,
          index.notesByPath['notes/trip.typ']!,
        );
        expect(plan.pages.length + plan.files.length, greaterThan(80));
        final removed = await deleteThingFiles(
          here,
          plan,
          device: deleter,
          deletePage: (path, seen) => _delete(here, path, seen),
        );
        await NextcloudSync(config).sync(Vault(Directory('${dir.path}/b')));
        expect(await _snapshot(a), await _snapshot(b), reason: 'from $deleter');
        expect(await a.storage.exists('notes/trip.typ'), isFalse);
        expect(await a.storage.exists('notes/c39.typ'), isFalse);

        // And Undo comes through too.
        expect(await removed.restore(), isEmpty);
        await NextcloudSync(config).sync(Vault(Directory('${dir.path}/b')));
        expect(await a.storage.exists('notes/c39.typ'), isTrue);
        expect(await _snapshot(a), await _snapshot(b));
        await server.close();
      }
    },
  );

  test(
    'one file that can not be looked up does not hold back the rest',
    () async {
      final storage = _OneUnread(root);
      final (_, notes, trip) = await _open(root);
      final vault = Vault.withStorage(storage);
      final plan = await planThingDelete(vault, notes, trip);
      final removed = await deleteThingFiles(
        vault,
        plan,
        device: 'here',
        deletePage: (path, seen) => _delete(vault, path, seen),
      );
      storage.unread = 'notes/days.typ';

      expect(await removed.restore(), ['notes/days.typ']);
      storage.unread = null;
      for (final path in removed.paths) {
        expect(await storage.exists(path), path != 'notes/days.typ');
      }
      expect(await removed.restore(), isEmpty);
      expect(await storage.exists('notes/days.typ'), isTrue);
    },
  );

  for (final restarted in [false, true]) {
    test('put back after another device told the server of the deletion, it '
        'stays${restarted ? ', also after a restart' : ''}', () async {
      final server = Dav();
      await server.start();
      addTearDown(() => server.server.close(force: true));
      final config = nextcloudConfig(server.server);
      final folder = await Directory('${root.path}/here').create();
      final (vault, notes, trip) = await _open(folder);
      await NextcloudSync(config).sync(vault);
      await NextcloudSync(config).sync(vault);
      final before = await _snapshot(vault);
      final plan = await planThingDelete(vault, notes, trip);
      final removed = await deleteThingFiles(
        vault,
        plan,
        device: 'here',
        deletePage: (path, seen) => _delete(vault, path, seen),
      );
      server.offline = true;
      await expectLater(NextcloudSync(config).sync(vault), throwsException);
      server.offline = false;
      for (final path in removed.paths) {
        server.remove(path);
      }

      expect(await removed.restore(), isEmpty);
      final later = restarted ? Vault(folder) : vault;
      await NextcloudSync(config).sync(later);
      await NextcloudSync(config).sync(later);
      expect(await _snapshot(later), before);
      expect(server.files.keys, containsAll(removed.paths));
    });
  }

  // A list of removed files lets a big deletion pass; it must not let a later
  // loss of the same files pass that nobody asked for.
  for (final (name, before)
      in <(String, Future<void> Function(Vault, Future<void> Function()))>[
        (
          'after a refused deletion',
          (vault, _) async {
            final index = await scanVaultStorage(vault.storage);
            final plan = await planThingDelete(
              vault,
              index.notes,
              index.notesByPath['notes/trip.typ']!,
            );
            await expectLater(
              deleteThingFiles(
                vault,
                plan,
                device: 'b',
                deletePage: (_, _) async => false,
              ),
              throwsA(isA<ThingNotDeleted>()),
            );
            expect(await readRemoved(vault.storage), isEmpty);
          },
        ),
        (
          'when they came back by another way than Undo',
          (vault, sync) async {
            final index = await scanVaultStorage(vault.storage);
            final plan = await planThingDelete(
              vault,
              index.notes,
              index.notesByPath['notes/trip.typ']!,
            );
            final copies = {
              for (final path in [...plan.pages, ...plan.files])
                path: await vault.storage.readBytes(path),
            };
            await deleteThingFiles(
              vault,
              plan,
              device: 'b',
              deletePage: (path, seen) => _delete(vault, path, seen),
            );
            await sync();
            for (final MapEntry(key: path, value: bytes) in copies.entries) {
              await vault.storage.writeBytes(path, bytes);
            }
            await sync();
            await sync();
            expect(await readRemoved(vault.storage), isEmpty);
          },
        ),
      ]) {
    test('files lost later stay on the other device, $name', () async {
      final a = Vault(await Directory('${root.path}/a').create());
      await _fill(a, chapters: 40);
      final server = VaultDavServer(
        storage: a.storage,
        password: 'secret',
        generation: a.writeGeneration,
        onWritten: (_) {},
        onNotify: () {},
      );
      final config = NextcloudConfig(
        serverUrl:
            'http://127.0.0.1:${await server.start()}${VaultDavServer.rootPath}',
        username: 'peer',
        password: 'secret',
        kind: 'peer',
        peerId: 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6',
      );
      addTearDown(server.close);
      final folder = await Directory('${root.path}/b').create();
      final b = Vault(folder);
      await b.ensureCreated();
      Future<void> sync() => NextcloudSync(config).sync(Vault(folder));
      await sync();
      await sync();
      await before(b, sync);
      await sync();

      for (var i = 0; i < 40; i++) {
        await File('${folder.path}/notes/c$i.typ').delete();
        await File('${folder.path}/assets/books/manual/$i.png').delete();
      }
      await expectLater(sync(), throwsA(isA<SyncNeedsReview>()));
      expect(await a.storage.exists('notes/c39.typ'), isTrue);
    });
  }

  test('a listing from before the deletion takes no line away', () async {
    final storage = LocalVaultStorage(root);
    await storage.writeText('notes/a.txt', 'a');
    final listed = {'notes/a.txt': await storage.hash('notes/a.txt')};
    // Deleted while a sync that had listed the vault was sending files.
    await recordRemoved(storage, 'phone', listed);
    await storage.delete('notes/a.txt');
    expect(await forgetReturned(storage, () => listed), isNull);
    expect(await readRemoved(storage), hasLength(1));

    await storage.writeText('notes/a.txt', 'a');
    expect(await forgetReturned(storage, () => listed), isNotNull);
    expect(await readRemoved(storage), isEmpty);
  });

  test('a line about a removed file counts for 60 days', () async {
    final storage = LocalVaultStorage(root);
    final at = DateTime.utc(2027, 1, 1);
    await recordRemoved(storage, 'phone', {'notes/a.typ': 'ab'}, now: at);
    Future<int> after(int days) async =>
        (await readRemoved(storage, now: at.add(Duration(days: days)))).length;
    expect(await after(59), 1);
    expect(await after(61), 0);
    // A clock that was ahead when it was written.
    expect(await after(-3), 0);
  });

  /// The folder as the app finds it after it was closed.
  Vault restarted() {
    final next = Directory(
      '${root.parent.path}/${root.uri.pathSegments.lastWhere((p) => p.isNotEmpty)}-next',
    );
    root.renameSync(next.path);
    addTearDown(() => deleteTempDir(next));
    return Vault(next);
  }

  test('closed halfway, the whole thing is back at the next start', () async {
    final (vault, notes, trip) = await _open(root);
    final before = await _snapshot(vault);
    final plan = await planThingDelete(vault, notes, trip);
    final stopped = Completer<void>();
    var asked = 0;
    unawaited(
      deleteThingFiles(
        vault,
        plan,
        device: 'phone',
        deletePage: (path, seen) {
          if (++asked < 4) return _delete(vault, path, seen);
          stopped.complete();
          return Completer<bool>().future; // The app is gone.
        },
      ),
    );
    await stopped.future;
    expect((await _snapshot(vault)).length, before.length - 3);

    final again = restarted();
    expect(await settleThings(again), ['trip']);
    expect(await _snapshot(again), before);
    expect(await readRemoved(again.storage), isEmpty);
    expect(await keptThings(again.storage), isEmpty);
  });

  /// A vault whose trip was half deleted when the app closed.
  Future<Vault> halfDeleted(VaultStorage Function(Directory) storage) async {
    final (vault, notes, trip) = await _open(root);
    final plan = await planThingDelete(vault, notes, trip);
    final kept = await keepThing(
      vault.storage,
      title: 'trip',
      device: 'phone',
      paths: [...plan.pages, ...plan.files],
    );
    for (final path in kept.files.keys) {
      await vault.deleteNote(path);
    }
    return Vault.withStorage(
      storage(Directory('${restarted().storage.syncIdentity}')),
    );
  }

  test('what came back and was deleted again stays deleted, when the copies '
      'could not be removed', () async {
    final again = await halfDeleted(_CopiesStay.new);
    expect(await settleThings(again), ['trip']);
    await again.deleteNote('notes/days.typ');
    expect(await settleThings(again), isEmpty);
    expect(await again.storage.exists('notes/days.typ'), isFalse);
  });

  test('a file that could not be put back is tried again, the others are '
      'not', () async {
    final again = await halfDeleted(
      (folder) => _NoRoom(folder, 'notes/trip.typ'),
    );
    expect(await settleThings(again), isEmpty);
    expect(await again.storage.exists('notes/days.typ'), isTrue);
    // No sync: it would send the page that is still gone as a deletion.
    expect(NextcloudSync.isStopped(again.storage), isTrue);
    expect(deletionHalfDone(again.storage), isTrue);
    await again.deleteNote('notes/days.typ');

    final later = Vault(Directory('${again.storage.syncIdentity}'));
    expect(await settleThings(later), ['trip']);
    expect(NextcloudSync.isStopped(later.storage), isFalse);
    expect(await later.storage.exists('notes/trip.typ'), isTrue);
    expect(await later.storage.exists('notes/days.typ'), isFalse);
  });

  test('a deleted thing can be put back for 30 days', () async {
    final (vault, notes, trip) = await _open(root);
    final before = await _snapshot(vault);
    final plan = await planThingDelete(vault, notes, trip);
    await deleteThingFiles(
      vault,
      plan,
      device: 'phone',
      deletePage: (path, seen) => _delete(vault, path, seen),
    );

    final again = restarted();
    expect(await settleThings(again), isEmpty);
    expect(await again.storage.exists('notes/trip.typ'), isFalse);
    final kept = (await keptThings(again.storage)).single;
    expect((kept.title, kept.daysLeft(DateTime.now())), ('trip', 30));
    // A page written there since keeps both texts, a picture stays as it is.
    final old = await again.storage.readText(kept.copyOf('notes/days.typ'));
    await again.storage.writeText('notes/days.typ', 'newer');
    final picture = kept.files.keys.firstWhere((p) => p.startsWith('assets/'));
    await again.storage.writeText(picture, 'another picture');
    final removed = RemovedThing(again, kept);
    expect(await removed.restore(), [picture]);
    final both = await again.readText('notes/days.typ');
    for (final line in [...old.trim().split('\n'), 'newer']) {
      expect(both, contains(line));
    }
    expect(await again.storage.readText(picture), 'another picture');
    expect(await keptThings(again.storage), hasLength(1));
    // Another try joins nothing twice.
    await again.storage.delete(picture);
    expect(await removed.restore(), isEmpty);
    expect(await again.readText('notes/days.typ'), both);
    await again.storage.writeText('notes/days.typ', old);
    expect(await _snapshot(again), before);
  });

  test('copies go after 30 days, not sooner', () async {
    final (vault, notes, trip) = await _open(root);
    await deleteThingFiles(
      vault,
      await planThingDelete(vault, notes, trip),
      device: 'phone',
      deletePage: (path, seen) => _delete(vault, path, seen),
    );
    final now = DateTime.now();
    await pruneThings(vault.storage, now: now.add(const Duration(days: 29)));
    expect(await keptThings(vault.storage), hasLength(1));
    await pruneThings(vault.storage, now: now.add(const Duration(days: 31)));
    expect(await keptThings(vault.storage), isEmpty);
  });
}
