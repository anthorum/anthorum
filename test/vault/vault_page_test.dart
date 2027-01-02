// Feature: vaults
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/app_mobile/p2p_flow.dart';
import 'package:anthorum/app_mobile/vault_page_flow.dart';
import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_facts.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/settings/devices_page.dart';
import 'package:anthorum/widgets/settings/sync_overview_page.dart';
import 'package:anthorum/widgets/vault_page.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show GroupMember, GroupRole, GroupSpace, ShareSpaceRecord, groupDeviceId;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/flow_host.dart';
import '../support/memory_vault.dart';
import '../support/temp_dir.dart';

/// The list already names Theirs; the workspace still has another vault.
class _SwitchingHost implements P2pHost {
  _SwitchingHost(this.context);

  @override
  final BuildContext context;
  @override
  final WorkspaceController workspace = StillWorkspace(MemoryVault());
  @override
  final VaultRegistry vaultRegistry = VaultRegistry(
    File('unused-vaults.json'),
    [const VaultEntry(id: 'theirs', name: 'Theirs', path: '')],
    'theirs',
    deviceId: 'this-device',
  );
  @override
  bool get mounted => true;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A switch that lasts until [opened]: the list does not name [next] before.
class _SlowSwitchHost implements VaultPageHost {
  _SlowSwitchHost(this.context, this.next);

  final VaultEntry next;
  final opened = Completer<void>();
  var switches = 0;
  var shares = 0;

  @override
  final BuildContext context;
  @override
  final StillWorkspace workspace = StillWorkspace(MemoryVault());
  @override
  late final VaultRegistry vaultRegistry = VaultRegistry(
    File('unused-vaults.json'),
    [next],
    'v',
    deviceId: 'this-device',
  );
  @override
  bool get mounted => true;
  @override
  bool get dirty => false;
  @override
  Directory? get localVaultDirectory => null;
  @override
  Future<void> switchVault(VaultEntry entry) async {
    switches++;
    await opened.future;
    vaultRegistry.activeId = entry.id;
    workspace.entry = entry;
  }

