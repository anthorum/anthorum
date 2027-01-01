import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:typst_flutter/typst_flutter.dart' show PeerError, PeerErrorKind;
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/p2p_service.dart';
import 'package:anthorum/p2p/pairing_code.dart';
import 'package:anthorum/widgets/send_group_file.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show GroupMember, GroupSpace, createGroupSpace, writeGroupMe;

import '../support/memory_vault.dart';
import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum_ui/table/conflict_dialog.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/settings/devices_page.dart';
import 'package:anthorum/widgets/sync_conflict_dialog.dart';
import 'package:anthorum/widgets/sync_dashboard.dart';

import 'support/frame_digest.dart';
import 'support/frame_spec.dart';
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
  _FakeP2p(this.list, [Vault? vault])
    : super(
        vaultId: 'v',
        vault: vault ?? Vault.withStorage(MemoryVault()),
        peers: () => list,
        savePeers: (_) async {},
        syncPeer: (_) async => true,
      );

  final List<PeerEntry> list;

  @override
  bool get running => true;

  /// Codes of closed pages.
  final retired = <String>[];

  @override
  void retireCode(String code) => retired.add(code);

  /// A device used the shown code.
  void join(PeerEntry peer) {
    list.add(peer);
    notifyListeners();
  }

  /// What the other device says instead of yes, and when.
  String? refusal;
  Completer<void>? answer;

  /// Codes handed out and codes used to pair.
  int codes = 0;
  final pairedWith = <String>[];

  @override
  Future<String> pairingCode() async => 'TYLOGcode${++codes}';

  @override
  Future<PeerEntry> pair(String code) async {
    pairedWith.add(code);
    if (refusal != null) {
      await answer?.future;
      throw PeerError(kind: PeerErrorKind.pairingRefused, message: refusal!);
    }
    final peer = PeerEntry(
      nodeId: 'new',
      name: 'Tablet',
      pairedAt: DateTime.now(),
    );
    join(peer);
    return peer;
  }

  @override
  Future<void> syncAll({bool patient = false, bool ask = false}) async {}
}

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
    tester.widget(find.widgetWithText(FilledButton, 'Connect'));

