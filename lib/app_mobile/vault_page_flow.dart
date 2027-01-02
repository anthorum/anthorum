// Feature: vaults
import 'dart:async';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart'
    show
        GroupCopy,
        GroupSpace,
        groupCopies,
        groupLastSentPath,
        groupSeen,
        isCommentPath,
        pendingGroupChanges,
        readGroupMe,
        readGroupSpace;
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/date_format.dart' show syncAgo;
import 'package:anthorum_ui/desktop.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/load_view.dart';
import 'package:anthorum_ui/vault_storage.dart' show VaultStorage;
import '../box_facts.dart';
import '../group_spaces.dart';
import '../p2p/peer_entry.dart';
import '../p2p/sync_overview.dart';
import '../share_spaces.dart';
import '../nextcloud_sync.dart' show isNextcloudManagedVault;
import '../sync_notices.dart';
import '../sync_status.dart';
import '../vault_facts.dart';
import '../vault_p2p.dart';
import '../vault_registry.dart';
import '../widgets/join_sheet.dart';
import '../widgets/settings/sync_overview_page.dart';
import '../widgets/vault_page.dart';
import 'add_to_box_flow.dart';
import 'home_flow.dart';

/// What [VaultPageFlow] needs from the home screen besides [HomeHost].
abstract interface class VaultPageHost implements AddToBoxHost {
  Directory? get localVaultDirectory;

  Future<void> switchVault(VaultEntry entry);

  Future<void> forgetVault(VaultEntry entry);

  Future<void> deleteVault(VaultEntry entry);

  Future<void> moveVaultToAppStorage(VaultEntry entry);

  Future<void> showShares();

  Future<void> showSyncDashboard();

  Future<void> endGroup(GroupSpace space, String me, VaultEntry box);

  Future<void> sendGroupChanges(GroupSpace space, GroupFile file);

  Future<void> settleKeptCopy(GroupCopy copy);
}

/// What a vault's page shows, as read just now.
typedef _Loaded = ({
  VaultFacts facts,
  String status,
  Map<String, DateTime> seen,
  int pending,
  bool sentBefore,
  List<GroupCopy> copies,
});

/// The page of one vault (More > Vaults, About this vault, Devices).
class VaultPageFlow extends HomeFlow<VaultPageHost> {
  VaultPageFlow(super.home);

  var _switching = false;

  /// The Add page of any box.
  late final add = AddToBoxFlow(home);

  /// Every registered vault with its people, for the Vaults sheet.
  Future<List<VaultFacts>> allFacts() =>
      boxFacts(vaultRegistry?.entries ?? const <VaultEntry>[]);

  /// A tap in the list of boxes opens [entry]. Only the first such tap shows
  /// its page, so that a person knows what a box has; later the page is behind
  /// the row's own button.
  Future<void> openFromList(VaultEntry entry) async {
    final registry = vaultRegistry;
    if (registry == null) return;
    if (registry.boxPageShown) return _openOnly(entry);
    await guarded(context, 'open ${entry.name}', () async {
      await registry.setBoxPageShown();
      return null;
    });
    await showVaultPage(entry);
  }

  /// Opens [entry] on the first screen, over which nothing stays.
  Future<void> _openOnly(VaultEntry entry) async {
    Navigator.of(context).popUntil((route) => route.isFirst);
    await guarded(context, 'open ${entry.name}', () async {
      await home.switchVault(entry);
      return null;
    });
  }

