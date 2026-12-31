// Feature: p2p
import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart'
    show GroupSpace, groupDeviceId, lastGroupSpace, readGroupMe;
import 'package:anthorum_ui/vault_storage.dart';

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

/// Whether the device [nodeId] may put [sent] in the place of the list of
/// people (`_system/group.json`). One that only reads may say which devices its
/// own person has and whether they left ([GroupSpace.takesFromReader]).
///
/// It is refused, not merged here: the sender takes an answer with other
/// contents than it sent for a broken upload.
Future<bool> mayPutPeople(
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
