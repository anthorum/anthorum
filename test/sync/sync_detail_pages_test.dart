import 'dart:convert';
import 'dart:io';

import 'package:anthorum/nextcloud_sync.dart' show NextcloudConfig;
import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/p2p/sync_attention.dart';
import 'package:anthorum/p2p/sync_overview.dart';
import 'package:anthorum/p2p/sync_record.dart';
import 'package:anthorum/sync_notices.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/settings/sync_overview_page.dart';
import 'package:flutter/services.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/temp_dir.dart';

const _nodeId = 'node-studio-0001';

SyncOverview _overview() {
  final now = DateTime.now().toUtc();
  final studio = PeerEntry(
    nodeId: _nodeId,
    name: 'Studio PC',
    pairedAt: now.subtract(const Duration(days: 9)),
    lastSyncAt: now.subtract(const Duration(minutes: 4)),
    lastRoute: 'relay',
  );
  return SyncOverview.build([
    const VaultEntry(id: 'v1', name: 'Allotment', path: '/v/allotment'),
    VaultEntry(id: 'v2', name: 'Shed', path: '/v/shed', peers: [studio]),
  ], activeId: 'v1');
}

/// The line of a vault that syncs with Nextcloud and with no device.
String _nextcloudLine({required bool open, DateTime? at}) {
  final data = SyncOverview.build(
    const [
      VaultEntry(
        id: 'v1',
        name: 'Allotment',
        path: '/v/allotment',
        cloud: NextcloudConfig(
          serverUrl: 'https://cloud.example.org',
          username: 'ana',
          password: '',
          remoteFolder: 'Notes',
        ),
      ),
    ],
    activeId: open ? 'v1' : 'v2',
    cloudSyncAt: at,
  );
  return vaultStatus(data.vaults.single, data, null);
}

const _waiting = [
  SyncWaitingFile(vaultId: 'v2', nodeId: _nodeId, path: 'notes/soil.typ'),
  SyncWaitingFile(vaultId: 'v2', nodeId: _nodeId, path: 'files/seeds.pdf'),
];

SyncActions _actions(
  List<String> log, {
  List<SyncWaitingFile> waiting = _waiting,
  SyncRecordSize? size,
  List<String> skipped = const [],
}) => SyncActions(
  setTags: (_, _) async {},
  syncNow: (id) async {
    log.add('sync $id');
    return null;
  },
  openActivity: ({nodeId, vaultId}) async =>
      log.add('activity $nodeId $vaultId'),
  waiting: () => waiting,
  syncVault: (id) async {
    log.add('sync vault $id');
    return 'Pixel 8 can’t be reached.';
  },
  openVersions: (id) async => log.add('versions $id'),
  openFolder: (id) async => log.add('folder $id'),
  vaultSize: (_) async => size,
  skippedNames: (_) => skipped,
);

Future<void> _pump(WidgetTester tester, Widget page) async {
  tester.view.physicalSize = const Size(400, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: page));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

Widget _devicePage(SyncActions actions) {
  final data = _overview();
  return SyncDevicePage(
    device: data.devices.single,
    data: data,
    actions: actions,
    knownTags: const [],
    route: 'lan',
  );
}

Widget _vaultPage(SyncActions actions) {
  final data = _overview();
  return SyncVaultPage(
    vault: data.vaults.last,
    data: data,
    actions: actions,
    knownTags: const [],
  );
}