void main() {
  testWidgets('a shared vault connects with itself only', (tester) async {
    await _phone(tester);
    final storage = MemoryVault();
    await tester.runAsync(
      () => createGroupSpace(
        storage,
        const GroupSpace(
          id: 'trip',
          name: 'Trip',
          members: [GroupMember(id: 'ines', name: 'Ines')],
        ),
      ),
    );
    final service = _FakeP2p([], Vault.withStorage(storage));
    PairingCode? other;
    late BuildContext below;
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Builder(
          builder: (context) {
            below = context;
            return const Scaffold();
          },
        ),
      ),
    );
    unawaited(
      Navigator.of(below)
          .push<PairingCode>(
            MaterialPageRoute(
              builder: (_) => DevicesPage(service: service, vaultName: 'Trip'),
            ),
          )
          .then((code) => other = code),
    );
    await tester.pumpAndSettle();
    Future<void> use(PairingCode code) async {
      await tester.ensureVisible(find.text('Type or paste a code'));
      await tester.tap(find.text('Type or paste a code'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), code.encode());
      await tester.pump();
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
    }

    await use(const PairingCode('TYLOGa', vaultName: 'My notes'));
    expect(find.textContaining('That code is for My notes.'), findsOneWidget);
    expect(service.pairedWith, isEmpty);
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();

    await use(const PairingCode('TYLOGb', vaultName: 'Renamed', space: 'trip'));
    expect(service.pairedWith, hasLength(1));

    await use(const PairingCode('TYLOGc', vaultName: 'Hike', space: 'hike'));
    expect(service.pairedWith, hasLength(1));
    expect(other?.space, 'hike');
  });

  testWidgets('the code is there at once and an expired one offers a new one', (
    tester,
  ) async {
    final service = await _addDevice(tester);
    expect(_qr, findsOneWidget);
    expect(tester.getSize(_qr).width, greaterThanOrEqualTo(172));
    expect(
      find.text('Works once, for 10 minutes, while this page is open'),
      findsOneWidget,
    );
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
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(service.pairedWith, ['TYLOGother']);
    // Connected is only said once the two have synced.
    expect(find.text('Tablet'), findsOneWidget);
    // It was their code that was used, so this page's own stays.
    expect(_qr, findsOneWidget);
  });

  testWidgets('the page names the device that used its code and stays', (
    tester,
  ) async {
    final service = await _addDevice(tester);
    expect(find.textContaining('Connected:'), findsNothing);
    service.join(
      PeerEntry(
        nodeId: 'a24',
        name: 'Galaxy A24',
        pairedAt: DateTime.now(),
        lastSyncAt: DateTime.now(),
        confirmedAt: DateTime.now(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Share Journal'), findsOneWidget);
    expect(find.text('Connected: Galaxy A24'), findsOneWidget);
    expect(
      find.text('Shares only "Journal" · up to date just now'),
      findsOneWidget,
    );
    expect(_qr, findsNothing);
    expect(find.text('New code for another device'), findsOneWidget);
    expect(find.text('Done'), findsOneWidget);
  });

  testWidgets('the scanning device says the same line', (tester) async {
    await _addDevice(tester);
    await tester.tap(find.text('Type or paste a code'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField),
      const PairingCode('TYLOGother', vaultName: 'Journal').encode(),
    );
    await tester.pump();
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Join Journal'));
    await tester.pumpAndSettle();
    expect(find.text('Connected: Tablet'), findsNothing);
    expect(
      find.text(
        'Shares only "Journal" · not synced yet. Keep Anthorum open on both '
        'devices.',
      ),
      findsOneWidget,
    );
  });

  Future<void> typed(WidgetTester tester, String code) async {
    await tester.tap(find.text('Type or paste a code'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), code);
    await tester.pump();
    await tester.tap(find.text('Connect'));
    await tester.pump();
  }

  testWidgets('a code that failed does not stay in the field', (tester) async {
    final service = await _addDevice(tester);
    service
      ..refusal = P2pService.staleCode
      ..answer = Completer<void>();
    await typed(tester, 'TYLOGold');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Connecting…'), findsOneWidget);
    service.answer!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Connecting…'), findsNothing);
    expect(find.text(P2pService.staleCode), findsOneWidget);
    await tester.tap(find.text('Type or paste a code'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
  });

  testWidgets('a code kept after Cancel is replaced by the next one', (
    tester,
  ) async {
    await _addDevice(tester);
    await typed(
      tester,
      const PairingCode('TYLOGother', vaultName: 'Plans').encode(),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Type or paste a code'));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.byType(TextField)).controller!;
    expect(field.text, startsWith('TYLOGother'));
    expect(field.selection.textInside(field.text), field.text);
  });

  testWidgets('a used code never says that it expired', (tester) async {
    final service = await _addDevice(tester);
    service.join(
      PeerEntry(nodeId: 'a24', name: 'A24', pairedAt: DateTime.now()),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(minutes: 11));
    await tester.pumpAndSettle();
    expect(find.text('This code expired'), findsNothing);
    expect(find.text('New code for another device'), findsOneWidget);
  });

  testWidgets('closing the page ends its code', (tester) async {
    final service = await _addDevice(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(service.retired, ['TYLOGcode1']);
  });

  testWidgets('a shared vault offers its invitation and says where it went', (
    tester,
  ) async {
    await _phone(tester);
    final storage = MemoryVault();
    await tester.runAsync(() async {
      await createGroupSpace(
        storage,
        const GroupSpace(
          id: 'trip',
          name: 'Trip together',
          members: [GroupMember(id: 'ines', name: 'Ines')],
        ),
      );
      await writeGroupMe(storage, 'ines');
    });
    final names = <String>[];
    String? where = '';
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: DevicesPage(
          service: _FakeP2p([], Vault.withStorage(storage)),
          vaultName: 'Trip together',
          handOut: (name, bytes) async {
            names.add(name);
            return where;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> send() async {
      await tester.ensureVisible(find.text('Send invitation'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Send invitation'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
    }

    await send();
    expect(names, ['Trip together Invitation.anthorumsync']);
    expect(
      find.text('Invitation given to the app you chose. $openOnTheOtherSide'),
      findsOneWidget,
    );
    where = 'Downloads, as Trip together Invitation.anthorumsync';
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    await send();
    expect(
      find.text(
        'Invitation saved in $where. Not sent yet: send them that file by '
        'mail or chat. '
        '$openOnTheOtherSide',
      ),
      findsOneWidget,
    );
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
          confirmedAt: now.subtract(const Duration(minutes: 2, seconds: 5)),
          lastRoute: 'lan',
        ),
        PeerEntry(
          nodeId: 'mac',
          name: 'MacBook Air',
          pairedAt: now.subtract(const Duration(days: 3)),
          lastSyncAt: now.subtract(const Duration(hours: 1, minutes: 5)),
          confirmedAt: now.subtract(const Duration(hours: 1, minutes: 5)),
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
        frameDigest(frameSpec('sync_devices_page', brightness)),
        brightness: brightness,
        knownDrift: knownDrift('sync_devices_page'),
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
        frameDigest(frameSpec('sync_type_code_dialog', brightness)),
        brightness: brightness,
        knownDrift: knownDrift('sync_type_code_dialog'),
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
        frameDigest(frameSpec('sync_conflict_resolve', brightness)),
        brightness: brightness,
        knownDrift: knownDrift('sync_conflict_resolve'),
      );
      expect(result.ok, isTrue, reason: result.toString());
      // One tap answers: nothing to tick.
      expect(find.byType(Checkbox), findsNothing);
    });

    testWidgets('sync_conflict_differences ${brightness.name} frame', (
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
      await tester.tap(find.text('Show the difference'));
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(frameSpec('sync_conflict_differences', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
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
        frameDigest(frameSpec('sync_conflict_resolve_peer', brightness)),
        brightness: brightness,
        knownDrift: knownDrift('sync_conflict_resolve_peer'),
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
        frameDigest(frameSpec('sync_conflict_deleted', brightness)),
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
        frameDigest(frameSpec('sync_resolve_all_sheet', brightness)),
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
        frameDigest(frameSpec('page_changed_dialog', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
    });
  }
}
