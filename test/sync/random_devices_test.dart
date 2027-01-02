import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:anthorum/favorites.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/nfc.dart';
import 'package:anthorum/saved_searches.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart' show readSettingsMap;
import 'package:anthorum_ui/vault_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';
import 'support/webdav_server.dart';

/// The first random run: a failure names its number, and
/// `ANTHORUM_SEED=<number> ANTHORUM_RUNS=1` repeats it. The nightly job starts
/// at a new number each time and makes many runs.
final _seed = int.parse(Platform.environment['ANTHORUM_SEED'] ?? '1');
final _runs = int.parse(Platform.environment['ANTHORUM_RUNS'] ?? '6');
const _steps = 40;

const _calendars = WorkspaceController.calendarsSyncPath;

class _Stopped implements Exception {
  const _Stopped();
}

/// The disk of a device whose app is stopped at a write: from then on nothing
/// it tries reaches the disk.
class _StoppingStorage extends LocalVaultStorage {
  _StoppingStorage(super.root);

  /// Writes until the app stops; null for never.
  int? left;

  /// Whether the app stopped between moving a list and noting what both sides
  /// have of it.
  bool unnoted = false;

  void _write(String path) {
    final left = this.left;
    if (left == null) return;
    if (left <= 0) {
      unnoted |= path.contains('/shared-');
      throw const _Stopped();
    }
    this.left = left - 1;
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    _write(path);
    await super.writeBytes(path, bytes);
  }

  @override
  Future<void> appendBytes(String path, List<int> bytes) async {
    _write(path);
    await super.appendBytes(path, bytes);
  }

  @override
  Future<void> delete(String path) async {
    _write(path);
    await super.delete(path);
  }

  @override
  Future<bool> renameFile(String from, String to) async {
    _write(to);
    return super.renameFile(from, to);
  }
}

/// Three devices and one server. Each line typed is one of a kind, so a line
/// that nobody took out must be on every device at the end.
class _World {
  _World(this.seed) : random = Random(seed);

  final int seed;
  final Random random;
  final diary = <String>[];
  final typed = <String>{};
  final takenOut = <String>{};

  /// The saved searches, stars and calendars that were added, each with a
  /// name of its own, and those a device removed again.
  final added = <String>{};
  final removed = <String>{};

  /// Devices that stopped in the one moment that leaves a list they moved
  /// without the note of it. To them it is a list of their own, so what is
  /// removed anywhere before their next whole sync, or was removed elsewhere
  /// and still is in that list, may come back: kept rather than lost.
  final _unnoted = <int>{};
  final _mayReturn = <String>{};
  final roots = <Directory>[];
  final vaults = <Vault>[];
  late final HttpServer server;
  int _failAfter = -1;
  int _pages = 0;

  /// How often the app was stopped, and how often the server failed.
  int stops = 0, failures = 0;

  Future<void> open() async {
    server = await webDavServer(
      {},
      serverError: () {
        if (_failAfter < 0) return false;
        if (_failAfter-- > 0) return false;
        _failAfter = 0; // retries fail too, until this sync ends
        failures++;
        return true;
      },
    );
    for (var i = 0; i < 3; i++) {
      roots.add(await Directory.systemTemp.createTemp('anthorum-random-$i-'));
      vaults.add(_start(i));
      await vaults[i].ensureCreated();
      await _sync(i);
    }
  }

  Future<void> close() async {
    await server.close(force: true);
    roots.forEach(deleteTempDir);
  }

  Vault _start(int device) =>
      Vault.withStorage(_StoppingStorage(roots[device]));

  Future<SyncResult> _sync(int device, {bool pushOnly = false}) =>
      NextcloudSync(
        nextcloudConfig(server),
      ).sync(vaults[device], pushOnly: pushOnly);

  Future<List<String>> pages(int device) async => [
    for (final entry in await vaults[device].storage.list(recursive: true))
      if (!entry.isDirectory &&
          entry.path.startsWith('notes/') &&
          entry.path.endsWith('.typ'))
        entry.path,
  ]..sort();

  static Iterable<String> _lines(String text) =>
      text.split('\n').where((line) => line.startsWith('- line '));

  Future<void> _write(int device, String path, String text) async {
    await vaults[device].storage.writeText(path, text);
    vaults[device].restoreWriteMarkers(path, stale: true, pendingSync: true);
  }

  Future<Map<String, Object?>> _calendarFile(int device) async =>
      await readSettingsMap(vaults[device].storage, _calendars) ?? {};