void main() {
  testWidgets('an open device page follows newer data after Resume', (
    tester,
  ) async {
    SyncOverview data(String route) => SyncOverview.build([
      VaultEntry(
        id: 'v1',
        name: 'Allotment',
        path: '/v/allotment',
        peers: [
          PeerEntry(
            nodeId: _nodeId,
            name: 'Studio PC',
            pairedAt: DateTime.utc(2026),
            lastSyncAt: DateTime.utc(2026, 2),
            lastRoute: route,
          ),
        ],
      ),
    ], activeId: 'v1');
    final first = data('relay');
    final latest = ValueNotifier<SyncOverview?>(first);
    await _pump(
      tester,
      SyncDevicePage(
        device: first.devices.single,
        data: first,
        actions: SyncActions(
          setTags: (_, _) async {},
          pauseDevice: (_, _) async {},
        ),
        knownTags: const [],
        latest: latest,
        onChanged: () async => latest.value = data('direct'),
      ),
    );
    expect(find.text('Via relay'), findsOneWidget);

    await _tap(tester, 'Pause syncing');
    expect(find.text('Direct'), findsOneWidget);
    expect(find.text('Via relay'), findsNothing);
  });

  testWidgets('a device page shows what waits, its history and details', (
    tester,
  ) async {
    final log = <String>[];
    await _pump(tester, _devicePage(_actions(log)));

    expect(find.text(_nodeId), findsOneWidget);
    expect(find.text('On this network'), findsOneWidget);
    expect(find.text('Via relay'), findsOneWidget);
    expect(find.text('Last seen'), findsOneWidget);
    expect(find.text('Paired since'), findsOneWidget);

    await _tap(tester, 'Activity');
    // Its vault is not the open one: Sync now still works.
    await _tap(tester, 'Sync now');
    expect(log, ['activity $_nodeId null', 'sync $_nodeId']);

    await _tap(tester, '2 changes waiting');
    expect(find.text('soil'), findsOneWidget);
    expect(find.text('seeds.pdf'), findsOneWidget);
    expect(find.text('Waiting for Studio PC · Shed'), findsNWidgets(2));
  });

  testWidgets('Give a box on a device page opens the Add page of the box', (
    tester,
  ) async {
    final data = SyncOverview.build([
      VaultEntry(
        id: 'v1',
        name: 'Allotment',
        path: '/v/allotment',
        peers: [
          PeerEntry(
            nodeId: _nodeId,
            name: 'Studio PC',
            pairedAt: DateTime.utc(2026),
          ),
        ],
      ),
      VaultEntry(id: 'v2', name: 'Thesis', path: '/v/thesis'),
    ], activeId: 'v1');
    final given = <String>[], added = <String>[];
    await _pump(
      tester,
      SyncDevicePage(
        device: data.devices.single,
        data: data,
        actions: SyncActions(
          setTags: (_, _) async {},
          giveVault: (id, _) async {
            given.add(id);
            return 1;
          },
        ),
        knownTags: const [],
        onAdd: (id) async => added.add(id),
      ),
    );
    await _tap(tester, 'Give a box');
    await tester.tap(find.widgetWithText(AppTile, 'Thesis').last);
    await tester.pumpAndSettle();
    expect(added, ['v2']);
    expect(given, isEmpty);
  });

  testWidgets('a device of someone else is offered the box at once', (
    tester,
  ) async {
    final device = OverviewDevice(
      nodeId: _nodeId,
      name: 'Studio PC',
      tags: const [],
      links: _overview().devices.single.links,
      missing: const ['Allotment'],
      owner: 'Marco',
    );
    final data = SyncOverview(
      vaults: _overview().vaults,
      devices: [device],
      offers: const [],
    );
    final given = <String>[];
    final actions = SyncActions(
      setTags: (_, _) async {},
      giveVault: (id, _) async {
        given.add(id);
        return 1;
      },
    );
    Future<void> give(Widget page, String button) async {
      await _pump(tester, page);
      await _tap(tester, button);
      await tester.tap(find.widgetWithText(AppTile, 'Allotment').last);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    }

    await give(
      SyncDevicePage(
        device: device,
        data: data,
        actions: actions,
        knownTags: const [],
        onAdd: (_) async => fail('the Add page does not offer this device'),
      ),
      'Give a box',
    );
    expect(given, ['v1']);
    await give(
      SyncOverviewPage(
        load: () async => data,
        actions: actions,
        onAdd: (_) async => fail('the Add page does not offer this device'),
      ),
      'Give it a box',
    );
    expect(given, ['v1', 'v1']);
  });

  testWidgets('the ID copies', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await _pump(tester, _devicePage(_actions([])));

    await tester.tap(find.byTooltip('Copy ID'));
    await tester.pumpAndSettle();
    expect(copied, _nodeId);
  });

  testWidgets('a vault page has its size, waiting files and actions', (
    tester,
  ) async {
    final log = <String>[];
    await _pump(
      tester,
      _vaultPage(_actions(log, size: (files: 4870, bytes: 1200000000))),
    );

    expect(find.text('4,870 files · 1.2 GB'), findsOneWidget);
    expect(find.text('For Studio PC'), findsOneWidget);
    await _tap(tester, 'Activity');
    await _tap(tester, 'Older versions');
    await _tap(tester, 'Open folder');
    await _tap(tester, 'Sync now');
    expect(log, [
      'activity null v2',
      'versions v2',
      'folder v2',
      'sync vault v2',
    ]);
    expect(find.text('Pixel 8 can’t be reached.'), findsOneWidget);
  });

  testWidgets('a choice that waits on another device opens nothing here', (
    tester,
  ) async {
    var opened = 0;
    await _pump(
      tester,
      SyncOverviewPage(
        load: () async => _overview(),
        attention: (data) => syncAttention(
          data,
          peerConflicts: {
            data.vaults.first.id: {data.devices.first.nodeId: 1},
          },
          now: DateTime.now().toUtc(),
        ),
        actions: SyncActions(
          setTags: (_, _) async {},
          syncNow: (_) async => null,
          openSync: () async => opened++,
        ),
      ),
    );
    final row = find.textContaining('to choose what to keep.');
    expect(row, findsOneWidget);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
    expect(find.byType(SyncDevicePage), findsNothing);
    expect(opened, 0);
  });

  testWidgets('a removed device is no longer counted as online', (
    tester,
  ) async {
    var paired = true;
    await _pump(
      tester,
      SyncOverviewPage(
        load: () async => paired
            ? _overview()
            : SyncOverview.build(const [
                VaultEntry(id: 'v2', name: 'Shed', path: '/v/shed'),
              ], activeId: 'v2'),
        actions: SyncActions(
          setTags: (_, _) async {},
          syncNow: (_) async => null,
          probe: (_) async => 'relay',
        ),
      ),
    );
    expect(find.textContaining(' devices online'), findsOneWidget);
    paired = false;
    await tester.pump(const Duration(seconds: 61));
    await tester.pumpAndSettle();
    expect(find.textContaining(' devices online'), findsNothing);
    expect(find.text('0 paired devices'), findsOneWidget);
  });

  testWidgets('a vault page follows its devices and a running sync', (
    tester,
  ) async {
    var paired = true;
    final activity = ValueNotifier(const SyncActivityState());
    addTearDown(activity.dispose);
    SyncOverview load() => paired
        ? _overview()
        : SyncOverview.build(const [
            VaultEntry(id: 'v1', name: 'Allotment', path: '/v/allotment'),
            VaultEntry(id: 'v2', name: 'Shed', path: '/v/shed'),
          ], activeId: 'v1');
    await _pump(
      tester,
      SyncOverviewPage(
        load: () async => load(),
        activity: activity,
        actions: SyncActions(
          setTags: (_, _) async {},
          syncNow: (_) async => null,
          remove: (_) async => paired = false,
        ),
      ),
    );
    await tester.tap(find.textContaining('Boxes ·'));
    await tester.pumpAndSettle();
    await _tap(tester, 'Shed');

    activity.value = const SyncActivityState(
      vault: 'Shed',
      label: 'Syncing 40/113',
      running: {'Shed': 'Syncing 40/113'},
    );
    await tester.pump();
    expect(find.textContaining('40'), findsOneWidget);
    activity.value = const SyncActivityState();
    await tester.pumpAndSettle();
    expect(find.textContaining('40'), findsNothing);

    await _tap(tester, 'Studio PC');
    await _tap(tester, 'Remove device');
    await tester.tap(find.byType(FilledButton).last);
    await tester.pumpAndSettle();
    expect(find.text('Shed'), findsOneWidget, reason: 'the vault page');
    expect(find.text('Studio PC'), findsNothing);
  });

  testWidgets('a vault page leaves out what it does not know', (tester) async {
    await _pump(tester, _vaultPage(_actions([], waiting: const [])));

    expect(find.text('Files'), findsNothing);
    expect(find.text('Waiting'), findsNothing);
    expect(find.textContaining('skipped'), findsNothing);
  });

  testWidgets('the table of waiting files names them like the cards', (
    tester,
  ) async {
    await _pump(
      tester,
      const SyncWaitingPage(
        files: [
          SyncWaitingFile(
            vaultId: 'v1',
            nodeId: 'pixel',
            path: 'notes/garden.typ',
          ),
        ],
        deviceNames: {'pixel': 'Pixel 8'},
        vaultNames: {'v1': 'Allotment'},
      ),
    );
    await tester.tap(find.byKey(const Key('list-layout')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Table'));
    await tester.pumpAndSettle();
    expect(find.text('garden'), findsOneWidget);
    expect(find.textContaining('notes/garden.typ'), findsNothing);
  });

  testWidgets('files skipped for their names are listed', (tester) async {
    await _pump(
      tester,
      _vaultPage(_actions([], skipped: const ['notes/a:b.typ'])),
    );

    await _tap(tester, '1 file skipped for its name');
    expect(find.text('notes/a:b.typ'), findsOneWidget);
  });

  test('a vault without devices says when Nextcloud last had it', () {
    expect(
      _nextcloudLine(open: true, at: DateTime.now()),
      'Open · saved to Nextcloud just now',
    );
    expect(_nextcloudLine(open: true), 'Open · not synced yet');
    // The computer's Nextcloud app keeps this folder.
    final kept = SyncOverview.build([
      VaultEntry(
        id: 'v1',
        name: 'Allotment',
        path: '${Platform.environment['HOME']}/Nextcloud/Allotment',
      ),
    ], activeId: 'v1');
    expect(vaultStatus(kept.vaults.single, kept, null), 'Open · on Nextcloud');
    // Nothing is known about a closed one: it does not say "not synced".
    expect(_nextcloudLine(open: false), 'On Nextcloud');
  });

  test('the size comes from the saved sync record', () async {
    final root = await Directory.systemTemp.createTemp('sync-record-');
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    await vault.ensureCreated();
    expect(await readSyncRecordSize(vault.storage), isNull);

    await vault.storage.writeText(
      '.anthorum/sync_state.peer-abc.json',
      jsonEncode({
        'cursors': {
          'notes/soil.typ': {'localSize': 700},
          'files/seeds.pdf': {'localSize': 300},
        },
      }),
    );
    expect(await readSyncRecordSize(vault.storage), (files: 2, bytes: 1000));
  });
}
