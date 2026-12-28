import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import 'package:anthorum_ui/date_format.dart' show dayMonth;
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/error_text.dart';
import 'p2p/pairing_code.dart';
import 'sync_versions.dart' show keepSyncVersion;
import 'vault_registry.dart';
import 'package:anthorum/stay_awake.dart';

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

/// The record of the shared vault [storage] with its roles put right
/// ([settleGroupRoles]). A disk with no room for that is no reason not to show
/// the vault: the record stays as it is.
Future<GroupSpace?> settledGroupSpace(VaultStorage storage) async {
  try {
    return await settleGroupRoles(storage);
  } catch (error, stack) {
    unawaited(AppLog.instance?.record('put the roles right', error, stack));
    return readGroupSpace(storage);
  }
}

/// Settles a keep-both copy. The file that "Take theirs" replaces is kept in
/// Older versions first.
Future<void> settleGroupCopy(
  VaultStorage storage,
  GroupCopy copy, {
  required bool takeTheirs,
}) => resolveGroupCopy(
  storage,
  copy.copy,
  takeTheirs: takeTheirs,
  replacing: (path, mine) => keepSyncVersion(storage, path, mine),
);

/// The Vaults sheet line under a group space's name.
String groupSpaceSubtitle(GroupSpace space) => [
  'Shared vault',
  space.members.length == 1 ? '1 person' : '${space.members.length} people',
].join(' · ');

/// Starts a group space in a new app-storage vault with [you] as its first
/// member.
Future<VaultEntry> createGroupVault(
  VaultRegistry registry, {
  required String name,
  required String you,
  Directory? supportDirectory,
}) async {
  final me = GroupMember(id: groupMemberId(you), name: you);
  final now = DateTime.now();
  final id =
      '${groupMemberId(name)}-${now.millisecondsSinceEpoch.toRadixString(36)}';
  return _newVault(registry, name, supportDirectory, (storage) async {
    await createGroupSpace(
      storage,
      GroupSpace.ownedBy(
        me,
        // The cut may land on a dash, which an id can't start with.
        id: (id.length > 41 ? id.substring(id.length - 41) : id).replaceFirst(
          RegExp('^-+'),
          '',
        ),
        name: name,
        now: now,
      ),
    );
    await writeGroupMe(storage, me.id);
  });
}

/// The shared vault that [code] connects: the one on this device, or a new one
/// that is empty until the first sync, with [you] as a member. No other vault
/// takes part. Null when no name was given.
Future<VaultEntry?> vaultForCode(
  VaultRegistry registry,
  PairingCode code, {
  required Future<String?> Function(String space) askName,
  Directory? supportDirectory,
}) async {
  final id = code.space!;
  final spaces = await groupSpaces(registry.entries);
  for (final entry in registry.entries) {
    if (spaces[entry.id]?.id == id) return entry;
  }
  final name = code.vaultName ?? 'Shared vault';
  final you = (await askName(name))?.trim();
  if (you == null || you.isEmpty) return null;
  return _newVault(registry, name, supportDirectory, (storage) async {
    final me = GroupMember(id: groupMemberId(you), name: you, knowsRoles: true);
    await createGroupSpace(
      storage,
      GroupSpace(
        id: id,
        name: name,
        members: [me],
        rolesAt: GroupSpace.rolesUnknown,
      ),
    );
    await writeGroupMe(storage, me.id);
  });
}

/// A new vault that [fill] writes the first files of; when that fails, the
/// vault is gone again.
Future<VaultEntry> _newVault(
  VaultRegistry registry,
  String name,
  Directory? supportDirectory,
  Future<void> Function(VaultStorage storage) fill,
) async {
  final entry = await registry.createAppLocal(
    name,
    supportDirectory: supportDirectory,
  );
  try {
    await fill(entry.storage);
  } catch (_) {
    await registry.delete(entry);
    rethrow;
  }
  return entry;
}

