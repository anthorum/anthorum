// Feature: p2p
import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart'
    show
        GroupSpace,
        groupDeviceId,
        groupSpacePath,
        lastGroupSpace,
        mergeGroupRecords,
        readGroupMe,
        readGroupSpace;
import 'package:anthorum_ui/vault_storage.dart';
import 'package:flutter/foundation.dart' show listEquals;

GroupSpace? _parse(List<int> bytes) {
  try {
    return GroupSpace.fromJson(jsonDecode(utf8.decode(bytes)));
  } on FormatException {
    return null;
  }
}

/// Whether the person of device [nodeId] only reads. Two devices of one person
/// share everything.
bool _onlyReads(GroupSpace space, String? me, String nodeId) {
  final other = space.personOf(groupDeviceId(nodeId))?.id;
  return other != me && space.readsOnly(other);
}

/// Whether the paired device [nodeId] only reads the shared vault [storage],
/// so that nothing it changes may count here.
Future<bool> peerOnlyReads(VaultStorage storage, String nodeId) async {
  final space = await lastGroupSpace(storage);
  return space != null && _onlyReads(space, await readGroupMe(storage), nodeId);
}

/// Whether the paired device [nodeId] may change [path] here: anything, unless
/// its person only reads; then only what [GroupSpace.takesChange] takes.
Future<bool> peerMayChange(
  VaultStorage storage,
  String nodeId,
  String path,
) async {
  if (!await peerOnlyReads(storage, nodeId)) return true;
  final space = (await lastGroupSpace(storage))!;
  return space.takesChange(space.personOf(groupDeviceId(nodeId))!.id, path);
}

/// Whether the device [nodeId] may put [sent] in the place of the list of
/// people (`_system/group.json`), asked in the write turn of that file.
///
/// A list that says too much is refused, not merged: the sender takes an answer
/// with other contents than it sent for a broken upload. But the same device
/// leads every sync of a pair, so what the list says of the reader's own person
/// is taken here before the refusal; it would not come another way. [onKept]
/// hears that this wrote the list here.
Future<bool> mayPutPeople(
  VaultStorage storage,
  String nodeId,
  List<int> sent, {
  void Function()? onKept,
}) async {
  if (await peopleListFits(storage, nodeId, sent)) return true;
  if (await joinPeople(storage, nodeId, sent) case final join? when join.news) {
    await storage.writeBytes(groupSpacePath, join.kept);
    onKept?.call();
  }
  return false;
}

/// The list here with that of device [nodeId], or null when one of them can't
/// be read: what may be [kept] here (with [news] when that is not what is here),
/// and everything of both as [joined] ([GroupSpace.joinReader]).
Future<({List<int> kept, List<int> joined, bool news, bool all})?> joinPeople(
  VaultStorage storage,
  String nodeId,
  List<int> sent,
) async {
  final ours = await readGroupSpace(storage), other = _parse(sent);
  if (ours == null || other == null || ours.id != other.id) return null;
  final now = await storage.readBytes(groupSpacePath);
  if (!_onlyReads(ours, await readGroupMe(storage), nodeId)) {
    final both = mergeGroupRecords(now, sent)!;
    return (kept: both, joined: both, news: !listEquals(both, now), all: true);
  }
  final (:kept, :joined) = ours.joinReader(
    other,
    ours.personOf(groupDeviceId(nodeId))!.id,
  );
  final news = jsonEncode(kept.toJson()) != jsonEncode(ours.toJson());
  return (
    kept: news ? kept.toBytes() : now,
    joined: joined.toBytes(),
    news: news,
    all: identical(kept, joined),
  );
}

/// Whether [sent] from device [nodeId] can stand as it is for the list of
/// people here. One that only reads may say which devices its own person has
/// and whether they left ([GroupSpace.takesFromReader]).
Future<bool> peopleListFits(
  VaultStorage storage,
  String nodeId,
  List<int> sent,
) async {
  final space = await lastGroupSpace(storage);
  if (space == null) return true;
  final me = await readGroupMe(storage);
  if (!_onlyReads(space, me, nodeId)) return true;
  final next = _parse(sent);
  return next != null &&
      space.takesFromReader(next, space.personOf(groupDeviceId(nodeId))!.id);
}
