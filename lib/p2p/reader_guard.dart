// Feature: p2p
import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart'
    show
        GroupSpace,
        groupDeviceId,
        groupRolesPath,
        readGroupMe,
        readGroupSpace;
import 'package:anthorum_ui/vault_storage.dart';

/// The list of people of [storage]. When it is gone or can't be read, the last
/// one this device saw: a list that got lost gives nobody more rights. Null
/// for a vault that never was shared.
Future<GroupSpace?> _people(VaultStorage storage) async {
  if (await readGroupSpace(storage) case final space?) return space;
  if (!await storage.exists(groupRolesPath)) return null;
  return _parse(await storage.readBytes(groupRolesPath));
}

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
  final space = await _people(storage);
  return space != null && _onlyReads(space, await readGroupMe(storage), nodeId);
}

/// Whether the device [nodeId] may put [sent] in the place of the list of
/// people (`_system/group.json`). One that only reads may add people and
/// devices and say who left, but leaves everybody's rights as they are here.
///
/// It is refused, not merged here: the sender takes an answer with other
/// contents than it sent for a broken upload.
Future<bool> mayPutPeople(
  VaultStorage storage,
  String nodeId,
  List<int> sent,
) async {
  final space = await _people(storage);
  if (space == null) return true;
  final me = await readGroupMe(storage);
  if (!_onlyReads(space, me, nodeId)) return true;
  final next = _parse(sent);
  return next != null &&
      next.id == space.id &&
      next.rolesAt == space.rolesAt &&
      next.ownerId == space.ownerId &&
      // One person whose app knows no roles switches them off for everybody.
      next.rolesOn &&
      space.members.every(
        (m) =>
            next.member(m.id) != null &&
            next.roleOf(m.id) == space.roleOf(m.id) &&
            // A device under another person has the rights of that person.
            m.devices.keys.every(
              (d) => next.personOf(d)?.id == space.personOf(d)?.id,
            ),
      ) &&
      _onlyReads(next, me, nodeId);
}