  @override
  Future<void> showSyncDashboard() async => shares++;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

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
  Future<dynamic> openTheirs(WidgetTester tester, {bool there = false}) async {
    final mine = '${base.path}/mine';
    final registry = (await tester.runAsync(() async {
      await Vault(Directory(mine)).ensureCreated();
      if (there) {
        await Vault(Directory('${base.path}/theirs')).ensureCreated();
      }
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
    await tester.tap(find.text('Boxes'));
    await settle(tester, find.text('Theirs'));
    await tester.tap(find.byTooltip('About Theirs'));
    await turn(tester);
    await settle(tester, find.text('My devices'));
    return home;
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    // Past the time limit of a closed vault's worker.
    await tester.pump(const Duration(minutes: 6));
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

  testWidgets('only the first tap on a box shows its page', (tester) async {
    final home = await openTheirs(tester, there: true);
    final registry = home.vaultRegistry as VaultRegistry;
    await tester.pageBack();
    await turn(tester);
    Future<void> tapTheirs() async {
      await tester.tap(find.text('More').last);
      await turn(tester);
      await tester.tap(find.text('Boxes'));
      await settle(tester, find.byTooltip('About Theirs'));
      await tester.tap(find.text('Theirs'));
      await turn(tester);
    }

    await tapTheirs();
    await settle(tester, find.text('My devices'));
    expect(find.byType(VaultPage), findsOneWidget);
    expect(registry.activeId, 'mine');
    await tester.pageBack();
    await turn(tester);

    await tapTheirs();
    for (var i = 0; i < 60 && registry.activeId != 'theirs'; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(registry.activeId, 'theirs');
    expect(find.byType(VaultPage), findsNothing);
    final kept = await tester.runAsync(VaultRegistry.load);
    expect(kept!.boxPageShown, isTrue);
    await close(tester);
  });

  for (final row in ['Add a device', 'Add a person']) {
    testWidgets('"$row" of a box whose folder is not there says so', (
      tester,
    ) async {
      final home = await openTheirs(tester);
      final open = home.workspace.vault;
      await tester.tap(find.text(row));
      await settle(tester, find.textContaining('did not open'));

      expect(find.textContaining('did not open'), findsOneWidget);
      // The page reads the box again.
      await turn(tester);
      await settle(tester, find.text('My devices'));
      expect(find.byType(VaultPage), findsOneWidget);
      expect(home.workspace.vault, same(open));
      expect(Directory('${base.path}/theirs').existsSync(), isFalse);
      await close(tester);
    });
  }

  for (final row in ['Backup']) {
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

  testWidgets('a second tap while the vault still switches does nothing', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (inside) {
            context = inside;
            return const SizedBox();
          },
        ),
      ),
    );
    final theirs = VaultEntry(
      id: 'theirs',
      name: 'Theirs',
      path: '${base.path}/theirs',
    );
    final host = _SlowSwitchHost(context, theirs);
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    unawaited(VaultPageFlow(host).showVaultPage(theirs));
    await turn(tester);
    await settle(tester, find.text('My devices'));

    await tester.tap(find.text('Backup'));
    await tester.tap(find.text('Backup'));
    await tester.pump();
    host.opened.complete();
    await turn(tester);

    expect(host.switches, 1);
    expect(host.shares, 1);
    await close(tester);
  });

  testWidgets('nothing acts while only the list names the new vault', (
    tester,
  ) async {
    final home = await openTheirs(tester, there: true);
    final registry = home.vaultRegistry as VaultRegistry;
    await tester.runAsync(
      () => registry.select(
        registry.entries.singleWhere((e) => e.id == 'theirs'),
      ),
    );
    await tester.tap(find.text('Backup'));
    await settle(tester, find.byType(SyncOverviewPage));

    expect(find.byType(SyncOverviewPage), findsNothing);
    await close(tester);
  });

  testWidgets('the Share page waits until the vault in the list is open', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (inside) {
            context = inside;
            return const SizedBox();
          },
        ),
      ),
    );
    final flow = P2pFlow(_SwitchingHost(context));
    var done = false;
    unawaited(flow.showDevices().whenComplete(() => done = true));
    await tester.pump();

    expect(done, isTrue);
    expect(flow.p2pService, isNull);
    expect(find.byType(DevicesPage), findsNothing);
  });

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
    expect(find.text('You can read this box'), findsOneWidget);
    expect(find.text('You can’t change its pages'), findsOneWidget);
    expect(find.text('Send changes'), findsNothing);
    expect(find.text('Send last changes again'), findsNothing);
  });

  testWidgets('a box that everyone else left is deleted like my own', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: VaultPage(
          facts: const VaultFacts(
            VaultEntry(id: 'trip', name: 'Trip', path: '/trip'),
            group: GroupSpace(
              id: 'trip',
              name: 'Trip',
              members: [
                GroupMember(id: 'teo', name: 'Teo'),
                GroupMember(id: 'ana', name: 'Ana', leftAt: 1),
              ],
            ),
            me: 'teo',
          ),
          isOpen: true,
          device: 'phone',
          status: '',
          backupLine: '',
          actions: VaultPageActions(remove: () {}),
        ),
      ),
    );
    expect(find.text('Only you'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Delete…'), 100);
    expect(find.text('Delete for everyone…'), findsNothing);
  });

  group('the line under a vault', () {
    test('names Nextcloud for a folder that its desktop app keeps', () {
      final entry = VaultEntry(
        id: 'n',
        name: 'N',
        path: '${Platform.environment['HOME']}/Nextcloud/Made up',
      );
      expect(VaultFacts(entry).line('computer'), 'This computer · Nextcloud');
    }, skip: !Platform.isMacOS && !Platform.isLinux);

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
