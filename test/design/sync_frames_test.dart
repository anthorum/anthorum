import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/nextcloud_sync/conflict_choice.dart';
import 'package:anthorum/p2p/p2p_service.dart';
import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/settings/devices_page.dart';
import 'package:anthorum/widgets/sync_conflict_dialog.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

const _local =
    '= 10 December\n- 09:12 Draft agenda for the sync\n- 09:40 Call with Ines\n';
const _remotePeer = '$_local- 11:20 Notes from the review\n';
const _remote =
    '= 10 December\n- 09:12 Draft agenda for the sync\n'
    '- 10:05 Lunch with Mara at Harbor\n';

/// A running P2P service with two paired devices; this device leads the
/// Pixel and follows the MacBook, so only the MacBook names where conflicts are.
class _FakeP2p extends P2pService {
  _FakeP2p(List<PeerEntry> peers)
    : super(
        vaultId: 'v',
        vault: Vault(Directory.systemTemp),
        peers: () => peers,
        savePeers: (_) async {},
        syncPeer: (_) async => true,
      );

  @override
  bool get running => true;

  @override
  bool leads(String peerId) => peerId == 'pixel';
}

Map<String, Object?> _spec(String frame, Brightness brightness) =>
    (jsonDecode(
              File(
                'design/figcraft/specs/${frame}_${brightness.name}.json',
              ).readAsStringSync(),
            )
            as Map)
        .cast<String, Object?>();

Set<String> _drift(String frame) =>
    ((((jsonDecode(File('design/screens.json').readAsStringSync())
                            as Map)['frames']
                        as Map)[frame]
                    as Map)['knownDrift']
                as List? ??
            const [])
        .cast<String>()
        .toSet();

Future<void> _phone(WidgetTester tester) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('sync_devices_page ${brightness.name} frame', (tester) async {
      await _phone(tester);
      final now = DateTime.now().toUtc();
      final service = _FakeP2p([
        PeerEntry(
          nodeId: 'pixel',
          name: 'Pixel 8',
          pairedAt: now.subtract(const Duration(days: 3)),
          lastSyncAt: now.subtract(const Duration(minutes: 2, seconds: 5)),
          lastRoute: 'direct',
        ),
        PeerEntry(
          nodeId: 'mac',
          name: 'MacBook Air',
          pairedAt: now.subtract(const Duration(days: 3)),
          lastSyncAt: now.subtract(const Duration(hours: 1, minutes: 5)),
          lastRoute: 'relay',
        ),
      ]);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: DevicesPage(service: service, vaultName: 'Journal'),
        ),
      );
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(_spec('sync_devices_page', brightness)),
        brightness: brightness,
        knownDrift: _drift('sync_devices_page'),
      );
      expect(result.ok, isTrue, reason: result.toString());
    });

    testWidgets('sync_conflict_resolve ${brightness.name} frame', (
      tester,
    ) async {
      await _phone(tester);
      final shape = conflictShape(local: _local, remote: _remote);
      expect(shape, ConflictShape.diverged);
      final selected = ValueNotifier<SyncConflictResolution?>(
        defaultResolution(shape),
      );
      final merged = TextEditingController(text: _local);
      addTearDown(selected.dispose);
      addTearDown(merged.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: SyncConflictDialog(
            path: 'daily/2026-12-10.typ',
            shape: shape,
            selected: selected,
            merged: merged,
            localText: _local,
            remoteText: _remote,
            localBytes: utf8.encode(_local).length,
            remoteBytes: utf8.encode(_remote).length,
            remoteExists: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(_spec('sync_conflict_resolve', brightness)),
        brightness: brightness,
        knownDrift: _drift('sync_conflict_resolve'),
      );
      expect(result.ok, isTrue, reason: result.toString());
      // Nothing is preselected when both copies changed: Save stays disabled.
      expect(find.text('Choose a version to keep'), findsOneWidget);
    });

    testWidgets('sync_conflict_resolve_peer ${brightness.name} frame', (
      tester,
    ) async {
      await _phone(tester);
      final shape = conflictShape(local: _local, remote: _remotePeer);
      expect(shape, ConflictShape.remoteSuperset);
      final selected = ValueNotifier<SyncConflictResolution?>(
        defaultResolution(shape),
      );
      final merged = TextEditingController(text: _remotePeer);
      addTearDown(selected.dispose);
      addTearDown(merged.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: SyncConflictDialog(
            path: 'daily/2026-12-10.typ',
            shape: shape,
            selected: selected,
            merged: merged,
            localText: _local,
            remoteText: _remotePeer,
            localBytes: utf8.encode(_local).length,
            remoteBytes: utf8.encode(_remotePeer).length,
            remoteExists: true,
            remoteName: 'Pixel 8',
          ),
        ),
      );
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(_spec('sync_conflict_resolve_peer', brightness)),
        brightness: brightness,
        knownDrift: _drift('sync_conflict_resolve_peer'),
      );
      expect(result.ok, isTrue, reason: result.toString());
    });
  }
}
