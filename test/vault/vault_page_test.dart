// Feature: vaults
import 'dart:convert';
import 'dart:io';

import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_facts.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/settings/devices_page.dart';
import 'package:anthorum/widgets/vault_page.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show GroupMember, GroupRole, GroupSpace, ShareSpaceRecord, groupDeviceId;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/temp_dir.dart';

/// One row per vault: the page of a vault, and the line under its name.
void main() {
  late Directory base;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    base = await Directory.systemTemp.createTemp('vault_page');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (_) async => base.path);
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
    await deleteTempDir(base);
  });

  // A spinner is on screen: nothing to settle.
  Future<void> turn(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> settle(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 60 && finder.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    await turn(tester);
  }

  /// The app on its vault Mine; Theirs is listed and its folder is not there.
  /// Opens the page of Theirs from More > Vaults.
  Future<dynamic> openTheirs(WidgetTester tester) async {
    final mine = '${base.path}/mine';
    final registry = (await tester.runAsync(() async {
      await Vault(Directory(mine)).ensureCreated();
      await File('${base.path}/vaults.json').writeAsString(
        jsonEncode({
          'version': 3,
          'active': 'mine',
          'deviceId': 'this-device',
          'onboardingComplete': true,
          'vaults': [
            VaultEntry(id: 'mine', name: 'Mine', path: mine).toJson(),
            VaultEntry(
              id: 'theirs',
              name: 'Theirs',
              path: '${base.path}/theirs',
            ).toJson(),
          ],
        }),
      );
      return VaultRegistry.load();
    }))!;
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(home: HomeScreen(startup: () async {})),
    );
    await tester.pump();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.vaultRegistry = registry;
    home.workspace.vault = Vault(Directory(mine));
    home.workspace.notifyListeners();
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.text('More').last);
    await turn(tester);
    await tester.tap(find.text('Vaults'));
    await settle(tester, find.text('Theirs'));
    await tester.tap(find.text('Theirs'));
    await turn(tester);
    await settle(tester, find.text('My devices'));
    return home;
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
  }

  testWidgets('a row in Vaults reaches devices, people, backup and delete', (
    tester,
  ) async {
    await openTheirs(tester);
    for (final text in [
      'People',
      'Only you',
      'My devices',
      '${base.path}/theirs',
      'Add a device',
      'Backup',
      'Files and sync',
      'Delete…',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    await tester.tap(find.text('Delete…'));
    await turn(tester);
    await settle(tester, find.text('Keep it'));
    expect(find.text('Delete “Theirs”?'), findsOneWidget);
    await tester.tap(find.text('Keep it'));
    await turn(tester);
    final kept = await tester.runAsync(VaultRegistry.load);
    expect(kept!.entries.map((e) => e.name), ['Mine', 'Theirs']);
    await close(tester);
  });

  for (final row in ['Add a device', 'Share with someone', 'Backup']) {
    testWidgets('"$row" of a vault that does not open leaves the open one '
        'alone', (tester) async {
      final home = await openTheirs(tester);
      final open = home.workspace.vault;
      await tester.tap(find.text(row));
      await settle(tester, find.text('Theirs did not open'));
      await tester.tap(find.text('Cancel'));
      // The question goes, then the page reads the vault again.
      await turn(tester);
      await turn(tester);
      await settle(tester, find.text('My devices'));

      expect(find.byType(VaultPage), findsOneWidget);
      expect(find.byType(DevicesPage), findsNothing);
      expect(find.byType(BottomSheet), findsNothing);
      expect(home.workspace.vault, same(open));
      final kept = await tester.runAsync(VaultRegistry.load);
      expect(kept!.active.id, 'mine');
      await close(tester);
    });
  }

  testWidgets('a reader sees that they can only read', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: VaultPage(
          facts: VaultFacts(
            VaultEntry(id: 'trip', name: 'Trip', path: '/trip'),
            group: GroupSpace(
              id: 'trip',
              name: 'Trip',
              members: [
                GroupMember(id: 'teo', name: 'Teo', knowsRoles: true),
                GroupMember(
                  id: 'ana',
                  name: 'Ana',
                  role: GroupRole.read,
                  knowsRoles: true,
                ),
              ],
            ),
            me: 'ana',
          ),
          isOpen: true,
          device: 'phone',
          status: '',
          backupLine: '',
          actions: VaultPageActions(),
          pending: 2,
          sentBefore: true,
        ),
      ),
    );
    expect(find.text('You can read this vault'), findsOneWidget);
    expect(find.text('What you change stays on this device'), findsOneWidget);
    expect(find.text('Send changes'), findsNothing);
    expect(find.text('Send last changes again'), findsNothing);
  });

  group('the line under a vault', () {
    PeerEntry peer(String id, String name) =>
        PeerEntry(nodeId: id, name: name, pairedAt: DateTime(2026));
    VaultFacts facts({
      List<PeerEntry> peers = const [],
      List<String> people = const [],
      Map<String, String> theirDevices = const {},
    }) => VaultFacts(
      VaultEntry(id: 'v', name: 'V', path: '/v', peers: peers),
      group: people.isEmpty
          ? null
          : GroupSpace(
              id: 'v',
              name: 'V',
              members: [
                const GroupMember(id: 'me', name: 'Me'),
                for (final name in people)
                  GroupMember(id: name, name: name, devices: theirDevices),
              ],
            ),
      me: people.isEmpty ? null : 'me',
    );

    test('counts my devices', () {
      expect(facts().line('phone'), 'Only on this phone');
      expect(facts(peers: [peer('a', 'Mac')]).line('phone'), 'This phone, Mac');
      expect(
        facts(peers: [peer('a', 'Mac'), peer('b', 'Tablet')]).line('phone'),
        'This phone, Mac, Tablet',
      );
      expect(
        facts(
          peers: [peer('a', 'Mac'), peer('b', 'Tablet'), peer('c', 'Laptop')],
        ).line('computer'),
        'This computer and 3 others',
      );
    });

    test('names the people', () {
      expect(facts(people: ['Ana']).line('phone'), 'This phone · with Ana');
      expect(
        facts(people: ['Ana', 'Rui']).line('phone'),
        'This phone · with Ana and Rui',
      );
      expect(
        facts(people: ['Ana', 'Rui', 'Ines', 'Oskar']).line('phone'),
        'This phone · with Ana and 3 others',
      );
    });

    test('does not count the device of another person as mine', () {
      expect(
        facts(
          peers: [peer('a', 'Ana phone')],
          people: ['Ana'],
          theirDevices: {groupDeviceId('a'): 'Ana phone'},
        ).line('phone'),
        'This phone · with Ana',
      );
    });

    test('says that a shared vault is only read', () {
      const entry = VaultEntry(id: 'f', name: 'F', path: '/f');
      String line(String owner) => VaultFacts(
        entry,
        share: ShareSpaceRecord(
          id: 'f',
          name: 'F',
          owner: owner,
          ownerId: 'o',
          version: 1,
          builtAt: '2026-01-01',
          files: const {},
        ),
      ).line('phone');
      expect(line('Ana'), 'From Ana · you can only read it');
      expect(line(''), 'You can only read it');
    });
  });
}
