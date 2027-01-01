// Feature: vaults
// Surface: entityOwnVault
import 'dart:async';

import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/project_vault.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/progress_dialog.dart';
import 'package:anthorum_ui/ds/remove_asks.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:material_ui/material_ui.dart';

import '../project_vaults.dart';
import '../vault_bin.dart' show deletedKeptDays;
import '../vault_registry.dart';
import '../widgets/project_vault_sheet.dart';
import 'home_flow.dart';

/// What [ProjectVaultFlow] needs from the home screen besides [HomeHost].
abstract interface class ProjectVaultHost implements HomeHost {
  Future<void> switchVault(VaultEntry entry);

  /// False when it is still there.
  Future<bool> removeVault(
    VaultEntry entry, {
    Future<void> Function()? onBack,
    bool quiet,
  });

  /// Stops the sync of a vault that is not open, and waits for what is still
  /// arriving; [syncClosedP2p] starts it again.
  Future<void> leaveClosedVault(String id);
  Future<void> syncClosedP2p();

  /// Moves the editor off [pages]; false when the open one was not saved.
  Future<bool> leavePages(Set<String> pages);

  /// Offers a vault to paired devices; how many took the offer in.
  Future<int> giveVault(String vaultId, List<String> nodeIds);
}

/// A project or trip into a vault of its own, and back.
class ProjectVaultFlow extends HomeFlow<ProjectVaultHost> {
  ProjectVaultFlow(super.home);

  /// Where the vault of the project [id] is on this device.
  Future<String?> folderOf(String id) async {
    final registry = vaultRegistry;
    if (registry == null) return null;
    final entry = await findProjectVault(registry, id);
    return entry == null || entry.storageKind == 'android-tree'
        ? null
        : entry.path;
  }

  Future<void> openOwn(String id) async {
    final registry = vaultRegistry;
    if (registry == null) return;
    final entry = await findProjectVault(registry, id);
    if (entry != null) {
      await home.switchVault(entry);
    } else if (context.mounted) {
      showSnack(context, 'That box is not on this device.');
    }
  }

  /// Shows what goes with [project], and moves or copies it.
  Future<void> moveOut(NoteRef project) async {
    final opened = vault, pages = index, registry = vaultRegistry;
    if (opened == null || pages == null || registry == null) return;
    if (dirty && !await home.save(syncAfter: false)) return;
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    VaultEntry? made;
    try {
      // Its pages would go from everyone's vault, and only this person would
      // have the new one.
      final shared = await othersInVault(opened.storage);
      if (!context.mounted || vault != opened) return;
      if (shared) {
        showSnack(
          context,
          'Other people are in the box ${registry.active.name}. A project '
          'cannot move out of a shared box.',
        );
        return;
      }
      final choice = await withProgress(
        context,
        'Looking what belongs to it',
        (_) => chooseProject(opened.storage, pages, project),
      );
      if (!context.mounted || vault != opened) return;
      final active = registry.active;
      final asked = await showAppSheet<ProjectMove>(
        context,
        isScrollControlled: true,
        builder: (_) => ProjectVaultSheet(
          choice: choice,
          devices: [for (final peer in active.peers) peer.name],
          nextcloud: active.cloud != null,
        ),
      );
      if (asked == null || !context.mounted || vault != opened) return;
      if (!asked.keep && !await home.leavePages(asked.paths)) {
        if (context.mounted) {
          showSnack(context, 'Could not save the open page.');
        }
        return;
      }
      if (!context.mounted || vault != opened) return;
      final entry = await withProgress(
        context,
        asked.keep ? 'Copying' : 'Moving',
        (progress) async {
          final entry = made = await makeProjectVault(
            registry,
            active,
            asked.name,
          );
          await moveProject(
            main: opened.storage,
            target: entry.storage,
            // The index can be newer than the list the person saw.
            index: index ?? pages,
            project: project,
            paths: asked.paths,
            name: entry.name,
            folder: entry.storageKind == 'android-tree' ? null : entry.path,
            device: registry.deviceId,
            keep: asked.keep,
            onProgress: (done, total) =>
                progress.say('$done of $total', done: done / total),
          );
          return entry;
        },
      );
      made = null;
      if (!asked.keep && vault == opened) {
        await workspace.reloadMounts();
        workspace.queueCloudSync();
        await openPath(project.path);
      }
      final offered = asked.offer
          ? await home.giveVault(entry.id, [
              for (final peer in active.peers) peer.nodeId,
            ])
          : 0;
      if (!context.mounted) return;
      showSnack(
        context,
        [
          asked.keep
              ? '${project.title} is copied to the box ${entry.name}.'
              : '${project.title} is in the box ${entry.name} now.',
          if (offered > 0)
            'Accept it on your other device in Settings > Devices.'
          else if (asked.offer)
            'Your other devices were not reachable: offer it to them in '
                'Settings > Devices.',
        ].join(' '),
        action: SnackBarAction(
          label: 'Open',
          onPressed: () => unawaited(home.switchVault(entry)),
        ),
      );
    } catch (error, stack) {
      // When files could not be written back, theirs is one more copy.
      final lost = error is ProjectNotMoved && error.lost.isNotEmpty;
      if (made case final entry? when !lost) await _dropMade(registry, entry);
      if (vault == opened) {
        await workspace.reloadMounts();
      }
      showError(
        messenger,
        'move ${project.title}',
        error is ProjectNotMoved && !lost ? error.cause : error,
        stack: stack,
      );
    }
  }

