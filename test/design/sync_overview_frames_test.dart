import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/p2p/bluetooth_sync.dart';
import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/p2p/sync_attention.dart';
import 'package:anthorum/p2p/sync_overview.dart';
import 'package:anthorum/sync_notices.dart';
import 'package:anthorum/sync_when.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/remove_asks.dart';
import 'package:anthorum/widgets/add_to_box_page.dart';
import 'package:anthorum/widgets/settings/sync_overview_page.dart';
import 'package:anthorum_core/anthorum_core.dart' show GroupMember;

import '../support/fake_bluetooth.dart';
import 'support/frame_digest.dart';
import 'support/frame_spec.dart';
import 'support/screen_compare.dart';

final _offer = PendingVaultOffer(
  from: 'mac',
  fromName: 'MacBook Air',
  vaultName: 'Recipes',
  offeredAt: DateTime.utc(2026, 12, 15, 15),
);

SyncOverview overview({
  List<PendingVaultOffer> offers = const [],
  List<String> pausedDevices = const [],
}) {
  final now = DateTime.now().toUtc();
  final paired = now.subtract(const Duration(days: 9));
  PeerEntry peer(
    String id,
    String name, {
    Duration? ago,
    String route = 'direct',
    List<String> shares = const [],
  }) => PeerEntry(
    nodeId: id,
    name: name,
    pairedAt: paired,
    lastSyncAt: ago == null
        ? null
        : now.subtract(ago + const Duration(seconds: 5)),
    confirmedAt: ago == null
        ? null
        : now.subtract(ago + const Duration(seconds: 5)),
    // The Mac still has an older version.
    confirms: ago == null ? null : id != 'mac',
    lastRoute: route,
    shares: shares,
  );
  return SyncOverview.build(
    [
      VaultEntry(
        id: 'journal',
        name: 'Journal',
        path: '/v/journal',
        peers: [
          peer(
            'mac',
            'MacBook Air',
            ago: const Duration(hours: 1),
            route: 'relay',
          ),
          peer('pixel', 'Pixel 8', ago: const Duration(minutes: 4)),
        ],
        shareRecipients: [
          peer('mama', "Mama's phone", shares: const ['family-tree']),
        ],
      ),
      VaultEntry(
        id: 'family',
        name: 'Family tree',
        path: '/v/family',
        peers: [
          peer(
            'mama',
            "Mama's phone",
            ago: const Duration(hours: 3),
            route: 'lan',
          ),
          peer('pixel', 'Pixel 8', ago: const Duration(days: 1)),
        ],
      ),
      const VaultEntry(id: 'thesis', name: 'Thesis', path: '/v/thesis'),
    ],
    activeId: 'journal',
    tags: const {
      'mama': ['family'],
    },
    waiting: const {
      'journal': {
        'pixel': {'notes/garden.typ', 'daily/2026/12/2026-12-20.typ'},
      },
    },
    offers: offers,
    pausedDevices: pausedDevices,
  );
}

/// Mac via relay, Mama's phone on the same router, Pixel offline.
const _routes = {'mac': 'relay', 'mama': 'lan', 'pixel': 'offline'};

/// Mama's phone is near and Bluetooth is on.
Future<BluetoothSync> _bluetooth() async {
  final phone = FakeBluetooth()
    ..chosen = true
    ..links = [
      {'peer': 'mama', 'kind': 'le', 'speed': 61200},
    ]
    ..speeds = {
      'mama': {'kind': 'le', 'speed': 61200, 'at': 0},
    };
  final bluetooth = phone.sync();
  await bluetooth.follow('self', ['mama']);
  return bluetooth;
}

SyncWhen _when() => SyncWhen()
  ..start(
    paces: const {'mobile': 'halfHour', 'roaming': 'day'},
    lastAt: DateTime.now(),
  )
  ..stop();

