// Feature: nextcloud
// What a big sync is about to do. The sync writes the list and stops before it
// moves a file; the person answers on the page that shows it, and the next
// sync does what they chose. The list stays on this device.

import 'dart:convert';

import 'package:anthorum_ui/vault_storage.dart';

import 'write_turns.dart';

enum SyncReviewAction { add, change, move, delete }

class SyncReviewItem {
  const SyncReviewItem({
    required this.path,
    required this.action,
    required this.here,
    this.from,
    this.version = '',
  });

  final String path;
  final SyncReviewAction action;

  /// Whether it happens to the files of this device; else to the other side's.
  final bool here;

  /// Where a moved file was.
  final String? from;

  /// The text that would go or come: an answer counts for no other.
  final String version;

  String get key => '${action.name}:${here ? 'here' : 'there'}:$version:$path';

  Map<String, Object?> toJson() => {
    'path': path,
    'action': action.name,
    'here': here,
    if (from != null) 'from': from,
    if (version.isNotEmpty) 'version': version,
  };

  static SyncReviewItem? fromJson(Object? json) {
    if (json is! Map) return null;
    final path = json['path'], here = json['here'];
    final action = SyncReviewAction.values.asNameMap()[json['action']];
    if (path is! String || here is! bool || action == null) return null;
    return SyncReviewItem(
      path: path,
      action: action,
      here: here,
      from: json['from'] as String?,
      version: json['version'] as String? ?? '',
    );
  }
}

enum SyncReviewAnswer {
  /// Do all of it.
  sync,

  /// Put the deleted files back where they are missing, and do the rest.
  keepDeleted,
}

class SyncReview {
  const SyncReview({
    required this.remote,
    required this.at,
    required this.items,
    this.answer,
  });

  /// The paired device's node id; null: the vault's server.
  final String? remote;
  final DateTime at;
  final List<SyncReviewItem> items;

  /// Null while it waits for the person.
  final SyncReviewAnswer? answer;

  int count(SyncReviewAction action) =>
      items.where((item) => item.action == action).length;

  Map<String, Object?> toJson() => {
    'at': at.toUtc().toIso8601String(),
    'items': [for (final item in items) item.toJson()],
    if (answer != null) 'answer': answer!.name,
  };

  static SyncReview? fromJson(String? remote, Object? json) {
    if (json is! Map) return null;
    final at = DateTime.tryParse('${json['at']}');
    final items = json['items'];
    if (at == null || items is! List) return null;
    return SyncReview(
      remote: remote,
      at: at,
      items: [for (final item in items) ?SyncReviewItem.fromJson(item)],
      answer: SyncReviewAnswer.values.asNameMap()[json['answer']],
    );
  }
}

/// A sync that stopped before it moved a file, and waits for the person.
class SyncNeedsReview implements Exception {
  const SyncNeedsReview(this.review);

  final SyncReview review;

  @override
  String toString() =>
      'A big sync waits for you. Open Sync to see what would change.';
}

/// More deleted files than this are shown first, unless the person deleted
/// them in the app, which asked already.
const reviewDeletesAbove = 10;

/// This many rewritten files are shown first, when they are also at least half
/// of the vault. Coming back after some weeks stays below it; a program that
/// damages every page does not.
const reviewChangesFrom = 50;

const _path = '.anthorum/sync_review.json';

/// The server's name in the file; a node id is never this short.
const _server = 'server';

Future<Map<String, Object?>> _read(VaultStorage local) async {
  if (!await local.exists(_path)) return {};
  try {
    final json = jsonDecode(await local.readText(_path));
    return json is Map ? json.cast<String, Object?>() : {};
  } on FormatException {
    // Cut off while it was written: the next sync writes it again.
    return {};
  }
}

/// The list for [remote], answered or not.
Future<SyncReview?> readSyncReview(VaultStorage storage, String? remote) async {
  final all = await _read(await deviceLocalStorage(storage));
  return SyncReview.fromJson(remote, all[remote ?? _server]);
}

/// Every list that waits for the person.
Future<List<SyncReview>> waitingSyncReviews(VaultStorage storage) async => [
  for (final MapEntry(:key, :value) in (await _read(
    await deviceLocalStorage(storage),
  )).entries)
    if (SyncReview.fromJson(key == _server ? null : key, value)
        case final review? when review.answer == null)
      review,
];

/// Writes [review] in place of the one for the same remote. False when that
/// one is the same list and the person has answered it meanwhile: it stays.
Future<bool> saveSyncReview(VaultStorage storage, SyncReview review) async {
  var waits = true;
  await _change(storage, review.remote, (now) {
    waits = now?.answer == null || !_sameItems(now!, review);
    return waits ? review : now;
  });
  return waits;
}

bool _sameItems(SyncReview a, SyncReview b) {
  final keys = {for (final item in b.items) item.key};
  return a.items.length == b.items.length &&
      a.items.every((item) => keys.contains(item.key));
}

/// Forgets the list for [remote].
Future<void> dropSyncReview(VaultStorage storage, String? remote) =>
    _change(storage, remote, (_) => null);

/// Records the person's [answer] to the list they saw. False when another list
/// took its place meanwhile: they have to see that one.
Future<bool> answerSyncReview(
  VaultStorage storage,
  SyncReview seen,
  SyncReviewAnswer answer,
) async {
  var same = false;
  await _change(storage, seen.remote, (now) {
    same = now != null && _sameItems(now, seen);
    if (!same) return now;
    return SyncReview(
      remote: now!.remote,
      at: now.at,
      items: now.items,
      answer: answer,
    );
  });
  return same;
}

String _putBackKey(String? remote) => 'put back ${remote ?? _server}';

/// Deleted files that the person chose to keep and that [remote] and this
/// device do not both have yet. They outlive the list they were chosen in.
Future<Set<String>> readPutBack(VaultStorage storage, String? remote) async {
  final paths = (await _read(
    await deviceLocalStorage(storage),
  ))[_putBackKey(remote)];
  return paths is List ? {...paths.whereType<String>()} : {};
}

/// Writes [paths] in place of what [readPutBack] gives.
Future<void> savePutBack(
  VaultStorage storage,
  String? remote,
  Set<String> paths,
) async {
  final local = await deviceLocalStorage(storage);
  await inWriteTurn(local, _path, () async {
    final all = await _read(local);
    paths.isEmpty
        ? all.remove(_putBackKey(remote))
        : all[_putBackKey(remote)] = [...paths];
    await _write(local, all);
  });
}

Future<void> _write(VaultStorage local, Map<String, Object?> all) async {
  if (all.isNotEmpty) {
    await local.writeText(_path, jsonEncode(all));
  } else if (await local.exists(_path)) {
    await local.delete(_path);
  }
}

Future<void> _change(
  VaultStorage storage,
  String? remote,
  SyncReview? Function(SyncReview? now) next,
) async {
  final local = await deviceLocalStorage(storage);
  await inWriteTurn(local, _path, () async {
    final all = await _read(local);
    final key = remote ?? _server;
    final before = SyncReview.fromJson(remote, all[key]);
    final after = next(before);
    if (after == null && !all.containsKey(key)) return;
    if (identical(after, before)) return;
    if (after == null) {
      all.remove(key);
    } else {
      all[key] = after.toJson();
    }
    await _write(local, all);
  });
}
