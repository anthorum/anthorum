/// "Recently deleted": a deleted vault or shared space is moved aside on the
/// same disk for 30 days and can be put back. Nothing here removes a file
/// before those days are over, and nothing at all when the clock went backwards
/// or the record is damaged.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart'
    show corruptCopyOf, groupSpacePath;
import 'package:anthorum_core/write_turns.dart' show inWriteTurn;
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/vault_storage.dart' show writeFileAtomic;

import 'nextcloud_sync.dart' show NextcloudConfig;
import 'vault_registry.dart';

const deletedKeptDays = 30;

/// The hidden folder, beside a deleted vault, that holds it.
const deletedFolderName = '.anthorum-deleted';

/// One vault in the bin: [from] is where it was, [to] where it is now.
class DeletedVault {
  const DeletedVault({
    required this.entry,
    required this.from,
    required this.to,
    required this.deletedAt,
  });

  final VaultEntry entry;
  final String from;
  final String to;
  final DateTime deletedAt;

  String get name => entry.name;

  /// Whole days it is still kept, never below zero.
  int daysLeft(DateTime now) {
    final left = deletedKeptDays - now.difference(deletedAt).inDays;
    return left < 0 ? 0 : left;
  }
}

typedef _Record = ({DateTime seenAt, List<DeletedVault> items});

