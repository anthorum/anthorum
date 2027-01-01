// Devices, sync and shares: a made-up second device and made-up vaults.
import 'dart:convert';
import 'dart:io';

import 'package:anthorum/p2p/p2p_service.dart';
import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/p2p/sync_history.dart';
import 'package:anthorum/p2p/sync_overview.dart';
import 'package:anthorum/sync_review.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_facts.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/background_sync_notice.dart';
import 'package:anthorum/widgets/settings/devices_page.dart';
import 'package:anthorum/widgets/settings/pair_confirm_sheet.dart';
import 'package:anthorum/widgets/settings/sync_changes_page.dart';
import 'package:anthorum/widgets/settings/sync_overview_page.dart';
import 'package:anthorum/widgets/settings/sync_review_page.dart';
import 'package:anthorum/widgets/settings/sync_versions_page.dart';
import 'package:anthorum/widgets/share_sheets.dart';
import 'package:anthorum/widgets/sync_conflict_dialog.dart';
import 'package:anthorum/widgets/vault_page.dart';
import 'package:anthorum_core/anthorum_core.dart' show GroupMember, GroupSpace;

import '../memory_vault.dart';
import 'every_page.dart';

final Map<String, OpenPage> devicePages = {
  // Its buttons open _PairingScanner and _TypeCodeDialog.
  'DevicesPage': (context) => openPage(
    context,
    DevicesPage(service: _OtherDevice(), vaultName: 'Journal', noteCount: 12),
  ),
  'SyncOverviewPage': (context) => openPage(
    context,
    SyncOverviewPage(
      thisDevice: 'Test phone',
      load: () async => _overview(),
      actions: _actions,
    ),
  ),
  'SyncDevicePage': (context) {
    final data = _overview();
    return openPage(
      context,
      SyncDevicePage(
        device: data.devices.first,
        data: data,
        actions: _actions,
        route: 'lan',
        knownTags: const ['family', 'lab'],
      ),
    );
  },
  'SyncChangesPage': (context) => openPage(
    context,
    SyncChangesPage(
      load: () async => _changes(),
      deviceNames: _deviceNames,
      vaultNames: _vaultNames,
      onOpen: (_) async => null,
    ),
  ),
  'SyncWaitingPage': (context) => openPage(
    context,
    const SyncWaitingPage(
      files: [
        SyncWaitingFile(
          vaultId: 'journal',
          nodeId: 'tablet',
          path: 'notes/garden.typ',
        ),
        SyncWaitingFile(
          vaultId: 'journal',
          nodeId: 'tablet',
          path: 'daily/2026-12-10.typ',
        ),
      ],
      deviceNames: _deviceNames,
      vaultNames: _vaultNames,
    ),
  ),
  'SyncSkippedPage': (context) => openPage(
    context,
    const SyncSkippedPage(paths: ['notes/What: a plan?.typ', 'assets/a|b.png']),
  ),
  'SyncReviewPage': (context) => openPage(
    context,
    SyncReviewPage(
      review: SyncReview(
        remote: null,
        at: DateTime(2026, 12, 10, 9).toUtc(),
        items: const [
          SyncReviewItem(
            path: 'notes/garden.typ',
            action: SyncReviewAction.delete,
            here: false,
          ),
          SyncReviewItem(
            path: 'notes/books.typ',
            action: SyncReviewAction.change,
            here: true,
          ),
        ],
      ),
      remoteName: 'Nextcloud',
      titleOf: (path) => path.split('/').last,
      onAnswer: (_) async => true,
    ),
  ),
  // Behind it: the sheet of one version, with Restore.
  'SyncVersionsPage': (context) async {
    final dir = await Directory.systemTemp.createTemp('every-page-versions');
    final vault = Vault(dir);
    await vault.ensureCreated();
    for (final (at, text) in [
      (DateTime(2026, 12, 10, 9, 14), '= Garden\n\nTomatoes by the wall.\n'),
      (DateTime(2026, 12, 9, 18, 30), '= Garden\n\nTomatoes in the shade.\n'),
    ]) {
      await vault.storage.writeText(
        '.anthorum/undo/sync-${at.microsecondsSinceEpoch}/notes/garden.typ',
        text,
      );
    }
    if (!context.mounted) return;
    await openPage(context, SyncVersionsPage(vault: vault));
  },
  'GiveVaultSheet': (context) {
    final data = _overview();
    return openSheet(
      context,
      GiveVaultSheet(
        data: data,
        targets: data.devices,
        title: 'Give a box to family',
        everyone: 'Every family device has it',
      ),
    );
  },
  'VaultOfferSheet': (context) =>
      openSheet(context, VaultOfferSheet(offer: _overview().offers.first)),
  'RenameDeviceDialog': (context) =>
      openDialog(context, const RenameDeviceDialog(name: 'Kitchen tablet')),
  'PairConfirmSheet': (context) => openSheet(
    context,
    const PairConfirmSheet(
      theirVault: 'Family tree',
      theirNotes: 120,
      myVault: 'Journal',
      myNotes: 12,
    ),
  ),
  'KeepSyncingDialog': (context) =>
      openDialog(context, const KeepSyncingDialog(manufacturer: 'huawei')),
  'SyncConflictDialog': (context) => openDialog(
    context,
    SyncConflictDialog(
      path: 'daily/2026-12-10.typ',
      localText: _here,
      remoteText: _there,
      localBytes: utf8.encode(_here).length,
      remoteBytes: utf8.encode(_there).length,
      remoteExists: true,
      readsAsPage: (_) async => true,
      localTime: DateTime(2026, 12, 10, 9, 41),
      remoteTime: DateTime(2026, 12, 10, 10, 12),
    ),
  ),
  'VaultPage': (context) => openPage(
    context,
    const VaultPage(
      facts: VaultFacts(
        VaultEntry(
          id: 'reading-group',
          name: 'Reading group',
          path: '/v/group',
        ),
        group: GroupSpace(
          id: 'reading-group',
          name: 'Reading group',
          members: [
            GroupMember(id: 'ines', name: 'Ines', transports: ['p2p']),
            GroupMember(id: 'oskar', name: 'Oskar', transports: ['file']),
          ],
        ),
        me: 'ines',
      ),
      isOpen: true,
      device: 'phone',
      status: 'Synced 3 hours ago',
      backupLine: 'No copy on a server yet',
      actions: VaultPageActions(),
      pending: 3,
      copies: [
        (
          copy: 'notes/02-research (from Oskar).typ',
          of: 'notes/02-research.typ',
          from: 'oskar',
        ),
      ],
      sentBefore: true,
    ),
  ),
  'SharePassphraseDialog': (context) => openDialog(
    context,
    SharePassphraseDialog(
      name: 'Family tree',
      passphrase: 'kebu-trax-mipo-dwen-safy',
      onCopy: () {},
    ),
  ),
  'OpenSharePassphraseDialog': (context) =>
      openDialog(context, const OpenSharePassphraseDialog(wrong: true)),
  'ShareInviteDialog': (context) => openDialog(
    context,
    ShareInviteDialog(name: 'Family tree', code: 'TYLOG1TEST', onCopy: () {}),
  ),
  'JoinShareDialog': (context) =>
      openDialog(context, const JoinShareDialog(owner: 'Ines')),
};