/// This device's member id in [space], asked for when it has none: the vault
/// came from another device of the same person. Null when no name was given.
Future<String?> groupMeOrAsk(
  VaultStorage storage,
  GroupSpace space, {
  required Future<String?> Function() askName,
}) async {
  final known = await readGroupMe(storage);
  if (known != null) return known;
  final you = (await askName())?.trim();
  if (you == null || you.isEmpty) return null;
  final id =
      space.members
          .where((m) => groupMemberId(m.name) == groupMemberId(you))
          .firstOrNull
          ?.id ??
      groupMemberId(you);
  await joinMembers(storage, GroupMember(id: id, name: you));
  return id;
}

/// The files a member sends to the group: the pending changes, the last ones
/// again, or the whole space for a new member.
enum GroupFile { changes, lastChanges, invite }

/// Hands [file] to [share], which says whether it left the app (saved, or
/// given to another app). Only then do pending changes count as sent. Throws
/// [StateError] when there is nothing to send.
Future<void> sendGroupFile(
  VaultStorage storage,
  GroupFile file, {
  required String memberId,
  required Future<bool> Function(Uint8List bytes) share,
}) async {
  final now = DateTime.now();
  switch (file) {
    case GroupFile.changes:
      final bundle = await StayAwake.during(
        'Exporting',
        () => buildGroupBundle(storage, memberId: memberId, now: now),
      );
      if (await share(bundle.zip)) await markGroupBundleSent(storage, bundle);
    case GroupFile.lastChanges:
      final last = await lastSentGroupBundle(storage);
      if (last == null) throw StateError('No changes were sent yet');
      await share(last);
    case GroupFile.invite:
      final invite = await StayAwake.during(
        'Exporting',
        () => buildGroupInvite(storage, memberId: memberId, now: now),
      );
      await share(invite.zip);
  }
}

/// What to say when [what] ("send") ended in [error]. A reason meant for the
/// reader is passed on; anything else goes to the log.
String groupProblem(String what, Object error) {
  if (error is StateError) return error.message;
  if (error is FormatException) {
    return 'Not an Invitation or Changes file: ${error.message}';
  }
  debugPrint('Group space, $what: $error');
  return errorText(error, doing: what);
}

/// What opening a `.anthorumsync` did.
class OpenedGroupBundle {
  const OpenedGroupBundle(this.entry, this.joined, this.result, {this.builtAt});
  final VaultEntry entry;

  /// True when an invite started a new space on this device.
  final bool joined;
  final GroupApplyResult? result;

  /// When the file was made.
  final DateTime? builtAt;

  /// What to say about changes or an invite of [space], sent by [from].
  String summary({required String space, required String from}) {
    final result = this.result;
    if (joined) {
      final at = builtAt?.toLocal();
      return 'Joined $space'
          '${at == null ? '' : ', with its pages of ${dayMonth(at)}'}. '
          'Tap Share with someone to connect, and later changes come by '
          'themselves';
    }
    if (result == null) return 'Opened $space';
    final n = result.applied.length;
    return [
      '$n ${n == 1 ? 'change' : 'changes'} from $from',
      if (result.kept.isNotEmpty) '${result.kept.length} kept both',
    ].join(' · ');
  }
}

/// Applies a `.anthorumsync` to its group space, or joins the space from an
/// invite (in a new app-storage vault, as [you]). Throws [StateError] for
/// changes of a space this device has not joined.
Future<OpenedGroupBundle> openGroupBundle(
  VaultRegistry registry,
  List<int> bytes, {
  required GroupPeek peek,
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
      'These are changes for ${peek.name}; ask for an Invitation first',
    );
  }
  final you = (await askName())?.trim();
  if (you == null || you.isEmpty) throw StateError('No name given');
  final entry = await _newVault(
    registry,
    peek.name,
    supportDirectory,
    (storage) => joinGroupSpace(
      storage,
      bytes,
      me: GroupMember(id: groupMemberId(you), name: you),
      now: DateTime.now(),
    ),
  );
  return OpenedGroupBundle(entry, true, null, builtAt: peek.builtAt);
}