  /// Returns when the page is closed.
  Future<void> showVaultPage(VaultEntry entry) async {
    if (vaultRegistry == null || !context.mounted) return;
    // A device that does not know who the person is asks first.
    await guarded(context, 'open ${entry.name}', () async {
      final storage = _storage(entry);
      final space = await readGroupSpace(storage);
      if (space != null) {
        await groupMeOrAsk(
          storage,
          space,
          askWho: (name, people) async =>
              context.mounted ? askWhoJoins(context, name, people) : null,
        );
        if (_isOpen(entry)) await workspace.reloadGroupRole();
      }
      return null;
    });
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _VaultRoute(flow: this, entry: entry),
      ),
    );
  }

  bool _isOpen(VaultEntry entry) => vaultRegistry?.activeId == entry.id;

  VaultStorage _storage(VaultEntry entry) =>
      (_isOpen(entry) ? vault?.storage : null) ?? entry.storage;

  /// The entry as registered now; null when it left the list.
  VaultEntry? _now(String id) =>
      vaultRegistry?.entries.where((e) => e.id == id).firstOrNull;

  Future<_Loaded> _load(VaultEntry entry) async {
    final storage = _storage(entry);
    final group = _isOpen(entry)
        ? await settledGroupSpace(storage)
        : await readGroupSpace(storage);
    final me = group == null ? null : await readGroupMe(storage);
    final facts = VaultFacts(
      entry,
      group: group,
      me: me,
      share: (await sharedSpaces([entry]))[entry.id],
    );
    // Without the lists of files, which take long in a big vault.
    final overview = withKeptCloudTimes(
      SyncOverview.build(
        [entry],
        activeId: vaultRegistry!.activeId,
        pausedVaults: vaultRegistry!.pausedVaults,
        waiting: null,
        cloudSyncAt: workspace.cloudSyncedAt,
      ),
      [entry],
    );
    return (
      facts: facts,
      status: vaultStatus(
        overview.vaults.single,
        overview,
        SyncActivity.instance.value,
      ),
      seen: group == null
          ? const <String, DateTime>{}
          : await groupSeen(storage),
      pending: group == null || me == null
          ? 0
          : (await pendingGroupChanges(
                  storage,
                  memberId: me,
                  now: DateTime.now(),
                ))
                // Of who only comments, nothing but their comments is taken.
                .where(
                  (c) => !group.commentsOnly(me) || isCommentPath(me, c.path),
                )
                .length,
      sentBefore: group != null && await storage.exists(groupLastSentPath),
      copies: group == null ? const <GroupCopy>[] : await groupCopies(storage),
    );
  }

  /// How the copy of [entry] on a server stands. Only the open vault knows
  /// when it last synced.
  String _backup(VaultEntry entry) {
    final folder =
        (_isOpen(entry) ? home.localVaultDirectory : null) ??
        Directory(entry.path);
    final managed = isNextcloudManagedVault(folder);
    if (entry.cloud == null && !managed) return 'No copy on a server yet';
    if (!_isOpen(entry)) {
      final at = entry.cloudSyncedAt;
      return at == null
          ? 'A copy on your Nextcloud server'
          : 'Nextcloud · synced ${syncAgo(at)}';
    }
    final kind = syncStatusKind(
      vaultOpen: vault != null,
      storageHealthy: workspace.storageHealthy ?? true,
      cloudConfigured: workspace.cloud?.isReady ?? false,
      desktopManaged: managed,
      syncing: workspace.syncing,
      error: workspace.syncError,
      conflicts: workspace.syncConflicts.length,
      waiting: workspace.pagesWaiting,
      result: workspace.lastSync,
      reviews: workspace.syncReviews.length,
    );
    if (kind == SyncStatusKind.desktopManaged) return syncStatusTitle(kind);
    final at = workspace.lastSyncAt;
    final fine =
        kind == SyncStatusKind.synced || kind == SyncStatusKind.upToDate;
    final said = fine && at != null
        ? 'synced ${syncAgo(at)}'
        : syncStatusTitle(
            kind,
            conflicts: workspace.syncConflicts.length,
            waiting: workspace.pagesWaiting,
          );
    return 'Nextcloud · $said';
  }

  /// Makes [entry] the open vault. False when it did not open: nothing may
  /// then act, as it would on another vault.
  Future<bool> _open(VaultEntry entry) async {
    if (_switching) return false;
    if (!_isOpen(entry)) {
      _switching = true;
      try {
        await home.switchVault(entry);
      } finally {
        _switching = false;
      }
    }
    // The registry names a vault before the workspace has it, and also when
    // its folder did not open.
    return context.mounted &&
        _isOpen(entry) &&
        workspace.entry?.id == entry.id &&
        vault != null;
  }

  VaultPageActions _actions(
    BuildContext page,
    VaultFacts facts,
    Future<void> Function(String doing, Future<void> Function() act) run,
  ) {
    final entry = facts.entry, group = facts.group, me = facts.me;
    void onThis(String doing, Future<void> Function() act) => unawaited(
      run(doing, () async {
        if (await _open(entry)) await act();
      }),
    );
    return VaultPageActions(
      open: () => unawaited(_openOnly(entry)),
      share: () => unawaited(run('add a person', () => add.show(entry))),
      sendPages: () => onThis('send pages', home.showShares),
      addDevice: () => unawaited(run('add a device', () => add.show(entry))),
      backup: () => onThis('show the backup', home.showSyncDashboard),
      openDevice: (peer) =>
          unawaited(run('show ${peer.name}', () => _openDevice(page, peer))),
      syncDetails: () =>
          unawaited(run('show files and sync', () => _openSync(page, entry))),
      moveToAppStorage:
          Platform.isAndroid && entry.storageKind == 'android-tree'
          ? () => unawaited(
              run(
                'move ${entry.name}',
                () => home.moveVaultToAppStorage(entry),
              ),
            )
          : null,
      disconnect: () => unawaited(
        run('disconnect ${entry.name}', () => home.forgetVault(entry)),
      ),
      remove: !facts.alone && group != null && me != null
          ? () => unawaited(
              run('end ${group.name}', () => home.endGroup(group, me, entry)),
            )
          : () => unawaited(
              run('delete ${entry.name}', () => home.deleteVault(entry)),
            ),
      openPerson: (person) => unawaited(
        run('show ${person.name}', () => add.showPerson(entry, person.id)),
      ),
      sendFile: group == null
          ? null
          : (file) => onThis(
              'send the file',
              () => home.sendGroupChanges(group, file),
            ),
      settleCopy: (copy) =>
          onThis('settle the copy', () => home.settleKeptCopy(copy)),
    );
  }

  Future<void> _openDevice(BuildContext page, PeerEntry peer) async {
    final pages = home.syncPages(vaultRegistry!);
    final data = await pages.load();
    final device = data.devices
        .where((d) => d.nodeId == peer.nodeId)
        .firstOrNull;
    if (device == null || !page.mounted) return;
    // Not disposed: the page still listens while it slides away.
    final latest = ValueNotifier<SyncOverview?>(data);
    await Navigator.of(page).push(
      MaterialPageRoute<void>(
        builder: (_) => SyncDevicePage(
          device: device,
          data: data,
          actions: pages.actions,
          knownTags: _tags(data),
          latest: latest,
          onChanged: () async => latest.value = await pages.load(),
          activity: SyncActivity.instance,
          onAdd: (vaultId) async {
            final entry = vaultRegistry?.entries
                .where((e) => e.id == vaultId)
                .firstOrNull;
            if (entry != null) await add.show(entry);
          },
        ),
      ),
    );
  }

  Future<void> _openSync(BuildContext page, VaultEntry entry) async {
    final pages = home.syncPages(vaultRegistry!);
    final data = await pages.load();
    final shown = data.vaults.where((v) => v.id == entry.id).firstOrNull;
    if (shown == null || !page.mounted) return;
    // Not disposed: the page still listens while it slides away.
    final latest = ValueNotifier<SyncOverview?>(data);
    await Navigator.of(page).push(
      MaterialPageRoute<void>(
        builder: (_) => SyncVaultPage(
          vault: shown,
          data: data,
          actions: pages.actions,
          knownTags: _tags(data),
          activity: SyncActivity.instance,
          latest: latest,
          onChanged: () async => latest.value = await pages.load(),
          showDevices: false,
        ),
      ),
    );
  }

  List<String> _tags(SyncOverview data) =>
      {...suggestedDeviceTags, ...data.tags}.toList()..sort();
}