const _deviceNames = {'tablet': 'Kitchen tablet'};
const _vaultNames = {'journal': 'Journal', 'family': 'Family tree'};

/// One of each kind: changed, sent, deleted and renamed.
List<SyncChangeEntry> _changes() => [
  for (final (hour, vault, path, kind, incoming, title) in [
    (9, 'journal', 'notes/garden.typ', SyncChangeKind.changed, true, 'Garden'),
    (8, 'journal', 'notes/books.typ', SyncChangeKind.changed, false, 'Books'),
    (7, 'journal', 'assets/map.png', SyncChangeKind.deleted, true, null),
    (6, 'family', 'notes/recipes.typ', SyncChangeKind.renamed, true, 'Recipes'),
  ])
    SyncChangeEntry(
      vaultId: vault,
      title: title,
      change: SyncChange(
        at: DateTime(2026, 12, 10, hour).toUtc(),
        path: path,
        kind: kind,
        incoming: incoming,
        remote: 'tablet',
      ),
    ),
];

const _here = '= 10 December\n- 09:12 Draft agenda\n- 09:40 Call with Ines\n';
const _there = '= 10 December\n- 09:12 Draft agenda\n- 10:05 Lunch at noon\n';

/// Two made-up devices: one on the same router, one that is away.
SyncOverview _overview() {
  final now = DateTime.now().toUtc();
  PeerEntry peer(String id, String name, Duration ago, String route) =>
      PeerEntry(
        nodeId: id,
        name: name,
        pairedAt: now.subtract(const Duration(days: 9)),
        lastSyncAt: now.subtract(ago),
        lastRoute: route,
      );
  final tablet = peer(
    'tablet',
    'Kitchen tablet',
    const Duration(hours: 3),
    'lan',
  );
  return SyncOverview.build(
    [
      VaultEntry(
        id: 'journal',
        name: 'Journal',
        path: '/v/journal',
        peers: [
          tablet,
          peer('laptop', 'Old laptop', const Duration(days: 1), 'direct'),
        ],
      ),
      VaultEntry(
        id: 'family',
        name: 'Family tree',
        path: '/v/family',
        peers: [tablet],
      ),
      const VaultEntry(id: 'reading', name: 'Reading', path: '/v/reading'),
    ],
    activeId: 'journal',
    tags: const {
      'tablet': ['family'],
    },
    waiting: const {
      'journal': {
        'laptop': {'notes/a.typ', 'notes/b.typ'},
      },
    },
    offers: [
      PendingVaultOffer(
        from: 'tablet',
        fromName: 'Kitchen tablet',
        vaultName: 'Recipes',
        offeredAt: now,
      ),
    ],
  );
}

final _actions = SyncActions(
  setTags: (_, _) async {},
  addDevice: () async {},
  syncNow: (_) async => null,
  giveVault: (_, nodes) async => nodes.length,
  answerOffer: (_, _) async => true,
  remove: (_) async {},
  rename: (_, _) async {},
  pauseDevice: (_, _) async {},
  pauseVault: (_, _) async {},
  probe: (id) async => id == 'tablet' ? 'lan' : 'offline',
);

/// Hands out and takes codes without a network.
class _OtherDevice extends P2pService {
  _OtherDevice()
    : super(
        vaultId: 'journal',
        vault: Vault.withStorage(MemoryVault()),
        peers: () => const [],
        savePeers: (_) async {},
        syncPeer: (_) async => true,
      );

  @override
  bool get running => true;

  @override
  Future<String> pairingCode() async => 'TYLOG1TESTCODE';

  @override
  Future<PeerEntry> pair(String code) async =>
      PeerEntry(nodeId: 'new', name: 'New tablet', pairedAt: DateTime.now());

  @override
  Future<void> syncAll({bool patient = false, bool ask = false}) async {}
}