  /// What [device] holds in its small files, by the names of [added].
  Future<Set<String>> small(int device) async {
    final storage = vaults[device].storage;
    return {
      for (final search in await SavedSearchStore(storage).load()) search.name,
      ...await FavoritesStore(storage).load(),
      for (final feed in (await _calendarFile(device))['feeds'] as List? ?? [])
        '${(feed as Map)['id']}',
    };
  }

  /// Saves or removes a search, a star or a calendar as the app does.
  Future<void> _smallStep(int number, int device) async {
    final storage = vaults[device].storage;
    final kind = const ['search', 'star', 'calendar'][random.nextInt(3)];
    final here = [
      for (final name in await small(device))
        if (name.startsWith(kind)) name,
    ]..sort();
    final remove = here.isNotEmpty && random.nextInt(3) == 0;
    final name = remove ? here[random.nextInt(here.length)] : '$kind-$number';
    diary.add('$number: device $device, ${remove ? 'removes' : 'adds'} $name');
    (remove ? removed : added).add(name);
    if (remove && _unnoted.isNotEmpty) _mayReturn.add(name);
    if (kind == 'search') {
      final store = SavedSearchStore(storage);
      final search = SavedSearch(name: name, query: 'words of $name');
      await (remove ? store.remove(search) : store.add(search));
    } else if (kind == 'star') {
      await setStoredFavorite(FavoritesStore(storage), name, !remove);
    } else {
      final all = await _calendarFile(device);
      final feeds = [
        for (final feed in all['feeds'] as List? ?? [])
          if ((feed as Map)['id'] != name) feed,
        if (!remove)
          {'id': name, 'name': name, 'url': 'https://example.org/$name.ics'},
      ];
      await storage.writeText(
        _calendars,
        const JsonEncoder.withIndent('  ').convert({...all, 'feeds': feeds}),
      );
    }
    // Often the app says what it wrote, and then a sync sends it first.
    if (number.isEven) {
      vaults[device].restoreWriteMarkers(
        const {
          'search': '_system/saved-searches.json',
          'star': FavoritesStore.path,
          'calendar': _calendars,
        }[kind]!,
        stale: false,
        pendingSync: true,
      );
    }
  }

  Future<void> step(int number) async {
    final device = random.nextInt(3);
    if (random.nextInt(4) == 0) return _smallStep(number, device);
    final storage = vaults[device].storage;
    final here = await pages(device);
    final path = here.isEmpty ? '' : here[random.nextInt(here.length)];
    final text = path.isEmpty ? '' : await storage.readText(path);
    final line = '- line $number of device $device';
    final action = here.length < 2 ? 0 : random.nextInt(10);
    diary.add('$number: device $device, action $action, $path');
    if (action == 0) {
      final id = 'page-${_pages++}';
      typed.add(line);
      await _write(
        device,
        'notes/$id.typ',
        '#show: anthorum.note.with(id: "$id", title: "$id")\n\n$line\n',
      );
    } else if (action <= 6) {
      // Type a line somewhere below the header.
      final lines = text.split('\n');
      typed.add(line);
      lines.insert(2 + random.nextInt(lines.length - 2), line);
      await _write(device, path, lines.join('\n'));
    } else if (action == 7) {
      final all = _lines(text).toList();
      if (all.isEmpty) return;
      final gone = all[random.nextInt(all.length)];
      takenOut.add(gone);
      await _write(device, path, text.replaceFirst('$gone\n', ''));
    } else if (action == 8) {
      final name = random.nextBool() ? 'Заметка' : 'cafe\u0301';
      await _write(device, 'notes/$name-$number.typ', text);
      await vaults[device].deleteNote(path);
    } else {
      takenOut.addAll(_lines(text));
      await vaults[device].deleteNote(path);
    }
  }