// No frame: loads VaultPage, which is framed
// Surface: moreVaults
class _VaultRoute extends StatefulWidget {
  const _VaultRoute({required this.flow, required this.entry});

  final VaultPageFlow flow;
  final VaultEntry entry;

  @override
  State<_VaultRoute> createState() => _VaultRouteState();
}

class _VaultRouteState extends State<_VaultRoute> {
  var _version = 0;
  var _loaded = false;

  /// Runs [act], which may open a page or a question above this one, then
  /// reads the vault again, or closes this page when the vault left the list.
  Future<void> _run(String doing, Future<void> Function() act) async {
    await guarded(context, doing, () async {
      await act();
      return null;
    });
    if (!mounted) return;
    if (widget.flow._now(widget.entry.id) == null) {
      final route = ModalRoute.of(context);
      if (route != null) Navigator.of(context).removeRoute(route);
      return;
    }
    setState(() => _version++);
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.flow._now(widget.entry.id) ?? widget.entry;
    return Scaffold(
      // The page has its own bar; this one is for loading and a failed load.
      appBar: _loaded ? null : AppBar(title: Text(entry.name)),
      body: LoadView<_Loaded>(
        doing: 'show ${entry.name}',
        reloadOn: _version,
        load: () async {
          final loaded = await widget.flow._load(entry);
          if (mounted && !_loaded) setState(() => _loaded = true);
          return loaded;
        },
        builder: (context, loaded) => VaultPage(
          facts: loaded.facts,
          isOpen: widget.flow._isOpen(loaded.facts.entry),
          device: isDesktopTarget(Theme.of(context).platform)
              ? 'computer'
              : 'phone',
          status: loaded.status,
          backupLine: widget.flow._backup(loaded.facts.entry),
          seen: loaded.seen,
          pending: loaded.pending,
          sentBefore: loaded.sentBefore,
          copies: loaded.copies,
          actions: widget.flow._actions(context, loaded.facts, _run),
        ),
      ),
    );
  }
}
