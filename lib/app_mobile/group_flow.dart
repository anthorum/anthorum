import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart'
    show
        GroupChange,
        groupCopies,
        GroupCopy,
        groupLastSentPath,
        GroupSpace,
        pendingGroupChanges,
        readGroupMe;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/snack.dart';
import '../group_spaces.dart';
import '../vault_registry.dart';
import '../widgets/group_sheet.dart';
import 'home_flow.dart';

/// What [GroupFlow] needs from the home screen besides [HomeHost].
abstract interface class GroupHost implements HomeHost {
  Future<String?> askText(String title, {String? initialValue});

  Future<void> openVault(VaultEntry entry, {String? trigger});

  Future<bool> shareFileBytes(
    String name,
    Uint8List bytes, {
    required String extension,
    required String mimeType,
  });
}

/// Group spaces in the app (GW.1b, docs/sharing.md → Group spaces): start
/// one, send changes or an invite as a `.anthorumsync`, open one someone sent,
/// and settle keep-both copies.
class GroupFlow extends HomeFlow<GroupHost> {
  GroupFlow(super.home);

  /// Vaults → New group space: a new app-storage vault, you as the first
  /// member.
  Future<void> newGroupSpace() async {
    final registry = vaultRegistry;
    if (registry == null) return;
    if (!await saveToLeave()) return;
    final name = (await home.askText('Name of the group space'))?.trim();
    if (name == null || name.isEmpty || !context.mounted) return;
    final you = (await home.askText('Your name, shown to the group'))?.trim();
    if (you == null || you.isEmpty || !context.mounted) return;
    final VaultEntry entry;
    try {
      entry = await createGroupVault(registry, name: name, you: you);
    } catch (error) {
      if (context.mounted) {
        showSnack(context, groupProblem('start the group space', error));
      }
      return;
    }
    if (!context.mounted) return;
    await registry.select(entry);
    await home.openVault(entry);
    if (!context.mounted || workspace.entry?.id != entry.id) return;
    showSnack(context, 'Started $name. Invite your group from Shares');
  }

  /// Shares in a group space.
  Future<void> showGroup(GroupSpace space) async {
    final v = vault;
    if (v == null) return;
    final me = await readGroupMe(v.storage);
    final pending = me == null
        ? const <GroupChange>[]
        : await pendingGroupChanges(
            v.storage,
            memberId: me,
            now: DateTime.now(),
          );
    final copies = await groupCopies(v.storage);
    final sentBefore = await v.storage.exists(groupLastSentPath);
    if (!context.mounted) return;
    await showAppSheet<void>(
      context,
      isScrollControlled: true,
      builder: (context) => GroupSheet(
        space: space,
        me: me,
        pending: pending.length,
        copies: copies,
        sentBefore: sentBefore,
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
    final me = await readGroupMe(v.storage);
    if (me == null || !context.mounted) return;
    Future<bool> share(Uint8List bytes) async =>
        context.mounted &&
        await home.shareFileBytes(
          '${space.name} ${file == GroupFile.invite ? 'invite' : 'changes'}',
          bytes,
          extension: 'anthorumsync',
          mimeType: 'application/octet-stream',
        );
    try {
      await sendGroupFile(v.storage, file, memberId: me, share: share);
    } catch (error) {
      if (context.mounted) showSnack(context, groupProblem('send', error));
    }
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
    ({String space, String name, String from, bool invite}) peek, {
    void Function()? later,
  }) async {
    try {
      final opened = await openGroupBundle(
        registry,
        bytes,
        peek: peek,
        askName: () => home.askText('Your name, shown to the group'),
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
      showSnack(context, opened.summary(space: peek.name, from: peek.from));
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