class VaultBin {
  VaultBin(this.record, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  /// The bin of [registry]: its record lies beside the list of vaults.
  factory VaultBin.of(VaultRegistry registry) =>
      VaultBin(File('${registry.file.parent.path}/deleted.json'));

  /// The list of what is in the bin.
  final File record;
  final DateTime Function() _clock;

  static Future<void>? _pending;

  /// One change of the record at a time.
  Future<T> _inTurn<T>(Future<T> Function() change) {
    final before = _pending;
    final next = before == null ? change() : before.then((_) => change());
    late final Future<void> done;
    done = next.then<void>((_) {}, onError: (_) {}).whenComplete(() {
      if (identical(_pending, done)) _pending = null;
    });
    _pending = done;
    return next;
  }

  /// A folder reached through Android's picker cannot be renamed aside: it is
  /// deleted at once, as it always was.
  static bool canHold(VaultEntry entry) => entry.storageKind != 'android-tree';

  /// The first other vault of [registry] that lies inside [entry]'s folder: it
  /// would go too.
  static Future<VaultEntry?> inside(
    VaultRegistry registry,
    VaultEntry entry,
  ) async {
    if (!canHold(entry)) {
      // The address of a picked folder begins with that of the one around it.
      final tree = entry.treeUri ?? '';
      if (tree.isEmpty) return null;
      final below = tree.endsWith('%3A') ? tree : '$tree%2F';
      return registry.entries
          .where(
            (other) =>
                other.id != entry.id && (other.treeUri ?? '').startsWith(below),
          )
          .firstOrNull;
    }
    final folder = await _real(entry.path);
    if (folder == null) return null;
    for (final other in registry.entries) {
      if (other.id == entry.id || !canHold(other)) continue;
      final there = await _real(other.path);
      if (there != null && _within(there, folder)) return other;
    }
    return null;
  }

  /// What can still be put back, the newest first.
  Future<List<DeletedVault>> list() async {
    final read = await _read();
    if (read == null) return const [];
    final here = [
      for (final item in read.items)
        if (await Directory(item.to).exists()) item,
    ];
    return here..sort((a, b) => b.deletedAt.compareTo(a.deletedAt));
  }

  /// Deletes [entry]: into the bin where it can be, returning what Undo needs.
  /// Null means it is gone for good (or its folder was not there).
  /// Throws a [StateError] with a text for the person when another vault lies
  /// inside it.
  Future<DeletedVault?> remove(VaultRegistry registry, VaultEntry entry) async {
    if (await inside(registry, entry) case final other?) {
      throw StateError(holdsAnother(entry, other));
    }
    if (!canHold(entry)) {
      await registry.delete(entry);
      return null;
    }
    return _inTurn(() => _moveAside(registry, entry));
  }

  Future<DeletedVault?> _moveAside(
    VaultRegistry registry,
    VaultEntry entry,
  ) async {
    final folder = Directory(entry.path).absolute;
    if (entry.path.isEmpty || folder.parent.path == folder.path) {
      throw StateError('${entry.path} cannot be deleted');
    }
    if (!await folder.exists()) {
      await registry.forget(entry);
      return null;
    }
    // Never inside another vault: its devices would be sent the deleted one.
    var beside = folder.parent;
    while (beside.parent.path != beside.path &&
        registry.entries.any(
          (other) =>
              other.id != entry.id &&
              other.storageKind != 'android-tree' &&
              _within(beside.path, other.path),
        )) {
      beside = beside.parent;
    }
    final holder = await Directory(
      '${beside.path}${Platform.pathSeparator}$deletedFolderName',
    ).create();
    final now = _clock();
    var read = await _read();
    if (read == null) {
      // Kept as it is; what it listed stays where it is.
      await record.rename(corruptCopyOf(record).path);
      read = (seenAt: now, items: const []);
    }
    final seenAt = now.isAfter(read.seenAt) ? now : read.seenAt;
    final item = DeletedVault(
      entry: entry,
      from: folder.path,
      to:
          '${holder.path}${Platform.pathSeparator}'
          '${now.microsecondsSinceEpoch}-${_name(folder.path)}',
      deletedAt: seenAt,
    );
    // The record first: a stop between the two leaves the vault where it was.
    await _write((seenAt: seenAt, items: [...read.items, item]));
    try {
      // In turn with who puts the list of people right: a list that was read
      // before the move and written after it would make the folder again, and
      // Undo would find its place taken.
      await inWriteTurn(
        entry.storage,
        groupSpacePath,
        () => folder.rename(item.to),
      );
    } catch (error, stack) {
      unawaited(
        AppLog.instance?.record('rename a deleted vault aside', error, stack),
      );
      await _write((seenAt: seenAt, items: read.items));
      await _dropIfEmpty(holder);
      rethrow;
    }
    try {
      await registry.forget(entry, keepSecret: true);
    } catch (error, stack) {
      unawaited(
        AppLog.instance?.record('forget a deleted vault', error, stack),
      );
      await Directory(item.to).rename(folder.path);
      rethrow;
    }
    return item;
  }

  /// Undo. Throws a [StateError] with a text for the person, and changes
  /// nothing, when something is at the old place.
  Future<VaultEntry> putBack(VaultRegistry registry, DeletedVault item) =>
      _inTurn(() async {
        await _dropLateIndex(item.from);
        if (await FileSystemEntity.type(item.from, followLinks: false) !=
            FileSystemEntityType.notFound) {
          throw StateError(
            'There is already a folder at ${item.from}. Move it away, then '
            'try again. Nothing was changed.',
          );
        }
        final held = Directory(item.to);
        if (!await held.exists()) {
          throw StateError('${item.name} is no longer in Recently deleted.');
        }
        await Directory(item.from).parent.create(recursive: true);
        await held.rename(item.from);
        final VaultEntry back;
        try {
          back = await registry.takeBack(item.entry.copyWith(path: item.from));
        } catch (error, stack) {
          unawaited(
            AppLog.instance?.record('take a deleted vault back', error, stack),
          );
          await Directory(item.from).rename(item.to);
          rethrow;
        }
        await _forgetItem(item);
        return back;
      });

  /// An index still being written when its vault was moved aside makes the
  /// folder at [path] again. With nothing else in it, it goes: it is built
  /// again from the pages.
  static Future<void> _dropLateIndex(String path) async {
    final folder = Directory(path);
    if (await FileSystemEntity.type(path, followLinks: false) !=
        FileSystemEntityType.directory) {
      return;
    }
    await for (final found in folder.list(
      recursive: true,
      followLinks: false,
    )) {
      if (found is Directory) continue;
      final inside = found.path
          .substring(path.length)
          .replaceAll(Platform.pathSeparator, '/');
      if (!inside.startsWith('/_index/') &&
          !inside.startsWith('/_system/index/')) {
        return;
      }
    }
    await folder.delete(recursive: true);
  }

  /// Removes for good what has been in the bin for 30 days; returns how many.
  Future<int> purge(VaultRegistry registry) => _inTurn(() async {
    await _finishPutBacks(registry);
    final read = await _read();
    final now = _clock();
    if (read == null || read.items.isEmpty || now.isBefore(read.seenAt)) {
      return 0;
    }
    final kept = <DeletedVault>[];
    var removed = 0;
    for (final item in read.items) {
      final due =
          now.difference(item.deletedAt) >=
          const Duration(days: deletedKeptDays);
      // Only a folder of the bin, and none that holds a listed vault: opened
      // from there since, or one that went along.
      if (!due ||
          !_inBin(item.to) ||
          registry.entries.any((entry) => entry.id == item.entry.id) ||
          await _holdsListed(registry, item)) {
        kept.add(item);
        continue;
      }
      try {
        final held = Directory(item.to);
        if (await held.exists()) {
          await held.delete(recursive: true);
          removed++;
        }
        await _dropIfEmpty(held.parent);
      } on FileSystemException catch (error, stack) {
        unawaited(AppLog.instance?.record('empty the bin', error, stack));
        kept.add(item);
        continue;
      }
      try {
        await NextcloudConfig.deleteSecret(
          vaultId: item.entry.id,
        ).timeout(const Duration(seconds: 5));
      } catch (error, stack) {
        unawaited(AppLog.instance?.record('delete-secret', error, stack));
      }
    }
    await _write((seenAt: now, items: kept));
    return removed;
  });

  /// A [putBack] stopped after the folder was moved back and before the box was
  /// listed again left it in neither list: it is listed now. Removes nothing.
  Future<void> _finishPutBacks(VaultRegistry registry) async {
    for (final item in (await _read())?.items ?? const <DeletedVault>[]) {
      if (await Directory(item.to).exists() ||
          !await Directory(item.from).exists() ||
          registry.entries.any(
            (entry) => entry.id == item.entry.id || entry.path == item.from,
          )) {
        continue;
      }
      try {
        await registry.takeBack(item.entry);
        await _forgetItem(item);
      } catch (error, stack) {
        unawaited(AppLog.instance?.record('finish a put back', error, stack));
      }
    }
  }

  /// Takes [item], which is back, out of the record.
  Future<void> _forgetItem(DeletedVault item) async {
    final read = await _read();
    if (read != null) {
      await _write((
        seenAt: read.seenAt,
        items: [
          for (final other in read.items)
            if (other.to != item.to) other,
        ],
      ));
    }
    await _dropIfEmpty(Directory(item.to).parent);
  }

  Future<bool> _holdsListed(VaultRegistry registry, DeletedVault item) async {
    final held = await _real(item.to) ?? item.to;
    for (final entry in registry.entries) {
      if (!canHold(entry)) continue;
      if (_within(await _real(entry.path) ?? entry.path, held)) return true;
      if (_within(entry.path, item.from) &&
          entry.path != item.from &&
          !await Directory(entry.path).exists() &&
          await Directory(
            '${item.to}${entry.path.substring(item.from.length)}',
          ).exists()) {
        return true;
      }
    }
    return false;
  }

  /// [path], or the next free name beside it when a vault deleted from there
  /// is in the bin: a new vault there would stand in the way of its Undo.
  Future<String> freePath(String path) async {
    final taken = {for (final item in await list()) item.from};
    if (!taken.contains(Directory(path).absolute.path)) return path;
    var n = 2;
    while (taken.contains(Directory('$path $n').absolute.path) ||
        await FileSystemEntity.type('$path $n') !=
            FileSystemEntityType.notFound) {
      n++;
    }
    return '$path $n';
  }

  /// Null when the record cannot be read.
  Future<_Record?> _read() async {
    try {
      if (!await record.exists()) {
        return (seenAt: _clock(), items: const <DeletedVault>[]);
      }
      final json =
          jsonDecode(utf8.decode(await record.readAsBytes()))
              as Map<String, Object?>;
      return (
        seenAt: DateTime.parse(json['seenAt'] as String),
        items: [
          for (final item in json['items'] as List)
            _item((item as Map).cast<String, Object?>()),
        ],
      );
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('deleted.json', error, stack));
      return null;
    }
  }

