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
import 'package:anthorum/widgets/remove_asks.dart';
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

SyncOverview overview() {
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
          peer('mama', "Mama's phone", ago: const Duration(hours: 3)),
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
  );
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

  for (final brightness in Brightness.values) {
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
        frameDigest(_spec('sync_device_remove_dialog', brightness)),
        brightness: brightness,
        unordered: {'Cancel'},
      );
      expect(result.ok, isTrue, reason: result.toString());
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
      var removed = 0;
      unawaited(
        showAppSheet<void>(
          page,
          isScrollControlled: true,
          builder: (_) => SyncDeviceSheet(
            device: overview().devices[1],
            knownTags: const ['family', 'lab'],
            onSetTags: (tags) async => saved.add(tags),
            onRemove: () async => removed++,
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

      // A device seen in the overview can be removed right there.
      await tester.tap(find.text('Remove device'));
      await tester.pumpAndSettle();
      expect(find.text("Remove Mama's phone?"), findsOneWidget);
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(removed, 1);
      expect(find.byType(SyncDeviceSheet), findsNothing);
      expect(find.text("Removed Mama's phone"), findsOneWidget);
    });
  }
}
