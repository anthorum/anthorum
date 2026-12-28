import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart'
    show
        GroupChange,
        groupCopies,
        GroupCopy,
        groupDeviceId,
        groupLastSentPath,
        GroupMember,
        groupSeen,
        GroupSpace,
        GroupPeek,
        pendingGroupChanges;
import 'package:flutter/services.dart' show Uint8List;
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/vault_storage.dart' show VaultStorage;
import '../group_spaces.dart';
import '../p2p/pairing_code.dart';
import '../vault_registry.dart';
import '../widgets/group_sheet.dart';
import '../widgets/join_sheet.dart';
import '../widgets/send_group_file.dart';
import 'home_flow.dart';

/// What [GroupFlow] needs from the home screen besides [HomeHost].
abstract interface class GroupHost implements HomeHost {
  Future<String?> askText(String title, {String? initialValue});

  Future<void> openVault(VaultEntry entry, {String? trigger});

  Future<void> switchVault(VaultEntry entry);
}

/// Group spaces in the app (GW.1b, docs/sharing.md → Group spaces): start
/// one, send Changes or an Invitation (a `.anthorumsync` file), open one someone sent,
/// and settle keep-both copies.
class GroupFlow extends HomeFlow<GroupHost> {
  GroupFlow(super.home);

  /// Vaults → New shared vault: a new app-storage vault, you as the first
  /// member.
  Future<void> newGroupSpace() async {
    final registry = vaultRegistry;
    if (registry == null) return;
    if (!await saveToLeave()) return;
    final name = (await home.askText('Name of the shared vault'))?.trim();
    if (name == null || name.isEmpty || !context.mounted) return;
    final you = (await home.askText(
      'Your name in $name, shown to the others',
    ))?.trim();
    if (you == null || you.isEmpty || !context.mounted) return;
    final VaultEntry entry;
    try {
      entry = await createGroupVault(registry, name: name, you: you);
    } catch (error) {
      if (context.mounted) {
        showSnack(context, groupProblem('start the shared vault', error));
      }
      return;
    }
    if (!context.mounted) return;
    await registry.select(entry);
    await home.openVault(entry);
    if (!context.mounted || workspace.entry?.id != entry.id) return;
    showSnack(context, 'Started $name. Tap Share with someone to invite them');
  }

  /// Opens the shared vault that [code] is for, a new one on this device when
  /// it has none yet. False when nothing was opened.
  Future<bool> openVaultForCode(PairingCode code) async {
    final registry = vaultRegistry;
    if (registry == null) return false;
    try {
      final entry = await vaultForCode(registry, code, askWho: _askWho);
      if (entry == null || !context.mounted) return false;
      if (registry.activeId != entry.id) await home.switchVault(entry);
      if (!context.mounted || workspace.entry?.id != entry.id) return false;
      return true;
    } catch (error) {
      if (context.mounted) {
        showSnack(context, groupProblem('join the shared vault', error));
      }
      return false;
    }
  }

  Future<GroupMember?> _askWho(String space, List<GroupMember> people) async =>
      context.mounted ? askWhoJoins(context, space, people) : null;

  Future<String?> _me(VaultStorage storage, GroupSpace space) =>
      groupMeOrAsk(storage, space, askWho: _askWho);

  /// Shares in a group space.
  Future<void> showGroup(GroupSpace space) async {
    final v = vault;
    if (v == null) return;
    final me = await _me(v.storage, space);
    final settled = await settledGroupSpace(v.storage) ?? space;
    final pending = me == null
        ? const <GroupChange>[]
        : await pendingGroupChanges(
            v.storage,
            memberId: me,
            now: DateTime.now(),
          );
    final copies = await groupCopies(v.storage);
    final sentBefore = await v.storage.exists(groupLastSentPath);
    final seen = await groupSeen(v.storage);
    if (!context.mounted) return;
    final peers = vaultRegistry?.active.peers ?? const [];
    await showAppSheet<void>(
      context,
      isScrollControlled: true,
      builder: (context) => GroupSheet(
        space: settled,
        me: me,
        pending: pending.length,
        copies: copies,
        sentBefore: sentBefore,
        connected: peers.length,
        seen: seen,
        deviceSeen: {
          for (final peer in peers)
            groupDeviceId(peer.nodeId): ?peer.lastSyncAt,
        },
        onSend: (file) {
          Navigator.pop(context);
          unawaited(_sendGroupFile(space, file));
        },
        onCopy: (copy) {
          Navigator.pop(context);
          unawaited(_settleGroupCopy(copy));
        },
      ),
    );
  }

  Future<void> _sendGroupFile(GroupSpace space, GroupFile file) async {
    final v = vault;
    if (v == null) return;
    final me = await _me(v.storage, space);
    if (me == null || !context.mounted) return;
    await sendGroupFileSaying(context, v.storage, space, file, memberId: me);
  }

  Future<void> _settleGroupCopy(GroupCopy copy) async {
    final v = vault;
    if (v == null) return;
    final takeTheirs = await askGroupCopy(context, copy);
    if (takeTheirs == null || !context.mounted || vault != v) return;
    try {
      await settleGroupCopy(v.storage, copy, takeTheirs: takeTheirs);
    } catch (error) {
      if (context.mounted) {
        showSnack(context, groupProblem('settle the copy', error));
      }
    }
    if (!context.mounted) return;
    unawaited(workspace.refreshIndex(always: true));
  }

  /// A `.anthorumsync` from Open shared file (or the OS): into its space, or
  /// a new space from an invite. Whether the file is dealt with; [later] is told when Try again worked.
  Future<bool> openGroupBytes(
    VaultRegistry registry,
    Uint8List bytes,
    GroupPeek peek, {
    void Function()? later,
  }) async {
    try {
      final opened = await openGroupBundle(
        registry,
        bytes,
        peek: peek,
        askWho: _askWho,
      );
      if (!context.mounted) return true;
      if (registry.activeId != opened.entry.id) {
        await registry.select(opened.entry);
        await home.openVault(opened.entry);
      } else {
        await workspace.refreshIndex(always: true);
      }
      if (!context.mounted || workspace.entry?.id != opened.entry.id) {
        return true;
      }
      showSnack(
        context,
        opened.summary(space: peek.name, from: peek.from),
        duration: opened.joined ? const Duration(seconds: 10) : null,
      );
      return true;
    } catch (error) {
      if (!context.mounted) return false;
      final said = groupProblem('open the file', error);
      if (error is StateError || error is FormatException) {
        showSnack(context, said);
        return true;
      } else {
        // The phone gives a shared file once.
        showSnack(
          context,
          said,
          duration: const Duration(seconds: 10),
          action: SnackBarAction(
            label: 'Try again',
            onPressed: () => unawaited(
              openGroupBytes(registry, bytes, peek, later: later).then((done) {
                if (done) later?.call();
              }),
            ),
          ),
        );
        return false;
      }
    }
  }
}
