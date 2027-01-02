import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart'
    show
        GroupCopy,
        GroupMember,
        GroupSpace,
        GroupPeek,
        endGroupSpace,
        markGroupLeft,
        readGroupMe,
        readGroupSpace,
        vaultIsFresh;
import 'package:flutter/services.dart' show Uint8List;
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/progress_dialog.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/vault_storage.dart' show VaultStorage;
import '../group_spaces.dart';
import '../p2p/pairing_code.dart';
import '../p2p/peer_entry.dart';
import '../vault.dart' show Vault;
import '../vault_bin.dart' show VaultBin;
import '../vault_registry.dart';
import '../widgets/group_sheet.dart';
import '../widgets/join_sheet.dart';
import '../widgets/send_group_file.dart';
import '../widgets/settings/devices_page.dart' show askPairingCode;
import 'home_flow.dart';

/// What [GroupFlow] needs from the home screen besides [HomeHost].
abstract interface class GroupHost implements HomeHost {
  Future<String?> askText(String title, {String? initialValue});

  Future<void> openVault(VaultEntry entry, {String? trigger});

  Future<void> switchVault(VaultEntry entry);

  Future<void> removeVault(
    VaultEntry entry, {
    Future<void> Function()? onBack,
    bool quiet,
  });

  Future<void> showDevices({PairingCode? code});

  /// Takes [entry] off the list; its files stay. [asked]: the person said yes.
  Future<void> forgetVault(VaultEntry entry, {bool asked});

  /// Of the open box, or of the closed one with [vaultId].
  Future<List<String>> tellPeers(DateTime at, [String? vaultId]);

  Future<void> showVaultPage(VaultEntry entry);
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
    final name = (await home.askText('Name of the shared box'))?.trim();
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
        showSnack(context, groupProblem('start the shared box', error));
      }
      return;
    }
    if (!context.mounted) return;
    await registry.select(entry);
    await home.openVault(entry);
    if (!context.mounted || workspace.entry?.id != entry.id) return;
    showSnack(context, 'Started $name. Tap Share with someone to invite them');
  }

  /// Boxes > Scan a code: adds the box whose code another device shows and
  /// connects the two. The open box takes no part in it.
  Future<void> addBoxByCode() async {
    final registry = vaultRegistry;
    if (registry == null || !await saveToLeave() || !context.mounted) return;
    final code = await askPairingCode(context);
    if (code == null || !context.mounted) return;
    // A code without a name is from a very old version, or is not a code.
    if (code.node.isEmpty || code.vaultName == null) {
      showSnack(context, 'This is not the code of a box');
      return;
    }
    final before = registry.active;
    final known = {for (final entry in registry.entries) entry.id};
    if (!await openVaultForCode(code) || !context.mounted) return;
    await home.showDevices(code: code);
    // Not connected after all: the empty box made for it goes again.
    final made = registry.active;
    if (!context.mounted ||
        code.space != null ||
        known.contains(made.id) ||
        made.peers.isNotEmpty ||
        !await vaultIsFresh(made.storage)) {
      return;
    }
    await home.switchVault(before);
    if (registry.activeId == before.id) {
      await home.removeVault(made, quiet: true);
    }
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
        showSnack(context, groupProblem('join the shared box', error));
      }
      return false;
    }
  }

  Future<GroupMember?> _askWho(String space, List<GroupMember> people) async =>
      context.mounted ? askWhoJoins(context, space, people) : null;

  Future<String?> _me(VaultStorage storage, GroupSpace space) =>
      groupMeOrAsk(storage, space, askWho: _askWho);

  /// Who is in the open vault: its page.
  Future<void> showPeople() async {
    final entry = vaultRegistry?.active;
    if (entry != null) await home.showVaultPage(entry);
  }

  /// The devices connected to the open vault, also one paired since it opened.
  /// While vaults change, the registry already names the next one as active.
  List<PeerEntry> get _peers => _peersOf(workspace.entry?.id);

  List<PeerEntry> _peersOf(String? id) {
    final entries = vaultRegistry?.entries ?? const <VaultEntry>[];
    return entries.where((entry) => entry.id == id).firstOrNull?.peers ??
        const [];
  }

  /// Leaves [space], or ends it for everyone when [me] owns it, tells the
  /// devices that can be reached and removes the copy here. An ended vault
  /// stays until all of them have heard it: nobody else can tell them.
  ///
  /// A [box] that is not open stays closed: the open one stays the open one.
  Future<void> end(GroupSpace space, String me, [VaultEntry? box]) async {
    final closed = box != null && box.id != workspace.entry?.id;
    final v = closed ? Vault.withStorage(box.storage) : vault;
    final entry = closed ? box : workspace.entry;
    if (v == null || entry == null) return;
    bool moved() => !closed && vault != v;
    final forEveryone = space.ownerId == me;
    final answer = await askGroupEnd(
      context,
      GroupEndDialog.before(
        space,
        forEveryone: forEveryone,
        connected: _peersOf(entry.id).isNotEmpty,
        filesStay: !VaultBin.canHold(entry),
      ),
    );
    if (answer == null || !context.mounted || moved()) return;
    if (!closed && !await saveToLeave() || !context.mounted) return;
    await guarded(context, 'end ${space.name}', () async {
      final at = DateTime.now();
      if (forEveryone) {
        await endGroupSpace(v.markedStorage, now: at);
      } else {
        await markGroupLeft(v.markedStorage, me, now: at);
      }
      _toldEnded = v;
      if (!context.mounted) return null;
      final waiting = await withProgress(
        context,
        'Telling the others',
        (_) => home.tellPeers(at, closed ? entry.id : null),
      );
      if (!context.mounted || moved()) return null;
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

  /// Removes the copy here; Undo brings [left] back into the list. A copy that
  /// could not be put back only leaves the list.
  Future<void> _remove(VaultEntry entry, String? left) =>
      !VaultBin.canHold(entry)
      ? home.forgetVault(entry, asked: true)
      : home.removeVault(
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
  Vault? _toldEnded, _askedWho;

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
      if (workspace.groupAsksWho &&
          !space.ended &&
          identical(vault, v) &&
          !identical(_askedWho, v)) {
        _askedWho = v;
        await _me(v.markedStorage, space);
        await workspace.reloadGroupRole();
      }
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
          filesStay: !VaultBin.canHold(entry),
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
          await markGroupLeft(
            v.markedStorage,
            me!,
            now: DateTime.now(),
            back: true,
          );
          _toldEnded = null;
          home.queueCloudSync();
        case null:
      }
    } catch (error, stack) {
      if (context.mounted) home.failed('close the shared box', error, stack);
    }
  }

  Future<void> sendFile(GroupSpace space, GroupFile file) async {
    final v = vault;
    if (v == null) return;
    final me = await _me(v.storage, space);
    if (me == null || !context.mounted) return;
    await sendGroupFileSaying(context, v.storage, space, file, memberId: me);
  }

  Future<void> settleCopy(GroupCopy copy) async {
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
      // The file can change who may edit, or say that the vault has ended.
      unawaited(lookGroupEnded());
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