  /// A sync that may meet a failing server or be stopped at any write.
  Future<void> sync(int device) async {
    final storage = vaults[device].storage as _StoppingStorage;
    final trouble = random.nextInt(6);
    final after = random.nextInt(12);
    final pushOnly = random.nextInt(3) == 0;
    if (trouble == 0) storage.left = after;
    if (trouble == 1) _failAfter = after;
    diary.add(
      '  sync $device${pushOnly ? ' up only' : ''}'
      '${trouble == 0
          ? ', stopped after $after writes'
          : trouble == 1
          ? ', server fails after $after answers'
          : ''}',
    );
    try {
      await _sync(device, pushOnly: pushOnly);
      if (trouble > 1 && !pushOnly) _unnoted.remove(device);
    } on Exception {
      if (trouble > 1) rethrow;
    } finally {
      _failAfter = -1;
      if (storage.left == 0) {
        stops++;
        if (storage.unnoted) {
          _unnoted.add(device);
          _mayReturn.addAll(removed.intersection(await small(device)));
        }
        vaults[device] = _start(device); // the app starts again
      } else {
        storage.left = null;
      }
    }
  }

  /// Syncs until nothing moves. A person answers each conflict: both texts
  /// stay, and a page that one side deleted and the other changed is kept.
  Future<void> settle() async {
    for (var pass = 0; pass < 30; pass++) {
      var changes = 0;
      for (var device = 0; device < 3; device++) {
        final result = await _sync(device);
        changes +=
            result.uploadedContent +
            result.downloadedContent +
            result.renamed +
            result.deletedLocal +
            result.deletedRemote;
        for (final conflict in await loadSyncConflicts(vaults[device])) {
          changes++;
          final storage = vaults[device].storage;
          if (!conflict.path.startsWith('notes/')) {
            diary.add('  device $device is asked about ${conflict.path}');
          } else if (conflict.remoteExists &&
              await storage.exists(conflict.path)) {
            // The page as it is now: lines typed since the question count.
            final mine = await storage.readText(conflict.path);
            await _write(device, 'notes/kept-${_pages++}.typ', mine);
          }
          await NextcloudSync(nextcloudConfig(server)).resolveConflict(
            vaults[device],
            conflict,
            conflict.remoteExists
                ? SyncConflictResolution.keepRemote
                : SyncConflictResolution.keepLocal,
          );
        }
      }
      if (changes == 0) return;
    }
    fail('$this\nstill moving after 30 rounds');
  }

  Future<void> check() async {
    final all = <Map<String, String>>[
      for (var device = 0; device < 3; device++)
        {
          for (final path in await pages(device))
            // Each disk keeps an accent its own way; the name is the same.
            nfcPath(path): await vaults[device].storage.readText(path),
        },
    ];
    expect(all[1], all[0], reason: '$this\ndevices 0 and 1 differ');
    expect(all[2], all[0], reason: '$this\ndevices 0 and 2 differ');
    final present = all[0].values.expand(_lines).toSet();
    expect(
      typed.difference(takenOut).difference(present),
      isEmpty,
      reason: '$this\nlines that nobody took out are gone',
    );
    final held = [
      for (var device = 0; device < 3; device++) await small(device),
    ];
    expect(held[1], held[0], reason: '$this\nsmall files of 0 and 1 differ');
    expect(held[2], held[0], reason: '$this\nsmall files of 0 and 2 differ');
    expect(
      added.difference(removed).difference(held[0]),
      isEmpty,
      reason: '$this\nsearches, stars or calendars nobody removed are gone',
    );
    expect(
      removed.difference(_mayReturn).intersection(held[0]),
      isEmpty,
      reason: '$this\nremoved searches, stars or calendars came back',
    );
  }

  @override
  String toString() =>
      'Repeat with ANTHORUM_SEED=$seed ANTHORUM_RUNS=1\n${diary.join('\n')}';
}

void main() {
  final retry = NextcloudSync.connectionRetryDelays;
  final busy = NextcloudSync.busyRetryDelays;
  final checkpoint = NextcloudSync.checkpointInterval;
  setUp(() {
    NextcloudSync.connectionRetryDelays = const [Duration.zero];
    NextcloudSync.busyRetryDelays = const [Duration.zero];
    NextcloudSync.checkpointInterval = Duration.zero;
  });
  tearDown(() {
    NextcloudSync.connectionRetryDelays = retry;
    NextcloudSync.busyRetryDelays = busy;
    NextcloudSync.checkpointInterval = checkpoint;
  });

  var stops = 0, failures = 0;
  for (var seed = _seed; seed < _seed + _runs; seed++) {
    test(
      'random edits, stops and server faults lose no line, run $seed',
      () async {
        final world = _World(seed);
        addTearDown(world.close);
        await world.open();
        for (var number = 0; number < _steps; number++) {
          await world.step(number);
          for (var device = 0; device < 3; device++) {
            if (world.random.nextInt(3) == 0) await world.sync(device);
          }
        }
        await world.settle();
        await world.check();
        stops += world.stops;
        failures += world.failures;
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }
  test('the runs did stop the app and fail the server', () {
    expect(stops, greaterThan(0));
    expect(failures, greaterThan(0));
  }, skip: _runs < 5 ? 'too few runs to say' : false);
}