SyncActions _actions({
  BluetoothSync? bluetooth,
  SyncWhen? when,
  List<(String, List<String>)>? given,
  List<String>? log,
}) => SyncActions(
  bluetooth: bluetooth,
  when: when,
  setTags: (id, tags) async => log?.add('tags $id ${tags.join(',')}'),
  addDevice: () async => log?.add('add'),
  syncNow: (_) async => null,
  giveVault: (vault, nodes) async {
    given?.add((vault, nodes));
    return nodes.length;
  },
  answerOffer: (_, _) async => true,
  remove: (id) async => log?.add('remove $id'),
  rename: (id, name) async => log?.add('rename $id $name'),
  pauseDevice: (id, paused) async => log?.add('pause $id $paused'),
  pauseVault: (id, paused) async => log?.add('pause vault $id $paused'),
  probe: (id) async => _routes[id] ?? 'offline',
  openSync: () async {},
  openActivity: ({nodeId, vaultId}) async =>
      log?.add('activity ${nodeId ?? vaultId}'),
  syncVault: (_) async => null,
  openVersions: (id) async => log?.add('versions $id'),
  openFolder: (_) async {},
  waiting: () => const [
    SyncWaitingFile(
      vaultId: 'journal',
      nodeId: 'pixel',
      path: 'notes/garden.typ',
    ),
    SyncWaitingFile(
      vaultId: 'journal',
      nodeId: 'pixel',
      path: 'daily/2026/12/2026-12-20.typ',
    ),
  ],
  vaultSize: (_) async => (files: 4870, bytes: 1288490188),
  skippedNames: (_) => const ['notes/What: a plan?.typ', 'assets/a|b.png'],
);

ValueNotifier<SyncActivityState> _syncing() => ValueNotifier(
  const SyncActivityState(
    vault: 'Family tree',
    label: 'Syncing 40/113',
    running: {'Family tree': 'Syncing 40/113'},
  ),
);

Widget _dashboard(
  Brightness brightness, {
  SyncOverview Function()? load,
  SyncActions? actions,
  ValueListenable<SyncActivityState>? activity,
  List<SyncAttention> Function(SyncOverview data)? attention,
}) => MaterialApp(
  theme: anthorumTheme(brightness),
  home: SyncOverviewPage(
    // The tests that sync start on the boxes, as the list of boxes does.
    boxes: activity != null,
    load: () async => (load ?? overview)(),
    actions: actions ?? _actions(),
    activity: activity,
    attention: attention,
    thisDevice: 'Studio PC',
  ),
);

void _check(
  WidgetTester tester,
  String frame,
  Brightness brightness, {
  Set<String> unordered = const {},
  Set<String> knownDrift = const {},
}) {
  final result = compareScreen(
    tester,
    frameDigest(frameSpec(frame, brightness)),
    brightness: brightness,
    unordered: unordered,
    knownDrift: knownDrift,
  );
  expect(result.ok, isTrue, reason: result.toString());
}

Future<BuildContext> _blank(WidgetTester tester, Brightness brightness) async {
  late BuildContext page;
  await tester.pumpWidget(
    MaterialApp(
      theme: anthorumTheme(brightness),
      home: Builder(
        builder: (context) {
          page = context;
          return const Scaffold();
        },
      ),
    ),
  );
  return page;
}

