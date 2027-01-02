import 'dart:async';
import 'dart:io' show Directory;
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
  // Also a box in a folder: any box can get a person. One that can't be read
  // now is left out, not a reason to show none.
  for (final entry in entries) {
    try {
      if (!await entry.storage.exists(groupSpacePath)) continue;
      final space = await readGroupSpace(entry.storage);
      if (space != null) spaces[entry.id] = space;
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('look who shares it', error, stack));
    }
  }
  return spaces;
}

/// Asks who joins [space]: one of its [people] with another device, or someone
/// new. Null when the question was left.
typedef AskWho =
    Future<GroupMember?> Function(String space, List<GroupMember> people);

/// The person who typed [name]: the one of [people] with that name, or a new
/// one. Null when nothing was typed.
GroupMember? groupMemberNamed(String? name, List<GroupMember> people) {
  final typed = name?.trim() ?? '';
  if (typed.isEmpty) return null;
  final id = groupMemberId(typed);
  return people.where((m) => groupMemberId(m.name) == id).firstOrNull ??
      GroupMember(id: id, name: typed);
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

/// Starts a group space in a new app-storage vault with [you] as its first
/// member.
Future<VaultEntry> createGroupVault(
  VaultRegistry registry, {
  required String name,
  required String you,
  Directory? supportDirectory,
}) => _newVault(
  registry,
  name,
  supportDirectory,
  (storage) => shareOwnVault(storage, name: name, you: you),
);

/// Makes the vault [storage] a shared one that [you] own: the record goes into
/// this vault, and the pages it has are what the others start from.
Future<void> shareOwnVault(
  VaultStorage storage, {
  required String name,
  required String you,
}) async {
  final me = GroupMember(id: groupMemberId(you), name: you);
  final now = DateTime.now();
  final id =
      '${groupMemberId(name)}-${now.millisecondsSinceEpoch.toRadixString(36)}';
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
}

/// The shared vault that [code] connects: the one on this device, or a new one
/// that is empty until the first sync, with [you] as a member. No other vault
/// takes part. Null when no name was given. A box that is not shared yet has no
/// id in its code: it always gets a new, empty one here.
Future<VaultEntry?> vaultForCode(
  VaultRegistry registry,
  PairingCode code, {
  required AskWho askWho,
  Directory? supportDirectory,
}) async {
  final id = code.space;
  if (id == null) {
    return _newVault(registry, code.vaultName!, supportDirectory, (_) async {});
  }
  final spaces = await groupSpaces(registry.entries);
  for (final entry in registry.entries) {
    if (spaces[entry.id]?.id == id) return entry;
  }
  final name = code.vaultName ?? 'Shared box';
  final you = await askWho(name, [
    for (final p in code.people) GroupMember(id: p.id, name: p.name),
  ]);
  if (you == null) return null;
  return _newVault(registry, name, supportDirectory, (storage) async {
    // Someone who left before is back: without this the first sync brings the
    // old news that they are gone.
    final me = you.copyWith(
      role: GroupRole.edit,
      knowsRoles: true,
      backAt: DateTime.now().millisecondsSinceEpoch,
    );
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
  required AskWho askWho,
}) async {
  final known = await readGroupMe(storage);
  if (known != null) return known;
  final you = await askWho(space.name, space.members);
  if (you == null) return null;
  await joinMembers(storage, you);
  return you.id;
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
  const OpenedGroupBundle(
    this.entry,
    this.joined,
    this.result, {
    this.builtAt,
    this.fromCommenter = false,
  });
  final VaultEntry entry;

  /// Whether who sent it only comments.
  final bool fromCommenter;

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
    // Of a reader's list their own news was taken: that is a change.
    final refused = result.refused
        .where((path) => !result.applied.contains(path))
        .length;
    return [
      '$n ${n == 1 ? 'change' : 'changes'} from $from',
      if (result.kept.isNotEmpty) '${result.kept.length} kept both',
      if (refused > 0)
        '$refused not taken: $from can only '
            '${fromCommenter ? 'comment' : 'read'}',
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
  required AskWho askWho,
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
    return OpenedGroupBundle(
      entry,
      false,
      result,
      fromCommenter:
          (await lastGroupSpace(entry.storage))?.commentsOnly(peek.from) ??
          false,
    );
  }
  if (!peek.invite) {
    throw StateError(
      'These are changes for ${peek.name}; ask for an Invitation first',
    );
  }
  final you = await askWho(peek.name, groupBundlePeople(bytes));
  if (you == null) throw StateError('No name given');
  final entry = await _newVault(
    registry,
    peek.name,
    supportDirectory,
    (storage) => joinGroupSpace(storage, bytes, me: you, now: DateTime.now()),
  );
  return OpenedGroupBundle(entry, true, null, builtAt: peek.builtAt);
}
