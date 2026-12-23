import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/p2p_service.dart';
import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/table/conflict_dialog.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/settings/devices_page.dart';
import 'package:anthorum/widgets/sync_conflict_dialog.dart';
import 'package:anthorum/widgets/sync_dashboard.dart';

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

  /// Codes handed out and codes used to pair.
  int codes = 0;
  final pairedWith = <String>[];

  @override
  Future<String> pairingCode() async => 'TYLOGcode${++codes}';

  @override
  Future<PeerEntry> pair(String code) async {
    pairedWith.add(code);
    return PeerEntry(nodeId: 'new', name: 'Tablet', pairedAt: DateTime.now());
  }

  @override
  Future<void> syncAll() async {}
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

Future<_FakeP2p> _addDevice(
  WidgetTester tester, {
  Brightness brightness = Brightness.light,
}) async {
  await _phone(tester);
  final service = _FakeP2p([]);
  await tester.pumpWidget(
    MaterialApp(
      theme: anthorumTheme(brightness),
      home: DevicesPage(service: service, vaultName: 'Journal'),
    ),
  );
  await tester.pumpAndSettle();
  return service;
}

final _qr = find.byKey(const ValueKey('pairing-qr'));

FilledButton _pairButton(WidgetTester tester) =>
    tester.widget(find.widgetWithText(FilledButton, 'Pair'));

