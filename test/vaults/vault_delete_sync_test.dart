// Deleting a vault while its server sync still runs: nothing may make the
// folder again, or Undo finds its place taken.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum/app_mobile/back_view.dart';
import 'package:anthorum/app_mobile/vault_lifecycle.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_bin.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show GroupMember, GroupSpace, NoteRef, createGroupSpace;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/dav.dart';
import '../support/scan_inspector.dart';
import '../support/temp_dir.dart';
import '../sync/support/webdav_server.dart' show nextcloudConfig;

/// The home screen as the deletion sees it.
class _Host implements VaultLifecycleHost {
  _Host(this.context, this.workspace, this.vaultRegistry);

  @override
  final BuildContext context;
  @override
  final WorkspaceController workspace;
  @override
  final VaultRegistry vaultRegistry;

  @override
  bool get mounted => context.mounted;
  @override
  bool get dirty => false;
  @override
  void rebuild(VoidCallback change) => change();
  @override
  Future<void> leaveClosedVault(String id) async {}
  @override
  Future<void> syncClosedP2p() async {}
  @override
  Future<void> startP2p({bool force = false, bool shown = false}) async {}
  @override
  Future<void> stopP2p() async {}
  @override
  bool get vaultOpening => false;
  @override
  int get destinationGeneration => 1;
  @override
  set primaryDestination(int place) {}
  @override
  String mode = 'normal';
  @override
  List<BackView> get backViews => [];
  @override
  Future<void> saveLeftTakes() async {}
  @override
  Future<void> settleProjectMoves() async {}
  @override
  Future<void> askKeepSyncingOnce() async {}
  @override
  Future<void> lookGroupEnded() async {}
  @override
  Future<void> dropVaultDatabase(VaultEntry entry) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory folder;
  late Dav server;
  late VaultRegistry registry;
  late VaultEntry trip;
  late WorkspaceController workspace;
  late VaultLifecycleFlow flow;
  late Completer<void> asked, answer;

  /// Two vaults, "Mine" open and "Trip" not, and a server that has 30 pages
  /// for Trip and keeps the first download waiting for [answer].
  Future<void> start(WidgetTester tester) async {
    late BuildContext inside;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            inside = context;
            return const SizedBox();
          },
        ),
      ),
    );
    // The real client: the server is on this machine.
    HttpOverrides.global = null;
    await tester.runAsync(() async {
      // Here, in the zone of the real clock.
      asked = Completer();
      answer = Completer();
      folder = await Directory.systemTemp.createTemp('delete_sync_');
      registry = VaultRegistry(
        File('${folder.path}/vaults.json'),
        [],
        '',
        deviceId: 'dev1',
      );
      for (final name in ['Mine', 'Trip']) {
        await Vault(Directory('${folder.path}/$name')).ensureCreated();
        trip = await registry.add('${folder.path}/$name');
      }
      registry.activeId = registry.entries.first.id;
      workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        databaseForVault: (_) async => null,
        useForegroundService: false,
      );
      flow = VaultLifecycleFlow(_Host(inside, workspace, registry));
      server = Dav();
      await server.start();
      final vault = Vault(Directory(trip.path));
      await NextcloudSync(nextcloudConfig(server.server)).sync(vault);
      for (var i = 0; i < 30; i++) {
        server.put('notes/n$i.typ', utf8.encode('= Page $i\n'));
      }
    });
    server.before = (method, path) {
      if (method != 'GET' || !path.startsWith('notes/')) return null;
      if (!asked.isCompleted) asked.complete();
      return answer.future;
    };
    addTearDown(
      () => tester.runAsync(() async {
        if (!answer.isCompleted) answer.complete();
        workspace.dispose();
        await server.server.close(force: true);
        await deleteTempDir(folder);
      }),
    );
  }

  testWidgets('the sync ends before the folder goes, and Undo works', (
    tester,
  ) async {
    await start(tester);
    await tester.runAsync(() async {
      final sync = NextcloudSync(
        nextcloudConfig(server.server),
      ).sync(Vault(Directory(trip.path)));
      final ended = sync.then<Object?>((_) => null, onError: (e) => e);
      await asked.future;
      final deleted = flow.removeVault(trip, quiet: true);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      answer.complete();
      expect(await deleted, isTrue);
      expect(await ended, isA<SyncCancelled>());

      expect(await Directory(trip.path).exists(), isFalse);
      final bin = VaultBin.of(registry);
      final back = await bin.putBack(registry, (await bin.list()).single);
      // And it syncs again.
      await NextcloudSync(
        nextcloudConfig(server.server),
      ).sync(Vault(Directory(back.path)));
      expect(File('${trip.path}/notes/n29.typ').existsSync(), isTrue);
    });
  });

  testWidgets('a page of an installed extension is not offered as the first '
      'page of a shared box', (tester) async {
    await start(tester);
    await tester.runAsync(() async {
      NoteRef page(String path) => NoteRef(
        id: path,
        path: path,
        title: 'Start',
        kind: 'note',
        outgoingLinks: const [],
      );
      const space = GroupSpace(
        id: 'trip-1',
        name: 'Trip',
        members: [GroupMember(id: 'ana', name: 'Ana')],
      );
      await createGroupSpace(trip.storage, space);
      await trip.storage.writeText('_system/modules/course.json', '{}');
      registry.activeId = trip.id;
      await flow.openVault(trip);
      expect(flow.groupVault, isTrue);
      expect(flow.firstPageItem(page('notes/plan.typ')), isNotNull);
      expect(flow.firstPageItem(page('projects/course/start.typ')), isNull);
    });
  });

  testWidgets('a sync that does not stop keeps the vault', (tester) async {
    await start(tester);
    await tester.runAsync(() async {
      final sync = NextcloudSync(
        nextcloudConfig(server.server),
      ).sync(Vault(Directory(trip.path)));
      final ended = sync.then<Object?>((_) => null, onError: (e) => e);
      await asked.future;
      flow.stopSyncWithin = const Duration(milliseconds: 100);
      expect(await flow.removeVault(trip, quiet: true), isFalse);
      expect(await Directory(trip.path).exists(), isTrue);
      expect(registry.entries, hasLength(2));
      expect(workspace.status, contains('A sync of this box is still'));
      answer.complete();
      await ended;
    });
  });

  testWidgets('the open vault stops its sync without calling it failed', (
    tester,
  ) async {
    await start(tester);
    await tester.runAsync(() async {
      await workspace.openVault(trip, storage: trip.storage);
      workspace.cloud = nextcloudConfig(server.server);
      final sync = workspace.syncNow();
      await asked.future;
      expect(workspace.syncWrites, isTrue);
      NextcloudSync.stopFor(trip.storage);
      addTearDown(() => NextcloudSync.allowAgain(trip.storage));
      answer.complete();
      expect(await sync, isFalse);
      expect(workspace.syncWrites, isFalse);
      expect(workspace.syncError, isNull);
      expect(await workspace.syncNow(), isFalse);
    });
  });
}
