// The files of a deleted trip, project, book or page, kept on this device for 30
// days: `.anthorum/undo/thing-<microseconds>/`, which sync leaves alone. They
// are copied there before the first one is deleted, so a stop halfway loses
// nothing and Undo does not depend on the app staying open.
//
//   files/<path>   the copies
//   thing.json     written last: from then on the deletion may begin
//   deleting       there until the whole thing is gone

import 'dart:convert';

import 'package:anthorum_core/storage.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';

import 'vault_bin.dart' show deletedKeptDays;

const _root = '.anthorum/undo';
const _prefix = 'thing-';

class KeptThing {
  const KeptThing._(
    this.folder, {
    required this.title,
    required this.device,
    required this.files,
    this.half = false,
  });

  final String folder;
  final String title;

  /// Whose list of removed files names them (removed_by_hand.dart).
  final String device;

  /// Each file by its path in the vault, with its hash.
  final Map<String, String> files;

  /// Its deletion did not come to an end.
  final bool half;

  DateTime get deletedAt => DateTime.fromMicrosecondsSinceEpoch(
    int.parse(folder.split('/').last.substring(_prefix.length)),
    isUtc: true,
  );

  /// Whole days it is still kept, never below zero.
  int daysLeft(DateTime now) =>
      (deletedKeptDays - now.difference(deletedAt).inDays).clamp(
        0,
        deletedKeptDays,
      );

  String copyOf(String path) => '$folder/files/$path';
}

/// The folders this app works in now: not half deleted, only not ready.
final _busy = <(Object, String)>{};

/// Copies [paths] aside. Throws, and leaves nothing behind, when one can't be
/// copied. [thingDeleted] ends what this begins.
Future<KeptThing> keepThing(
  VaultStorage storage, {
  required String title,
  required String device,
  required List<String> paths,
}) async {
  var stamp = DateTime.now().microsecondsSinceEpoch;
  while (await storage.exists('$_root/$_prefix$stamp')) {
    stamp++;
  }
  final folder = '$_root/$_prefix$stamp';
  _busy.add((storage.syncIdentity, folder));
  try {
    final files = <String, String>{};
    for (final path in paths) {
      final copy = '$folder/files/$path';
      final hash = await storage.hash(path);
      await storage.writeBytes(copy, await storage.readBytes(path));
      if (await storage.hash(copy) != hash) {
        throw StateError('$path changed while it was copied');
      }
      files[path] = hash;
    }
    await storage.writeText('$folder/deleting', '');
    await storage.writeText(
      '$folder/thing.json',
      jsonEncode({'title': title, 'device': device, 'files': files}),
    );
    return KeptThing._(folder, title: title, device: device, files: files);
  } catch (error, stack) {
    AppLog.instance?.record('copy what is to be deleted', error, stack);
    await dropThing(storage, folder);
    rethrow;
  }
}

/// The deletion is over. When [done] is false some of it could not be put back:
/// it stays marked, and the next start tries again.
Future<void> thingDeleted(
  VaultStorage storage,
  KeptThing kept, {
  bool done = true,
}) async {
  try {
    if (done && await storage.exists('${kept.folder}/deleting')) {
      await storage.delete('${kept.folder}/deleting');
    }
  } finally {
    _busy.remove((storage.syncIdentity, kept.folder));
  }
}

/// Removes the copies in [folder]. The record goes first: when the rest can't
/// be removed, or only a part of it, that takes only room, and nothing is put
/// back from it.
Future<void> dropThing(VaultStorage storage, String folder) async {
  try {
    final record = '$folder/thing.json';
    if (await storage.exists(record)) await storage.delete(record);
    if (await storage.exists(folder)) await storage.delete(folder);
  } catch (error, stack) {
    AppLog.instance?.record('remove kept copies', error, stack);
  } finally {
    _busy.remove((storage.syncIdentity, folder));
  }
}

/// What is kept, the newest first, without what is being deleted now.
Future<List<KeptThing>> keptThings(VaultStorage storage) async {
  final kept = <KeptThing>[];
  for (final entry in await storage.listNow(path: _root)) {
    final name = entry.path.split('/').last;
    if (!entry.isDirectory ||
        !name.startsWith(_prefix) ||
        int.tryParse(name.substring(_prefix.length)) == null ||
        _busy.contains((storage.syncIdentity, entry.path))) {
      continue;
    }
    try {
      final record = '${entry.path}/thing.json';
      // Closed while it was still copying: nothing was deleted.
      if (!await storage.exists(record)) continue;
      final json = jsonDecode(await storage.readText(record)) as Map;
      kept.add(
        KeptThing._(
          entry.path,
          title: json['title'] as String,
          device: json['device'] as String,
          files: (json['files'] as Map).cast<String, String>(),
          half: await storage.exists('${entry.path}/deleting'),
        ),
      );
    } catch (error, stack) {
      // Left as it is: its copies can still be taken out by hand.
      AppLog.instance?.record('read a deleted thing', error, stack);
    }
  }
  return kept..sort((a, b) => b.folder.compareTo(a.folder));
}

/// Removes what has been kept for 30 days, also copies that were never
/// finished; not what is still to be put back.
Future<void> pruneThings(VaultStorage storage, {DateTime? now}) async {
  final before = (now ?? DateTime.now())
      .subtract(const Duration(days: deletedKeptDays))
      .microsecondsSinceEpoch;
  for (final entry in await storage.listNow(path: _root)) {
    final name = entry.path.split('/').last;
    if (!entry.isDirectory || !name.startsWith(_prefix)) continue;
    final stamp = int.tryParse(name.substring(_prefix.length));
    if (stamp == null || stamp > before) continue;
    if (await storage.exists('${entry.path}/thing.json') &&
        await storage.exists('${entry.path}/deleting')) {
      continue;
    }
    await dropThing(storage, entry.path);
  }
}