void main() {
  testWidgets('the code is there at once and an expired one offers a new one', (
    tester,
  ) async {
    final service = await _addDevice(tester);
    expect(_qr, findsOneWidget);
    expect(tester.getSize(_qr).width, greaterThanOrEqualTo(172));
    expect(find.text('Works once, for 10 minutes'), findsOneWidget);
    await tester.pump(const Duration(minutes: 9));
    expect(_qr, findsOneWidget);
    await tester.pump(const Duration(minutes: 1));
    expect(_qr, findsNothing);
    expect(find.text('This code expired'), findsOneWidget);
    await tester.tap(find.text('New code'));
    await tester.pumpAndSettle();
    expect(_qr, findsOneWidget);
    expect(find.text('This code expired'), findsNothing);
    expect(service.codes, 2);
  });

  testWidgets('an empty field cannot pair; a typed code does', (tester) async {
    final service = await _addDevice(tester);
    await tester.tap(find.text('Type or paste a code'));
    await tester.pumpAndSettle();
    expect(_pairButton(tester).onPressed, isNull);
    await tester.enterText(find.byType(TextField), '   ');
    await tester.pump();
    expect(_pairButton(tester).onPressed, isNull);
    await tester.enterText(find.byType(TextField), ' TYLOGother ');
    await tester.pump();
    await tester.tap(find.text('Pair'));
    await tester.pumpAndSettle();
    expect(service.pairedWith, ['TYLOGother']);
    expect(find.text('Paired with Tablet'), findsOneWidget);
  });

  testWidgets('Copy my code copies the shown code', (tester) async {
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
    await _addDevice(tester);
    await tester.tap(find.text('Type or paste a code'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy my code'));
    await tester.pumpAndSettle();
    expect(copied, startsWith('TYLOGcode1~'));
    expect(find.text('Code copied'), findsOneWidget);
  });

  testWidgets('no camera shows no scan button', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      await _addDevice(tester);
      expect(find.text('Scan their code instead'), findsNothing);
      expect(
        find.widgetWithText(FilledButton, 'Type or paste a code'),
        findsOneWidget,
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('a wide window keeps the column at 480 dp, centred', (
    tester,
  ) async {
    await _addDevice(tester);
    tester.view.physicalSize = const Size(1440, 900);
    await tester.pumpAndSettle();
    final button = tester.getRect(
      find.widgetWithText(FilledButton, 'Scan their code instead'),
    );
    expect(button.width, lessThanOrEqualTo(480));
    expect(button.center.dx, 720);
  });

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
          lastRoute: 'lan',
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

    testWidgets('sync_type_code_dialog ${brightness.name} frame', (
      tester,
    ) async {
      await _addDevice(tester, brightness: brightness);
      await tester.tap(find.text('Type or paste a code'));
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(_spec('sync_type_code_dialog', brightness)),
        brightness: brightness,
        knownDrift: _drift('sync_type_code_dialog'),
        unordered: const {'Cancel'},
      );
      expect(result.ok, isTrue, reason: result.toString());
    });

    testWidgets('sync_conflict_resolve ${brightness.name} frame', (
      tester,
    ) async {
      await _phone(tester);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: SyncConflictDialog(
            path: 'daily/2026-12-10.typ',
            localText: _local,
            remoteText: _remote,
            localBytes: utf8.encode(_local).length,
            remoteBytes: utf8.encode(_remote).length,
            remoteExists: true,
            readsAsPage: (_) async => true,
            localTime: DateTime(2026, 12, 10, 9, 41),
            remoteTime: DateTime(2026, 12, 10, 10, 12),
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
      // Nothing is left out beforehand when both copies changed.
      final boxes = tester.widgetList<Checkbox>(find.byType(Checkbox));
      expect(boxes.map((box) => box.value), [true, true]);
    });

    testWidgets('sync_conflict_resolve_peer ${brightness.name} frame', (
      tester,
    ) async {
      await _phone(tester);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: SyncConflictDialog(
            path: 'daily/2026-12-10.typ',
            localText: _local,
            remoteText: _remotePeer,
            localBytes: utf8.encode(_local).length,
            remoteBytes: utf8.encode(_remotePeer).length,
            remoteExists: true,
            readsAsPage: (_) async => true,
            remoteTime: DateTime(2026, 12, 10, 11, 21),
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

    testWidgets('sync_conflict_deleted ${brightness.name} frame', (
      tester,
    ) async {
      await _phone(tester);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: SyncConflictDialog(
            path: 'notes/Harbor.typ',
            localText: _local,
            remoteText: null,
            localBytes: 3000,
            remoteBytes: null,
            remoteExists: false,
            readsAsPage: (_) async => true,
            localTime: DateTime(2026, 12, 10, 9, 41),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(_spec('sync_conflict_deleted', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
    });

    testWidgets('sync_resolve_all_sheet ${brightness.name} frame', (
      tester,
    ) async {
      await _phone(tester);
      const names = [
        'daily/2026-12-10',
        'notes/Harbor',
        'notes/Reading list',
        'notes/Garden plan',
        'notes/Recipes',
        'notes/Packing',
        'notes/Books',
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: SyncDashboardScreen(
            load: () async => SyncDashboardData(
              storageName: 'Journal',
              storageLocation: '/home/mara/Journal',
              cloud: const NextcloudConfig(
                serverUrl: 'https://cloud.example.org',
                username: 'mara',
                password: 'p',
                remoteFolder: 'Journal',
              ),
              syncing: false,
              vaultOpen: true,
              desktopManaged: false,
              storageHealthy: true,
              conflicts: [
                for (final name in names)
                  SyncConflict(
                    id: name,
                    path: '$name.typ',
                    recordPath: '.anthorum/conflicts/c.json',
                    createdAt: DateTime(2026, 12, 10, 12),
                    localExists: true,
                    remoteExists: true,
                    localModified: DateTime(2026, 12, 10, 9, 41),
                    remoteModified: DateTime(2026, 12, 10, 8, 5),
                  ),
              ],
              events: const [],
            ),
            onSync: () async {},
            onConfigure: () async => true,
            onResolve: (_) async {},
            onResolveAll: (_) async {},
            onCopyDiagnostics: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Resolve all 7'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Resolve all 7'));
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(_spec('sync_resolve_all_sheet', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
    });

    testWidgets('page_changed_dialog ${brightness.name} frame', (tester) async {
      await _phone(tester);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showConflictDialog(context, canCopy: true),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(_spec('page_changed_dialog', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
    });
  }
}