  DeletedVault _item(Map<String, Object?> json) {
    final from = _resolve(json['from'] as String);
    return DeletedVault(
      entry: VaultEntry.fromJson(
        (json['entry'] as Map).cast<String, Object?>(),
      ).copyWith(path: from),
      from: from,
      to: _resolve(json['to'] as String),
      deletedAt: DateTime.parse(json['deletedAt'] as String),
    );
  }

  Future<void> _write(_Record next) => writeFileAtomic(
    record,
    utf8.encode(
      jsonEncode({
        'version': 1,
        'seenAt': next.seenAt.toUtc().toIso8601String(),
        'items': [
          for (final item in next.items)
            {
              'entry': item.entry.toJson(),
              'from': _stored(item.from),
              'to': _stored(item.to),
              'deletedAt': item.deletedAt.toUtc().toIso8601String(),
            },
        ],
      }),
    ),
  );

  /// A path under the record's folder is stored from there: that folder moves
  /// (an iPhone update, a copied Anthorum folder) and takes the vaults along.
  String _stored(String path) {
    final base = record.parent.absolute.path;
    return _within(path, base) && path != base
        ? '.${path.substring(base.length)}'
        : path;
  }

  String _resolve(String stored) {
    if (stored.startsWith('./') || stored.startsWith('.\\')) {
      return '${record.parent.absolute.path}${stored.substring(1)}';
    }
    // An iPhone update moves the app's container, and the vaults with it.
    final container = _iosContainer.firstMatch(record.parent.absolute.path);
    return container == null
        ? stored
        : stored.replaceFirst(_iosContainer, container.group(0)!);
  }
}

