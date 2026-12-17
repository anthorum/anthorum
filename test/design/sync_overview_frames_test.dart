import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/p2p/sync_overview.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/ds/app_sheet.dart';
import 'package:anthorum/widgets/settings/sync_overview_page.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// The sync overview (Settings > Devices) and its device sheet against their
/// FigCraft frames: three vaults, three devices, one tagged `family`.
Map<String, Object?> _spec(String frame, Brightness brightness) =>
    (jsonDecode(
              File(
                'design/figcraft/specs/${frame}_${brightness.name}.json',
              ).readAsStringSync(),
            )
            as Map)
        .cast<String, Object?>();

final _offer = PendingVaultOffer(
  from: 'mac',
  fromName: 'MacBook Air',
  vaultName: 'Recipes',
  offeredAt: DateTime.utc(2026, 12, 15, 15),
);

SyncOverview overview({List<PendingVaultOffer> offers = const []}) {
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
    pending: const {'pixel': 2},
    offers: offers,
  );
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

Future<void> _phone(WidgetTester tester) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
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

  for (final brightness in Brightness.values) {
    testWidgets('sync_overview_tag ${brightness.name} frame', (tester) async {
      await _phone(tester);
      final given = <(String, List<String>)>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: SyncOverviewPage(
            load: () async => overview(offers: [_offer]),
            onSetTags: (_, _) async {},
            onPair: () async {},
            onGiveVault: (vault, nodes) async {
              given.add((vault, nodes));
              return nodes.length;
            },
            onAnswerOffer: (_, _) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('family · 1'));
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(_spec('sync_overview_tag', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());

      // Give a vault: Thesis goes to the one family device lacking it.
      await tester.tap(find.text('Give a vault'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Thesis').last);
      await tester.pumpAndSettle();
      expect(given.single.$1, 'thesis');
      expect(given.single.$2, ['mama']);
    });

    testWidgets('sync_give_vault_sheet ${brightness.name} frame', (
      tester,
    ) async {
      await _phone(tester);
      final page = await _blank(tester, brightness);
      unawaited(
        showAppSheet<String>(
          page,
          isScrollControlled: true,
          builder: (_) => GiveVaultSheet(data: overview(), tag: 'family'),
        ),
      );
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(_spec('sync_give_vault_sheet', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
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
      final result = compareScreen(
        tester,
        frameDigest(_spec('sync_vault_offer_sheet', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();
      expect(await answer, isTrue);
    });

    testWidgets('sync_overview_page ${brightness.name} frame', (tester) async {
      await _phone(tester);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: SyncOverviewPage(
            load: () async => overview(),
            onSetTags: (_, _) async {},
            onPair: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(_spec('sync_overview_page', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());

      // The tag filter keeps the family devices and the vaults they get.
      await tester.tap(find.text('family · 1'));
      await tester.pumpAndSettle();
      expect(find.text('Pixel 8'), findsNothing);
      expect(find.text("Mama's phone"), findsOneWidget);
      expect(find.text('Thesis'), findsNothing);
    });

    testWidgets('sync_device_sheet ${brightness.name} frame', (tester) async {
      await _phone(tester);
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
      final saved = <List<String>>[];
      unawaited(
        showAppSheet<void>(
          page,
          isScrollControlled: true,
          builder: (_) => SyncDeviceSheet(
            device: overview().devices[1],
            knownTags: const ['family', 'lab'],
            onSetTags: (tags) async => saved.add(tags),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(_spec('sync_device_sheet', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
      expect(find.text('Sync now'), findsNothing);

      await tester.tap(find.text('lab'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '#Kitchen tablet');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(saved, [
        ['family', 'lab'],
        ['family', 'kitchen-tablet', 'lab'],
      ]);
    });
  }
}
