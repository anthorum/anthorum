// A box whose syncing is paused stays as it is, also while a new device is
// paired with it.
import 'dart:async';
import 'dart:io';

import 'package:anthorum/app_mobile/p2p_flow.dart';
import 'package:anthorum/p2p/p2p_node.dart';
import 'package:anthorum/p2p/p2p_service.dart';
import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/flow_host.dart';
import '../support/memory_vault.dart';
import '../support/settle.dart';
import '../support/temp_dir.dart';

/// The node without its native part: 'a' is this device, so it leads 'tablet'.
class _Node implements P2pNode {
  final asked = <String>[];

  @override
  String? get unavailable => null;
  @override
  bool get running => true;
  @override
  Future<String?> attach(P2pVaultHost host) async => 'a';
  @override
  Future<void> detach(P2pVaultHost host) async {}
  @override
  void refreshAllowed() {}
  @override
  Future<void> releasePort(String peerId) async {}
  @override
  void retireCode(String code) {}
  @override
  Future<String> pairingCode(P2pVaultHost owner) async => 'code';
  @override
  Future<String> peerRoute(String peerId) async => 'offline';
  @override
  Future<int> openPort(String peerId) async {
    asked.add(peerId);
    throw StateError('not in this test');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Host implements P2pHost {
  _Host(this.context, this.vaultRegistry);

  @override
  final BuildContext context;
  @override
  final WorkspaceController workspace = StillWorkspace(MemoryVault());
  @override
  final VaultRegistry vaultRegistry;
  @override
  bool get mounted => true;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory folder;
  late _Node node;
  late VaultRegistry registry;
  late P2pFlow flow;

  Future<void> start(WidgetTester tester, {required bool paused}) async {
    HttpOverrides.global = null;
    FlutterSecureStorage.setMockInitialValues({});
    folder = Directory.systemTemp.createTempSync('paused-box-');
    final before = P2pNode.instance;
    P2pNode.instance = node = _Node();
    registry = VaultRegistry(
      File('${folder.path}/vaults.json'),
      [
        VaultEntry(id: 'open', name: 'Journal', path: '${folder.path}/open'),
        VaultEntry(
          id: 'shed',
          name: 'Shed',
          path: '${folder.path}/shed',
          peers: [
            PeerEntry(
              nodeId: 'tablet',
              name: 'Old tablet',
              pairedAt: DateTime.utc(2026),
            ),
          ],
        ),
      ],
      'open',
      deviceId: 'this-device',
      pausedVaults: [if (paused) 'shed'],
    );
    for (final entry in registry.entries) {
      Directory(entry.path).createSync();
    }
    await P2pService.saveSecret('shed', 'tablet', 'secret');
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    flow = P2pFlow(_Host(tester.element(find.byType(Scaffold)), registry));
    addTearDown(() async {
      P2pNode.instance = before;
      await tester.runAsync(() async {
        await flow.stopClosedP2p();
        await deleteTempDir(folder);
      });
    });
  }

  for (final paused in [false, true]) {
    testWidgets(
      'pairing a new device ${paused ? 'leaves a paused box' : 'syncs'
                ' a box'}',
      (tester) async {
        await start(tester, paused: paused);
        var done = false;
        unawaited(flow.showDevicesFor('shed').whenComplete(() => done = true));
        await settleUntil(
          tester,
          () => find.byType(BackButton).evaluate().isNotEmpty,
          pump: const Duration(milliseconds: 100),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        expect(node.asked, paused ? isEmpty : contains('tablet'));
        await tester.pageBack();
        await settleUntil(
          tester,
          () => done,
          pump: const Duration(milliseconds: 100),
        );
        await tester.runAsync(flow.stopClosedP2p);
        await tester.pump(const Duration(minutes: 1));
      },
    );
  }

  testWidgets('Sync now of a device with only paused boxes says so', (
    tester,
  ) async {
    await start(tester, paused: true);
    final syncNow = flow.syncPages(registry).actions.syncNow!;
    expect(
      await tester.runAsync(() => syncNow('tablet')),
      'Syncing of its boxes is paused',
    );
    registry.pausedVaults = [];
    expect(
      await tester.runAsync(() => syncNow('tablet')),
      contains('is not running'),
    );
  });
}