final _iosContainer = RegExp(r'^.*/Containers/Data/Application/[^/]+');

/// Why [entry] stays, and what to do.
String holdsAnother(VaultEntry entry, VaultEntry other) =>
    '“${other.name}” is kept inside the folder of “${entry.name}” and would be '
    'deleted with it. Delete “${other.name}” first, or move its folder to '
    'another place. Nothing was deleted.';

/// Where [path] really is, links followed; null when it is not there.
Future<String?> _real(String path) async {
  try {
    return path.isEmpty ? null : await Directory(path).resolveSymbolicLinks();
  } on FileSystemException {
    return null;
  }
}

bool _within(String path, String folder) =>
    path == folder ||
    path.startsWith('$folder/') ||
    path.startsWith('$folder${Platform.pathSeparator}');

bool _inBin(String path) {
  final parts = path.split(RegExp(r'[/\\]'));
  return parts.length > 2 &&
      parts[parts.length - 2] == deletedFolderName &&
      parts.last.isNotEmpty &&
      parts.last != '..' &&
      parts.last != '.';
}

String _name(String path) =>
    path.split(RegExp(r'[/\\]')).lastWhere((part) => part.isNotEmpty);

Future<void> _dropIfEmpty(Directory holder) async {
  try {
    if (await holder.exists() && await holder.list().isEmpty) {
      await holder.delete();
    }
  } on FileSystemException {
    // Something arrived in it meanwhile.
  }
}
