import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';

import 'vault_registry.dart';

/// Group spaces among the registry's vaults, by vault id (GW.1b).
Future<Map<String, GroupSpace>> groupSpaces(List<VaultEntry> entries) async {
  final spaces = <String, GroupSpace>{};
  for (final entry in entries) {
    if (entry.storageKind != 'app-local') continue;
    if (!await File('${entry.path}/$groupSpacePath').exists()) continue;
    final space = await readGroupSpace(entry.storage);
    if (space != null) spaces[entry.id] = space;
  }
  return spaces;
}

/// The Vaults sheet line under a group space's name.
String groupSpaceSubtitle(GroupSpace space) => [
  'Group space',
  space.members.length == 1 ? '1 member' : '${space.members.length} members',
].join(' · ');

/// Starts a group space in a new app-storage vault with [you] as its first
/// member.
Future<VaultEntry> createGroupVault(
  VaultRegistry registry, {
  required String name,
  required String you,
  Directory? supportDirectory,
}) async {
  final entry = await registry.createAppLocal(
    name,
    supportDirectory: supportDirectory,
  );
  final me = GroupMember(
    id: groupMemberId(you),
    name: you,
    transports: const ['file'],
  );
  final id =
      '${groupMemberId(name)}-${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}';
  await createGroupSpace(
    entry.storage,
    GroupSpace(
      id: id.length > 41 ? id.substring(id.length - 41) : id,
      name: name,
      members: [me],
    ),
  );
  await writeGroupMe(entry.storage, me.id);
  return entry;
}

/// What opening a `.anthorumsync` did.
class OpenedGroupBundle {
  const OpenedGroupBundle(this.entry, this.joined, this.result);
  final VaultEntry entry;

  /// True when an invite started a new space on this device.
  final bool joined;
  final GroupApplyResult? result;
}

/// Applies a `.anthorumsync` to its group space, or joins the space from an
/// invite (in a new app-storage vault, as [you]). Throws [StateError] for
/// changes of a space this device has not joined.
Future<OpenedGroupBundle> openGroupBundle(
  VaultRegistry registry,
  List<int> bytes, {
  required ({String space, String name, String from, bool invite}) peek,
  required Future<String?> Function() askName,
  Directory? supportDirectory,
}) async {
  final spaces = await groupSpaces(registry.entries);
  for (final entry in registry.entries) {
    if (spaces[entry.id]?.id != peek.space) continue;
    final result = await applyGroupBundle(
      entry.storage,
      bytes,
      now: DateTime.now(),
    );
    return OpenedGroupBundle(entry, false, result);
  }
  if (!peek.invite) {
    throw StateError(
      'These are changes for ${peek.name}; ask for an invite first',
    );
  }
  final you = (await askName())?.trim();
  if (you == null || you.isEmpty) throw StateError('No name given');
  final entry = await registry.createAppLocal(
    peek.name,
    supportDirectory: supportDirectory,
  );
  try {
    await joinGroupSpace(
      entry.storage,
      bytes,
      me: GroupMember(id: groupMemberId(you), name: you),
      now: DateTime.now(),
    );
  } catch (_) {
    await registry.delete(entry);
    rethrow;
  }
  return OpenedGroupBundle(entry, true, null);
}