  /// Takes away the vault that was made for a move that did not happen.
  Future<void> _dropMade(VaultRegistry registry, VaultEntry entry) async {
    try {
      await registry.delete(entry);
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('drop a new vault', error, stack));
    }
  }

  /// Brings the project of the page [stub] back from its own vault, which goes
  /// to Recently deleted.
  Future<void> putBack(NoteRef stub) async {
    final opened = vault, registry = vaultRegistry;
    final id = ownVaultOf(stub);
    if (opened == null || registry == null || id == null) return;
    final messenger = ScaffoldMessenger.of(context);
    var stopped = false;
    try {
      final entry = await findProjectVault(registry, id);
      if (!context.mounted || vault != opened) return;
      if (entry == null) {
        showSnack(
          context,
          'The box of ${stub.title} is not on this device. Put it back on '
          'the device that has it.',
        );
        return;
      }
      final shared = await othersInVault(entry.storage);
      if (!context.mounted || vault != opened) return;
      if (shared) {
        showSnack(
          context,
          'Other people are in the box ${entry.name}. Leave it or delete it '
          'for everyone, bring it back from Recently deleted, then try again.',
        );
        return;
      }
      final yes = await confirmPutProjectBack(
        context,
        stub.title,
        vault: entry.name,
        place: registry.active.name,
      );
      if (!yes || !context.mounted || vault != opened) return;
      if (!await home.leavePages({stub.path}) || !context.mounted) return;
      await withProgress(context, 'Putting it back', (progress) async {
        // A file that arrives after the files are listed would only be in
        // the vault that goes to the bin.
        stopped = true;
        await home.leaveClosedVault(entry.id);
        await putProjectBack(
          main: opened.storage,
          from: entry.storage,
          id: id,
          device: registry.deviceId,
          onProgress: (done, total) =>
              progress.say('$done of $total', done: done / total),
        );
      });
      if (vault == opened) {
        await workspace.reloadMounts();
        await workspace.reloadKindRegistry();
        workspace.queueCloudSync();
        await openPath(stub.path);
      }
      stopped = false;
      final gone = await home.removeVault(entry, quiet: true);
      if (!context.mounted) return;
      showSnack(
        context,
        gone
            ? '${stub.title} is back. The box ${entry.name} stays in '
                  'Recently deleted for $deletedKeptDays days.'
            : '${stub.title} is back. The box ${entry.name} could not be '
                  'deleted and is still in your list of boxes.',
      );
    } on ProjectNotAllHere catch (notHere) {
      // Its text is written for the person.
      if (context.mounted) showSnack(context, notHere.toString());
    } catch (error, stack) {
      showError(messenger, 'put ${stub.title} back', error, stack: stack);
    } finally {
      if (stopped) unawaited(home.syncClosedP2p());
    }
  }

  /// When a vault opens: a move that a stop of the app cut off is undone, and
  /// the vault that was made for it goes to Recently deleted.
  Future<void> settle() async {
    final opened = vault, registry = vaultRegistry;
    if (opened == null || registry == null) return;
    try {
      final undone = await settleProjectMoves(
        opened.storage,
        device: registry.deviceId,
      );
      if (undone.isEmpty || vault != opened) return;
      for (final id in undone.keys) {
        final entry = await findProjectVault(registry, id);
        if (entry != null && entry.id != registry.activeId) {
          await home.removeVault(entry, quiet: true);
        }
      }
      await workspace.reloadMounts();
      workspace.queueCloudSync();
      if (!context.mounted) return;
      showSnack(
        context,
        'Anthorum closed while it moved ${undone.values.join(', ')}. '
        'Everything is back; move it again if you want.',
      );
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('settle a move', error, stack));
    }
  }
}