Future<void> _phone(WidgetTester tester, {double height = 800}) async {
  tester.view.physicalSize = Size(360, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  // "Not reachable since HH:MM" follows the clock; frames need one text.
  setUp(() => deviceSinceLabel = (_) => '09:14');
  tearDown(() => deviceSinceLabel = sinceLabel);

  test('since labels: clock time today, else day and month', () {
    final now = DateTime(2026, 12, 20, 18, 30);
    expect(sinceLabel(DateTime(2026, 12, 20, 9, 5), now: now), '09:05');
    expect(sinceLabel(DateTime(2026, 12, 19, 23, 59), now: now), '19 Dec');
    expect(shortDeviceId('3fa9c1d2e8'), '3fa9c1');
    expect(shortDeviceId('mac'), 'mac');
  });

  test('one device across vaults: links, missing vaults, state', () {
    final data = overview();
    expect(data.devices.map((d) => d.name), [
      'MacBook Air',
      "Mama's phone",
      'Pixel 8',
    ]);
    final mama = data.devices[1];
    expect(mama.links.map((l) => l.kind), [
      DeviceLinkKind.shareTo,
      DeviceLinkKind.sync,
    ]);
    expect(mama.missing, ['Thesis']);
    expect(mama.syncsOpenVault, isFalse);
    final pixel = data.devices[2];
    expect(pixel.pending, 2);
    expect(pixel.syncsOpenVault, isTrue);
    expect(deviceState(pixel), '2 changes waiting');
    expect(data.tags, ['family']);
    expect(data.vaults.last.onlyHere, isTrue);
    expect(normalizeDeviceTag('  #Lab PCs '), 'lab-pcs');
  });

  test('device tags round-trip through vaults.json', () async {
    final dir = await Directory.systemTemp.createTemp('tags');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/vaults.json');
    final registry = VaultRegistry(file, [
      const VaultEntry(id: 'a', name: 'A', path: '/a'),
    ], 'a');
    await registry.setDeviceTags('node1', ['family', 'lab']);
    await registry.setDeviceTags('node2', ['x']);
    await registry.setDeviceTags('node2', []);
    final json = jsonDecode(await file.readAsString()) as Map;
    expect(json['deviceTags'], {
      'node1': ['family', 'lab'],
    });
  });

  test('a tag lacks a vault until each tagged device syncs it', () {
    final data = overview();
    expect(data.lacking('family', 'journal').map((d) => d.name), [
      "Mama's phone",
    ]);
    expect(data.lacking('family', 'family'), isEmpty);
  });

  test('vault offers round-trip through vaults.json', () async {
    final dir = await Directory.systemTemp.createTemp('offers');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/vaults.json');
    final registry = VaultRegistry(file, [
      const VaultEntry(id: 'a', name: 'A', path: '/a'),
    ], 'a');
    await registry.addVaultOffer(_offer);
    await registry.addVaultOffer(_offer);
    final json = jsonDecode(await file.readAsString()) as Map;
    expect(json['vaultOffers'], hasLength(1));
    expect(json['vaultOffers'].first, isNot(contains('secret')));
    await registry.removeVaultOffer(_offer.id);
    expect(registry.vaultOffers, isEmpty);
  });

  test('pauses and renames round-trip through vaults.json', () async {
    final dir = await Directory.systemTemp.createTemp('pause');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/vaults.json');
    final now = DateTime.utc(2026, 12, 17);
    final registry = VaultRegistry(file, [
      VaultEntry(
        id: 'a',
        name: 'A',
        path: '/a',
        peers: [PeerEntry(nodeId: 'n1', name: 'Old', pairedAt: now)],
      ),
    ], 'a');
    await registry.setDevicePaused('n1', true);
    await registry.setVaultPaused('a', true);
    await registry.renameDevice('n1', 'Kitchen tablet');
    var json = jsonDecode(await file.readAsString()) as Map;
    expect(json['pausedDevices'], ['n1']);
    expect(json['pausedVaults'], ['a']);
    expect(json['vaults'].single['peers'].single['name'], 'Kitchen tablet');
    await registry.setDevicePaused('n1', false);
    json = jsonDecode(await file.readAsString()) as Map;
    expect(json, isNot(contains('pausedDevices')));
    final paused = overview(pausedDevices: ['pixel']).devices[2];
    expect(deviceStatus(paused, null), 'Paused');
    final data = overview();
    expect(deviceStatus(data.devices[0], 'relay'), 'Online · via relay');
    expect(
      deviceStatus(data.devices[2], 'offline'),
      'Not reachable · last seen 09:14',
    );
  });

  for (final brightness in Brightness.values) {
    testWidgets('sync_overview_page ${brightness.name} frame', (tester) async {
      await _phone(tester, height: 2400);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SyncWhen.channel,
        (_) async => 'wifi',
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SyncWhen.channel,
          null,
        ),
      );
      final when = _when();
      await when.follow();
      await tester.pumpWidget(
        _dashboard(
          brightness,
          actions: _actions(bluetooth: await _bluetooth(), when: when),
        ),
      );
      await tester.pumpAndSettle();
      _check(tester, 'sync_overview_page', brightness);

      await tester.tap(find.text('When to sync'));
      await tester.pumpAndSettle();
      _check(tester, 'sync_when_sheet', brightness);
      await tester.tap(find.byKey(const ValueKey('sync-when-roaming')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Only when I ask').last);
      await tester.pumpAndSettle();
      expect(when.paceOf(SyncNet.roaming), SyncPace.asked);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.textContaining('Roaming: only when I ask'), findsOneWidget);

      // The tag filter keeps the family devices and the vaults they get.
      await tester.tap(find.text('family · 1'));
      await tester.pumpAndSettle();
      expect(find.text('Pixel 8'), findsNothing);
      expect(find.text("Mama's phone"), findsOneWidget);
    });

    testWidgets('sync_overview_tag ${brightness.name} frame', (tester) async {
      await _phone(tester, height: 1200);
      final given = <(String, List<String>)>[];
      await tester.pumpWidget(
        _dashboard(
          brightness,
          load: () => overview(offers: [_offer]),
          actions: _actions(given: given),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('family · 1'));
      await tester.pumpAndSettle();
      _check(tester, 'sync_overview_tag', brightness);

      // Give a vault: Thesis goes to the one family device lacking it.
      await tester.tap(find.text('Give a box to family'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Thesis').last);
      await tester.pumpAndSettle();
      expect(given.single.$1, 'thesis');
      expect(given.single.$2, ['mama']);
    });

    testWidgets('sync_overview_needs ${brightness.name} frame', (tester) async {
      await _phone(tester, height: 2600);
      await tester.pumpWidget(
        _dashboard(
          brightness,
          load: () => overview(offers: [_offer]),
          attention: (data) => syncAttention(
            data,
            conflicts: const {'journal': 2},
            failed: const {'family': 'Nextcloud is out of storage space.'},
            skippedNames: const ['notes/What: a plan?.typ'],
            now: DateTime.now().toUtc(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      _check(tester, 'sync_overview_needs', brightness);

      await tester.tap(find.text('Show all'));
      await tester.pumpAndSettle();
      expect(find.text('Show all'), findsNothing);
    });

    testWidgets('sync_overview_vaults ${brightness.name} frame', (
      tester,
    ) async {
      await _phone(tester, height: 2000);
      final activity = _syncing();
      addTearDown(activity.dispose);
      await tester.pumpWidget(_dashboard(brightness, activity: activity));
      await tester.pumpAndSettle();
      _check(tester, 'sync_overview_vaults', brightness);

      // A finished sync gives the card back to what waits.
      activity.value = const SyncActivityState();
      await tester.pump();
      expect(find.text('2 changes waiting'), findsOneWidget);
      expect(find.text('Family tree · Syncing 40/113'), findsNothing);
    });

    testWidgets('sync_overview_wide ${brightness.name} frame', (tester) async {
      tester.view.physicalSize = const Size(1280, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final activity = _syncing();
      addTearDown(activity.dispose);
      await tester.pumpWidget(_dashboard(brightness, activity: activity));
      await tester.pumpAndSettle();
      // Two columns of card grids: reading order crosses the columns, so
      // the cards' texts are matched without order.
      final cards =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/sync_overview_wide_${brightness.name}.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>();
      _check(
        tester,
        'sync_overview_wide',
        brightness,
        unordered: {
          for (final text in frameDigest(cards).texts)
            if (!text.text.startsWith('This device') &&
                text.style != 'titleSmall')
              text.text,
        }..removeAll({'All', 'family'}),
      );
      expect(find.byType(SegmentedButton<bool>), findsNothing);
    });

    testWidgets('sync_device_page ${brightness.name} frame', (tester) async {
      await _phone(tester, height: 1700);
      final log = <String>[];
      final data = overview();
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: SyncDevicePage(
            device: data.devices[1],
            data: data,
            actions: _actions(log: log, bluetooth: await _bluetooth()),
            route: 'lan',
            knownTags: const ['family', 'lab'],
          ),
        ),
      );
      await tester.pumpAndSettle();
      _check(tester, 'sync_device_page', brightness);

      await tester.tap(find.text('lab'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '#Kitchen tablet');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pause syncing'));
      await tester.pumpAndSettle();
      expect(find.text('Resume syncing'), findsOneWidget);
      // On top and as the connection in Details.
      expect(find.text('Paused'), findsNWidgets(2));

      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Mama tablet');
      await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
      await tester.pumpAndSettle();
      expect(find.text('Mama tablet'), findsOneWidget);
      expect(log, [
        'tags mama family,lab',
        'tags mama family,kitchen-tablet,lab',
        'pause mama true',
        'rename mama Mama tablet',
      ]);
    });

    testWidgets('sync_vault_page ${brightness.name} frame', (tester) async {
      await _phone(tester, height: 1200);
      final log = <String>[];
      final data = overview();
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: SyncVaultPage(
            vault: data.vaults.first,
            data: data,
            actions: _actions(log: log),
            online: _routes,
            knownTags: const ['family'],
          ),
        ),
      );
      await tester.pumpAndSettle();
      _check(tester, 'sync_vault_page', brightness);
      await tester.tap(find.text('Add device'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Activity'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Older versions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pause syncing'));
      await tester.pumpAndSettle();
      expect(log, [
        'add',
        'activity journal',
        'versions journal',
        'pause vault journal true',
      ]);
      expect(find.text('Paused'), findsOneWidget);
    });

    testWidgets('sync_rename_dialog ${brightness.name} frame', (tester) async {
      await _phone(tester);
      final page = await _blank(tester, brightness);
      final name = showDialog<String>(
        context: page,
        builder: (_) => const RenameDeviceDialog(name: "Mama's phone"),
      );
      await tester.pumpAndSettle();
      _check(
        tester,
        'sync_rename_dialog',
        brightness,
        unordered: const {'Cancel'},
      );
      await tester.enterText(find.byType(TextField), '  Kitchen tablet ');
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      expect(await name, 'Kitchen tablet');
    });

    testWidgets('sync_give_vault_sheet ${brightness.name} frame', (
      tester,
    ) async {
      await _phone(tester);
      final page = await _blank(tester, brightness);
      final data = overview();
      unawaited(
        showAppSheet<String>(
          page,
          isScrollControlled: true,
          builder: (_) => GiveVaultSheet(
            data: data,
            targets: [
              for (final device in data.devices)
                if (device.tags.contains('family')) device,
            ],
            title: 'Give a box to family',
            everyone: 'Every family device has it',
          ),
        ),
      );
      await tester.pumpAndSettle();
      _check(tester, 'sync_give_vault_sheet', brightness);
    });

    testWidgets('add_to_box_page ${brightness.name} frame', (tester) async {
      await _phone(tester);
      final data = overview();
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: AddToBoxPage(
            choices: AddChoices(
              name: 'Thesis',
              where: 'Only on this phone',
              devices: [
                OverviewDevice(
                  nodeId: 'tablet',
                  name: 'Old tablet',
                  tags: const [],
                  links: data.devices.first.links,
                  missing: const [],
                ),
              ],
              people: const [
                KnownPerson(
                  member: GroupMember(id: 'marco', name: 'Marco'),
                  nodeIds: ['marco'],
                ),
              ],
            ),
            onDevice: (_) {},
            onNewDevice: () {},
            onPerson: (_, _) {},
            onNewPerson: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      _check(tester, 'add_to_box_page', brightness);
    });

    testWidgets('sync_backup_sheet ${brightness.name} frame', (tester) async {
      await _phone(tester);
      final page = await _blank(tester, brightness);
      final picked = showAppSheet<String>(
        page,
        isScrollControlled: true,
        builder: (_) => BackUpBoxSheet(boxes: overview().vaults),
      );
      await tester.pumpAndSettle();
      _check(tester, 'sync_backup_sheet', brightness);
      await tester.tap(find.text('Thesis'));
      await tester.pumpAndSettle();
      expect(await picked, 'thesis');
    });

    testWidgets('sync_vault_offer_sheet ${brightness.name} frame', (
      tester,
    ) async {
      await _phone(tester);
      final page = await _blank(tester, brightness);
      final answer = showAppSheet<bool>(
        page,
        builder: (_) => VaultOfferSheet(offer: _offer),
      );
      await tester.pumpAndSettle();
      _check(tester, 'sync_vault_offer_sheet', brightness);
      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();
      expect(await answer, isTrue);
    });

    testWidgets('sync_device_remove_dialog ${brightness.name} frame', (
      tester,
    ) async {
      await _phone(tester);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => confirmRemoveDevice(
                    context,
                    "Mama's phone",
                    const ['Journal', 'Family tree'],
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(frameSpec('sync_device_remove_dialog', brightness)),
        brightness: brightness,
        unordered: {'Cancel'},
      );
      expect(result.ok, isTrue, reason: result.toString());
    });
  }
}
