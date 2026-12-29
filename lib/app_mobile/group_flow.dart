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
        setGroupRole,
        GroupSpace,
        GroupPeek,
        endGroupSpace,
        markGroupLeft,
        pendingGroupChanges,
        readGroupMe,
        readGroupSpace;
import 'package:flutter/services.dart' show Uint8List;
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/progress_dialog.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/vault_storage.dart' show VaultStorage;
import '../group_spaces.dart';
import '../p2p/pairing_code.dart';
import '../p2p/peer_entry.dart';
import '../vault.dart' show Vault;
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

  Future<void> removeVault(VaultEntry entry, {Future<void> Function()? onBack});

  Future<List<String>> tellPeers(DateTime at);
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

  /// Who is in the open shared vault.
  Future<void> showPeople() async {
    final v = vault;
    final space = v == null ? null : await readGroupSpace(v.storage);
    if (space != null && context.mounted) await showGroup(space);
  }

  /// Shares in a group space.
  Future<void> showGroup(GroupSpace space) async {
    final v = vault;
    if (v == null) return;
    final me = await _me(v.storage, space);
    var settled = await settledGroupSpace(v.storage) ?? space;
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
    final peers = _peers;
    await showAppSheet<void>(
      context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, rebuildSheet) => GroupSheet(
          space: settled,
          me: me,
          pending: pending.length,
          copies: copies,
          sentBefore: sentBefore,
          connectedDevices: {for (final p in peers) groupDeviceId(p.nodeId)},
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
          onEnd: () {
            Navigator.pop(context);
            unawaited(_end(settled, me!));
          },
          onRole: (person, role) =>
              guarded(context, 'choose who edits', () async {
                await setGroupRole(
                  v.storage,
                  person.id,
                  role,
                  now: DateTime.now(),
                );
                final next = await readGroupSpace(v.storage);
                if (next != null && context.mounted) {
                  rebuildSheet(() => settled = next);
                }
                home.queueCloudSync();
                return null;
              }),
        ),
      ),
    );
  }

  /// The devices connected to the open vault, also one paired since it opened.
  List<PeerEntry> get _peers => vaultRegistry?.active.peers ?? const [];

  /// Leaves [space], or ends it for everyone when [me] owns it, tells the
  /// devices that can be reached and removes the copy here. An ended vault
  /// stays until all of them have heard it: nobody else can tell them.
  Future<void> _end(GroupSpace space, String me) async {
    final v = vault, entry = workspace.entry;
    if (v == null || entry == null) return;
    final forEveryone = space.ownerId == me;
    final answer = await askGroupEnd(
      context,
      GroupEndDialog.before(
        space,
        forEveryone: forEveryone,
        connected: _peers.isNotEmpty,
      ),
    );
    if (answer == null || !context.mounted || vault != v) return;
    if (!await saveToLeave() || !context.mounted) return;
    await guarded(context, 'end ${space.name}', () async {
      final at = DateTime.now();
      _toldEnded = v;
      if (forEveryone) {
        await endGroupSpace(v.storage, now: at);
      } else {
        await markGroupLeft(v.storage, me, now: at);
      }
      if (!context.mounted) return null;
      final waiting = await withProgress(
        context,
        'Telling the others',
        (_) => home.tellPeers(at),
      );
      if (!context.mounted || vault != v) return null;
      if (forEveryone && waiting.isNotEmpty) {
        showSnack(
          context,
          '${space.name} has ended. It stays here until '
          '${waiting.join(' and ')} heard it',
          duration: const Duration(seconds: 10),
        );
        return null;
      }
      await _remove(entry, forEveryone ? null : me);
      return null;
    });
  }

  /// Removes the copy here; Undo brings [left] back into the list.
  Future<void> _remove(VaultEntry entry, String? left) => home.removeVault(
    entry,
    onBack: left == null
        ? null
        : () => markGroupLeft(
            entry.storage,
            left,
            now: DateTime.now(),
            back: true,
          ),
  );

  /// The open vault that this device already said it is over for.
  Vault? _toldEnded;

  /// Says that the open shared vault has ended, or that this person left it on
  /// another device, and offers to remove the copy here. Once while it is open.
  Future<void> lookGroupEnded() async {
    final v = vault, entry = workspace.entry;
    if (v == null || entry == null) return;
    try {
      await workspace.reloadGroupRole();
      if (identical(_toldEnded, v)) return;
      final space = await readGroupSpace(v.storage);
      if (space == null) return;
      final me = await readGroupMe(v.storage);
      final left = space.member(me ?? '')?.left ?? false;
      if (!space.ended && !left) return;
      if (!context.mounted || vault != v || identical(_toldEnded, v)) return;
      _toldEnded = v;
      final answer = await askGroupEnd(
        context,
        GroupEndDialog.after(
          space,
          me: me,
          waiting: [
            for (final peer in _peers)
              if ((peer.lastSyncAt?.millisecondsSinceEpoch ?? 0) <
                  space.endedAt)
                peer.name,
          ],
        ),
      );
      if (!context.mounted || vault != v) return;
      switch (answer) {
        case GroupEndAnswer.remove:
          if (await saveToLeave()) await _remove(entry, null);
        case GroupEndAnswer.joinAgain:
          await markGroupLeft(v.storage, me!, now: DateTime.now(), back: true);
          _toldEnded = null;
          home.queueCloudSync();
        case null:
      }
    } catch (error, stack) {
      if (context.mounted) home.failed('close the shared vault', error, stack);
    }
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
