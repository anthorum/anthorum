// The full suite runs these beside ~2400 other tests; 30 s (the package:test
// default) timed out under load while each test passes alone in seconds.
@Timeout(Duration(seconds: 120))
@Tags(['extension'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/github_client.dart';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show Mount, MountSource, InstalledModule;
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/widgets/settings/extensions_page.dart';
import 'package:anthorum/workspace_controller.dart';

import '../support/scan_inspector.dart';
import '../support/settle.dart';
import '../support/temp_dir.dart';

class _GitHub extends GitHubClient {
  _GitHub({this.pushAllowed = false});
  final bool pushAllowed;
  int pushes = 0;
  int releaseChecks = 0;
  int permissionChecks = 0;
  bool offline = false;
  @override
  Future<({String tag, List<({String name, String url})> assets})>
  latestRelease(String repo) async {
    releaseChecks++;
    if (offline) throw const SocketException('offline');
    return (tag: '1.0.0', assets: <({String name, String url})>[]);
  }

  @override
  Future<Map<String, dynamic>> repoPermissions(String repo) async {
    permissionChecks++;
    if (offline) throw const SocketException('offline');
    return {'push': pushAllowed};
  }

  @override
  Future<String> putContent(
    String repo,
    String path,
    List<int> bytes,
    String message, {
    String? sha,
    required String branch,
  }) async {
    pushes++;
    return 'newsha';
  }

  @override
  Future<String> defaultBranch(String repo) async =>
      offline ? throw const SocketException('offline') : 'main';
  @override
  Future<String> commitSha(String repo, String ref) async => '123456789';
  @override
  Future<Uint8List> downloadZipball(String repo, String ref) async =>
      Uint8List.fromList(
        ZipEncoder().encode(
          Archive()
            ..addFile(ArchiveFile.string('root/typst/lesson.typ', '= Lesson')),
        ),
      );
}

/// Waits until the page's running action has ended. The index and the warning
/// change before a refresh ends, and a tap on a busy page is dropped.
Future<void> _waitIdle(WidgetTester tester, String tooltip) async {
  final button = find.byWidgetPredicate(
    (widget) => widget is IconButton && widget.tooltip == tooltip,
  );
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  await tester.pump();
  while (tester.widget<IconButton>(button).onPressed == null) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('$tooltip stayed busy');
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
}

void main() {
  FlutterSecureStorage.setMockInitialValues({'github_token': 'test-token'});

  testWidgets('shows a persisted pack update and opens its installer', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late Directory root;
    late WorkspaceController workspace;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('pack-extension');
      final storage = LocalVaultStorage(Directory('${root.path}/vault'));
      workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      await workspace.openVault(
        VaultEntry(id: 'test', name: 'Test', path: '${root.path}/vault'),
        storage: storage,
      );
      expect(workspace.vault, isNotNull, reason: workspace.status);
      await storage.writeText(
        '_system/modules/course.json',
        jsonEncode({
          'name': 'A long research methods course pack',
          'version': '1.0.0',
          'source': {'github': 'owner/repo'},
          'updateAvailableVersion': '2.0.0',
          'updateCheckedAt': DateTime.now().toIso8601String(),
        }),
      );
    });
    InstalledModule? selected;
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: ExtensionsPage(
            workspace: workspace,
            onUpdateModule: (module) async {
              selected = module;
            },
          ),
        ),
      );
    });
    // The pack is read from the vault in the background; under a loaded CI
    // runner 100 ms was not always enough, so wait for its row to be built.
    final update = find.byTooltip('Update to 2.0.0', skipOffstage: false);
    for (var i = 0; i < 200 && update.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    // Packs follow the built-in switches of this vault.
    await tester.ensureVisible(update);
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.text('A long research methods course pack')).width,
      greaterThan(200),
    );
    expect(find.textContaining('2.0.0 available'), findsOneWidget);
    await tester.tap(find.byTooltip('Update to 2.0.0'));
    expect(selected?.id, 'course');
    await tester.pumpWidget(const SizedBox());
    workspace.dispose();
    await tester.runAsync(() => deleteTempDir(root));
  });

  testWidgets(
    'lists a personal pack and switches OpenLabTwin on for the vault (EXT.1, '
    'EXT.3)',
    (tester) async {
      // Tall: seven extension switches sit above the Sources section.
      tester.view.physicalSize = const Size(360, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late Directory root;
      late WorkspaceController workspace;
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('personal-pack');
        final storage = LocalVaultStorage(Directory('${root.path}/vault'));
        workspace = WorkspaceController(
          taskScheduler: TaskScheduler(),
          inspector: ScanInspector(),
          reconcileTasks: (_) async {},
          extensionInUse: (_) async => false,
        );
        await workspace.openVault(
          VaultEntry(id: 'test', name: 'Test', path: '${root.path}/vault'),
          storage: storage,
        );
        // The record the Mac worker writes (tool/phrase_notes.py): no
        // GitHub source.
        await storage.writeText(
          '_system/modules/my-portuguese.json',
          jsonEncode({
            'id': 'my-portuguese',
            'name': 'Meu português',
            'version': '1',
            'unit': 'phrases',
          }),
        );
        await tester.pumpWidget(
          MaterialApp(home: ExtensionsPage(workspace: workspace)),
        );
      });
      await _pumpUntilText(tester, 'Meu português');
      expect(find.text('Meu português'), findsOneWidget);
      expect(find.text('Version 1 · personal'), findsOneWidget);
      expect(find.text('In this vault'), findsOneWidget);
      expect(find.text('Not used yet'), findsOneWidget);
      // OpenLabTwin starts off; its sign-in lives on its own page.
      expect(find.text('OpenLabTwin'), findsOneWidget);
      Switch oltSwitch() => tester.widget<Switch>(
        find.byKey(const ValueKey('extensions-olt-switch')),
      );
      expect(oltSwitch().value, isFalse);
      expect(find.byType(ExpansionTile), findsNothing);
      // Nothing of an extension's own sits at the bottom of the list.
      expect(find.text('Publish posts at once'), findsNothing);
      expect(find.text('Short commands'), findsNothing);
      expect(find.text('Sources'), findsNothing);

      await tester.runAsync(
        () => tester.tap(find.byKey(const ValueKey('extensions-olt-switch'))),
      );
      final settingsFile = File(
        '${root.path}/vault/_system/settings/extensions.json',
      );
      await settleUntil(
        tester,
        () =>
            oltSwitch().value &&
            settingsFile.existsSync() &&
            settingsFile.readAsStringSync().contains('"olt"'),
      );
      expect(workspace.enabledExtensions.value, {'olt'});
      expect(oltSwitch().value, isTrue);
      expect(find.byType(ExpansionTile), findsNothing);
      // The row opens OpenLabTwin's page, which holds its sign-in.
      await tester.tap(find.text('OpenLabTwin'));
      await tester.pumpAndSettle();
      expect(find.byType(ExpansionTile), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      final saved = await tester.runAsync(
        () => File(
          '${root.path}/vault/_system/settings/extensions.json',
        ).readAsString(),
      );
      expect(jsonDecode(saved!), {
        'enabled': {'olt': true},
      });
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        workspace.dispose();
        await deleteTempDir(root);
      });
    },
  );

  testWidgets('tapping the Off row on an extension page turns it on', (
    tester,
  ) async {
    late Directory root;
    late WorkspaceController workspace;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('extension-row');
      final storage = LocalVaultStorage(Directory('${root.path}/vault'));
      workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        extensionInUse: (_) async => false,
      );
      await workspace.openVault(
        VaultEntry(id: 'test', name: 'Test', path: '${root.path}/vault'),
        storage: storage,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ExtensionsPage(workspace: workspace, only: 'olt'),
        ),
      );
    });
    await _pumpUntilText(tester, 'Off');
    // A screen reader hears which switch this is.
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel(RegExp('^OpenLabTwin')), findsWidgets);
    semantics.dispose();
    expect(
      extensionErrorText(const FormatException('Enter owner/repo')),
      'Type the repository as owner/name, for example octocat/hello-world.',
    );
    // A parser's or Dart's own words are not for a person.
    for (final run in [() => jsonDecode('{"a":'), () => <int>[].first]) {
      try {
        run();
        fail('no error');
      } on TestFailure {
        rethrow;
      } catch (error) {
        final text = extensionErrorText(error);
        expect(text, isNot(contains('element')));
        expect(text, isNot(contains('end of input')));
      }
    }
    await tester.runAsync(() => tester.tap(find.text('Off')));
    await settleUntil(
      tester,
      () =>
          workspace.enabledExtensions.value.contains('olt') &&
          find.text('On').evaluate().isNotEmpty,
    );
    expect(workspace.enabledExtensions.value, {'olt'});
    expect(find.text('On'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
  });

  testWidgets('a device signed in to OpenLabTwin keeps it on (EXT.3)', (
    tester,
  ) async {
    late Directory root;
    late WorkspaceController workspace;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('olt-signed-in');
      workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        extensionInUse: (e) async => e.id == 'olt',
      );
      await workspace.openVault(
        VaultEntry(id: 'test', name: 'Test', path: '${root.path}/vault'),
        storage: LocalVaultStorage(Directory('${root.path}/vault')),
      );
    });
    await settleUntil(
      tester,
      () => workspace.enabledExtensions.value.contains('olt'),
    );
    expect(workspace.enabledExtensions.value, {'olt'});
    await tester.runAsync(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
  });

  testWidgets('shows GitHub mount source details on a phone', (tester) async {
    tester.view.physicalSize = const Size(360, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late Directory root;
    late WorkspaceController workspace;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('github-mount-details');
      workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        githubClientFactory: (_) => _GitHub(),
        mountCacheDirectory: Directory('${root.path}/cache'),
      );
      await workspace.openVault(
        VaultEntry(id: 'test', name: 'Test', path: '${root.path}/vault'),
        storage: LocalVaultStorage(Directory('${root.path}/vault')),
      );
      // Sources are Developer tools (CX.3).
      await workspace.setExtensionEnabled('dev', true);
      await workspace.setExtensionEnabled('news', true);
      await workspace.addMount(
        Mount(
          id: 'repo',
          name: 'Research materials',
          source: MountSource(
            kind: 'github',
            repo: 'owner/research-materials',
            ref: 'release/2026',
            subdir: 'course/notes',
          ),
          push: false,
        ),
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        home: ExtensionsPage(workspace: workspace, only: 'dev'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('owner/research-materials'), findsOneWidget);
    expect(find.textContaining('release/2026'), findsOneWidget);
    expect(find.textContaining('course/notes'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
  });

  testWidgets('checks each GitHub pack at most weekly even offline', (
    tester,
  ) async {
    late Directory root;
    late WorkspaceController workspace;
    final client = _GitHub()..offline = true;
    var now = DateTime(2026, 11, 4);
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('pack-weekly');
      final storage = LocalVaultStorage(Directory('${root.path}/vault'));
      workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        githubClientFactory: (_) => client,
        now: () => now,
      );
      await workspace.openVault(
        VaultEntry(id: 'test', name: 'Test', path: '${root.path}/vault'),
        storage: storage,
      );
      // Sources are Developer tools (CX.3).
      await workspace.setExtensionEnabled('dev', true);
      await workspace.setExtensionEnabled('news', true);
      expect(workspace.vault, isNotNull, reason: workspace.status);
      await storage.writeText(
        '_system/modules/course.json',
        jsonEncode({
          'version': '1.0.0',
          'source': {'github': 'owner/repo'},
          'updateAvailableVersion': '2.0.0',
        }),
      );
      await workspace.checkModuleUpdates(automatic: true);
      await workspace.checkModuleUpdates(automatic: true);
      expect(client.releaseChecks, 1);
      // The button asks however short ago the last check was.
      expect(await workspace.checkModuleUpdates(), isNotNull);
      expect(client.releaseChecks, 2);
      expect(
        (jsonDecode(await storage.readText('_system/modules/course.json'))
            as Map)['updateAvailableVersion'],
        '2.0.0',
      );
      now = now.add(const Duration(days: 7));
      client.offline = false;
      expect(await workspace.checkModuleUpdates(automatic: true), isNull);
      expect(client.releaseChecks, 3);
      expect(
        (jsonDecode(await storage.readText('_system/modules/course.json'))
            as Map)['updateAvailableVersion'],
        isNull,
      );
      workspace.dispose();
      await deleteTempDir(root);
    });
  });

  testWidgets('saving twice debounces a single outbox push', (tester) async {
    final delay = WorkspaceController.githubPushDelay;
    expect(delay, const Duration(seconds: 30));
    WorkspaceController.githubPushDelay = const Duration(seconds: 3);
    addTearDown(() => WorkspaceController.githubPushDelay = delay);
    late Directory root;
    late WorkspaceController workspace;
    final client = _GitHub(pushAllowed: true);
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('github-debounce');
      final vault = Directory('${root.path}/vault');
      final cache = Directory(
        '${root.path}/cache/a94a8fe5ccb1/repo-177930ea21',
      );
      await cache.create(recursive: true);
      await File('${cache.path}/note.typ').writeAsString('= Note');
      await File(
        '${cache.path}/.tylog-mount.json',
      ).writeAsString('{"blobs":{"note.typ":"old"}}');
      workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        githubClientFactory: (_) => client,
        mountCacheDirectory: Directory('${root.path}/cache'),
      );
      await workspace.openVault(
        VaultEntry(id: 'test', name: 'Test', path: vault.path),
        storage: LocalVaultStorage(vault),
      );
      // Sources are Developer tools (CX.3).
      await workspace.setExtensionEnabled('dev', true);
      await workspace.setExtensionEnabled('news', true);
      await workspace.addMount(
        Mount(
          id: 'repo',
          name: 'Repo',
          source: MountSource(kind: 'github', repo: 'owner/repo', ref: 'main'),
          push: true,
        ),
      );
      await workspace.mutateNote('ext/repo/note.typ', (text) => '$text first');
      await Future<void>.delayed(const Duration(seconds: 1));
      await workspace.mutateNote('ext/repo/note.typ', (text) => '$text second');
      await Future<void>.delayed(const Duration(milliseconds: 2400));
      // Later than the first edit alone would have waited.
      expect(client.pushes, 0);
    });
    Future<bool> sent() async =>
        (await (await workspace.githubOutbox).entriesFor('repo')).isEmpty;
    await settleUntilAsync(tester, sent);
    expect(await tester.runAsync(sent), isTrue);
    expect(client.pushes, 1);
    await tester.runAsync(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
  });

  testWidgets('GitHub editing permission, persisted toggle and Push now', (
    tester,
  ) async {
    late Directory root;
    late WorkspaceController workspace;
    late Directory cache;
    final client = _GitHub(pushAllowed: true);
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('github-push-page');
      final vault = Directory('${root.path}/vault');
      cache = Directory('${root.path}/cache/a94a8fe5ccb1/repo-177930ea21');
      await cache.create(recursive: true);
      await File('${cache.path}/note.typ').writeAsString('= Note');
      await File(
        '${cache.path}/.tylog-mount.json',
      ).writeAsString('{"blobs":{"note.typ":"old"}}');
      workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        githubClientFactory: (_) => client,
        mountCacheDirectory: Directory('${root.path}/cache'),
      );
      await workspace.openVault(
        VaultEntry(id: 'test', name: 'Test', path: vault.path),
        storage: LocalVaultStorage(vault),
      );
      // Sources are Developer tools (CX.3).
      await workspace.setExtensionEnabled('dev', true);
      await workspace.setExtensionEnabled('news', true);
      await workspace.addMount(
        Mount(
          id: 'repo',
          name: 'Repo',
          source: MountSource(kind: 'github', repo: 'owner/repo', ref: 'main'),
          push: false,
        ),
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        home: ExtensionsPage(workspace: workspace, only: 'dev'),
      ),
    );
    // Editing and Push now sit in the source's menu, not in rows of their
    // own (EXT.4).
    await tester.scrollUntilVisible(
      find.byTooltip('More for Repo'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    // The row's menu reads the permission it was answered.
    await settleUntil(tester, () => client.permissionChecks > 0);
    await tester.pump();
    await tester.tap(find.byTooltip('More for Repo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final allowEditing = find.widgetWithText(
      CheckedPopupMenuItem<String>,
      'Allow editing (push to GitHub)',
    );
    expect(
      tester.widget<CheckedPopupMenuItem<String>>(allowEditing).enabled,
      isTrue,
    );
    // Close the menu and pick the item in real time: the toggle writes the
    // mounts and rescans, which fake time does not move.
    await tester.tapAt(const Offset(4, 4));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final menu = tester.widget<PopupMenuButton<String>>(
      find.byType(PopupMenuButton<String>),
    );
    await tester.runAsync(() async {
      menu.onSelected!('edit');
      while (!workspace.mounts.single.push) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final json =
          jsonDecode(
                await File(
                  '${root.path}/vault/_system/settings/mounts.json',
                ).readAsString(),
              )
              as List;
      expect(json.single['push'], true);
      // An automatic refresh replaces the cache with the remote tree and
      // keeps only files that already have an outbox entry; real edits take
      // the same mount lock. Let it finish, then edit (the CI1 race).
      await workspace.refreshMount(workspace.mounts.single);
      await File('${cache.path}/note.typ').writeAsString('= Edited');
      await (await workspace.githubOutbox).enqueue(
        mountId: 'repo',
        path: 'note.typ',
        baseSha: 'old',
        message: 'edit',
        device: 'test',
      );
    });
    // The toggle keeps the page busy until its rescan ends, so the menu stays
    // disabled until then; tapping earlier hung slow Linux CI (CI1).
    await _waitIdle(tester, 'Refresh Repo');
    await tester.scrollUntilVisible(
      find.byTooltip('More for Repo'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    await tester.tap(find.byTooltip('More for Repo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final pushNow = find.widgetWithText(PopupMenuItem<String>, 'Push now');
    expect(tester.widget<PopupMenuItem<String>>(pushNow).enabled, isTrue);
    await tester.tapAt(const Offset(4, 4));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(() async {
      tester
          .widget<PopupMenuButton<String>>(find.byType(PopupMenuButton<String>))
          .onSelected!('push');
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      while ((client.pushes == 0 ||
              (await (await workspace.githubOutbox).entriesFor(
                'repo',
              )).isNotEmpty) &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump();
    expect(client.pushes, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
  }, timeout: const Timeout(Duration(seconds: 120)));

  testWidgets('GitHub editing switch is disabled without permission', (
    tester,
  ) async {
    late Directory root;
    late WorkspaceController workspace;
    final client = _GitHub();
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('github-permission');
      final vault = Directory('${root.path}/vault');
      workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        githubClientFactory: (_) => client,
        mountCacheDirectory: Directory('${root.path}/cache'),
      );
      await workspace.openVault(
        VaultEntry(id: 'test', name: 'Test', path: vault.path),
        storage: LocalVaultStorage(vault),
      );
      // Sources are Developer tools (CX.3).
      await workspace.setExtensionEnabled('dev', true);
      await workspace.setExtensionEnabled('news', true);
      await workspace.addMount(
        Mount(
          id: 'repo',
          name: 'Repo',
          source: MountSource(kind: 'github', repo: 'owner/repo', ref: 'main'),
          push: false,
        ),
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        home: ExtensionsPage(workspace: workspace, only: 'dev'),
      ),
    );
    await tester.scrollUntilVisible(
      find.byTooltip('More for Repo'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    // Disabled before the answer too: wait for the answer itself.
    await settleUntil(tester, () => client.permissionChecks > 0);
    await tester.pump();
    await tester.tap(find.byTooltip('More for Repo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      tester
          .widget<CheckedPopupMenuItem<String>>(
            find.widgetWithText(
              CheckedPopupMenuItem<String>,
              'Allow editing (push to GitHub)',
            ),
          )
          .enabled,
      isFalse,
    );
    expect(
      tester
          .widget<PopupMenuItem<String>>(
            find.widgetWithText(PopupMenuItem<String>, 'Push now'),
          )
          .enabled,
      isFalse,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
  }, timeout: const Timeout(Duration(seconds: 120)));
  testWidgets('a permission that failed offline is asked again', (
    tester,
  ) async {
    late Directory root;
    late WorkspaceController workspace;
    final client = _GitHub(pushAllowed: true)..offline = true;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('github-permission');
      final vault = Directory('${root.path}/vault');
      workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        githubClientFactory: (_) => client,
        mountCacheDirectory: Directory('${root.path}/cache'),
      );
      await workspace.openVault(
        VaultEntry(id: 'test', name: 'Test', path: vault.path),
        storage: LocalVaultStorage(vault),
      );
      // Sources are Developer tools (CX.3).
      await workspace.setExtensionEnabled('dev', true);
      await workspace.setExtensionEnabled('news', true);
      await workspace.addMount(
        Mount(
          id: 'repo',
          name: 'Repo',
          source: MountSource(kind: 'github', repo: 'owner/repo', ref: 'main'),
          push: false,
        ),
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        home: ExtensionsPage(workspace: workspace, only: 'dev'),
      ),
    );
    await tester.scrollUntilVisible(
      find.byTooltip('More for Repo'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await settleUntil(tester, () => client.permissionChecks > 0);
    final offlineChecks = client.permissionChecks;
    expect(offlineChecks, 1);
    client.offline = false;
    // Nothing touches the page: it asks by itself.
    await tester.pump(const Duration(seconds: 31));
    await settleUntil(tester, () => client.permissionChecks > offlineChecks);
    expect(client.permissionChecks, 2);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
  }, timeout: const Timeout(Duration(seconds: 120)));
  testWidgets('mounts and reads a versioned bot vault without changing it', (
    tester,
  ) async {
    // Room for the built-in switches above the mounts (News desk).
    tester.view.physicalSize = const Size(2400, 3000);
    addTearDown(tester.view.reset);
    late Directory root;
    late Directory bot;
    late WorkspaceController workspace;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('bot-vault');
      bot = await Directory('${root.path}/Bot').create();
      await File('${bot.path}/bot-vault.json').writeAsString('{"schema":1}');
      await File(
        '${bot.path}/item.typ',
      ).writeAsString('= Bot item\nOriginal text');
      final vault = Directory('${root.path}/vault');
      workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      await workspace.openVault(
        VaultEntry(id: 'test', name: 'Test', path: vault.path),
        storage: LocalVaultStorage(vault),
      );
      // Sources are Developer tools (CX.3).
      await workspace.setExtensionEnabled('dev', true);
      await workspace.setExtensionEnabled('news', true);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: ExtensionsPage(
          only: 'news',
          workspace: workspace,
          pickDirectory: () async => bot.path,
        ),
      ),
    );
    await tester.runAsync(() async {
      await tester.tap(find.text('Add bot vault'));
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (workspace.index?.notesByPath['ext/bot/item.typ'] == null) {
        if (DateTime.now().isAfter(deadline)) {
          throw TimeoutException('bot item not indexed');
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    // A tap on a busy page is dropped.
    await _waitIdle(tester, 'Refresh Bot');
    expect(workspace.mounts.single.push, isFalse);
    await tester.runAsync(() => tester.tap(find.text('Bot')));
    await _pumpUntilText(tester, 'item');
    expect(find.text('item'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.text('item'));
      await tester.pump();
    });
    await settleUntil(
      tester,
      () => find
          .byType(SelectableText)
          .evaluate()
          .any(
            (e) =>
                (e.widget as SelectableText).data?.contains('Original text') ??
                false,
          ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<SelectableText>(find.byType(SelectableText)).data,
      contains('Original text'),
    );
    expect(
      await tester.runAsync(() => File('${bot.path}/item.typ').readAsString()),
      '= Bot item\nOriginal text',
    );
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
  });

  testWidgets('reviews a bot draft and returns a decision', (tester) async {
    // Room for the built-in switches above the mounts (News desk).
    tester.view.physicalSize = const Size(2400, 3000);
    addTearDown(tester.view.reset);
    late Directory root;
    late Directory bot;
    late WorkspaceController workspace;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('review-bot');
      bot = await Directory('${root.path}/Bot').create();
      await File('${bot.path}/bot-vault.json').writeAsString('{"schema":1}');
      await Directory('${bot.path}/items').create();
      await File('${bot.path}/items/item-123.typ').writeAsString('= Draft');
      final vault = Directory('${root.path}/vault');
      workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      await workspace.openVault(
        VaultEntry(id: 'test', name: 'Test', path: vault.path),
        storage: LocalVaultStorage(vault),
      );
      // Sources are Developer tools (CX.3).
      await workspace.setExtensionEnabled('dev', true);
      await workspace.setExtensionEnabled('news', true);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: ExtensionsPage(
          only: 'news',
          workspace: workspace,
          pickDirectory: () async => bot.path,
        ),
      ),
    );
    await tester.runAsync(() async {
      await tester.tap(find.text('Add bot vault'));
      while (workspace.index?.notesByPath['ext/bot/items/item-123.typ'] ==
          null) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await _waitIdle(tester, 'Refresh Bot');
    await tester.runAsync(() => tester.tap(find.text('Bot')));
    await _pumpUntilText(tester, 'item-123');
    await tester.runAsync(
      () => File('${bot.path}/bot-vault.json').writeAsString('{"schema":2}'),
    );
    await tester.runAsync(() => tester.tap(find.text('item-123')));
    await settleUntil(
      tester,
      () => find.textContaining('needs newer Anthorum').evaluate().isNotEmpty,
    );
    expect(find.textContaining('needs newer Anthorum'), findsOneWidget);
    expect(find.text('Accept'), findsNothing);
    await tester.tap(find.text('Close').last);
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => File('${bot.path}/bot-vault.json').writeAsString('{"schema":1}'),
    );
    await tester.runAsync(() async {
      await tester.tap(find.text('item-123'));
      await tester.pump();
    });
    await settleUntil(tester, () => find.text('Accept').evaluate().isNotEmpty);
    await tester.runAsync(() => tester.tap(find.text('Accept')));
    // The file exists (opened for append) before its line is written (Linux
    // CI, W45.18).
    final outbox = File('${bot.path}/outbox/decisions.jsonl');
    await settleUntil(
      tester,
      () => outbox.existsSync() && outbox.readAsStringSync().endsWith('\n'),
    );
    await tester.pumpAndSettle();
    final lines = await tester.runAsync(
      () => File('${bot.path}/outbox/decisions.jsonl').readAsLines(),
    );
    expect((jsonDecode(lines!.single) as Map)['action'], 'accepted');
    // The list refreshes after the outbox write; under -j 4 that is later.
    await settleUntil(
      tester,
      () =>
          find.text('item-123').evaluate().isEmpty &&
          find.text('No items found').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.text('item-123'), findsNothing);
    expect(find.text('No items found'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.text('Close').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bot'));
    });
    await settleUntil(
      tester,
      () => find.text('No items found').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.text('item-123'), findsNothing);
    expect(find.text('No items found'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      workspace.dispose();
      await Future<void>.delayed(const Duration(seconds: 1));
      await deleteTempDir(root);
    });
  });

  testWidgets('refreshes a compatible bot vault and rejects a newer schema', (
    tester,
  ) async {
    // Tall: seven extension switches sit above the Sources section.
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late Directory root;
    late Directory bot;
    late WorkspaceController workspace;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('refresh-bot');
      bot = await Directory('${root.path}/Bot').create();
      await File('${bot.path}/bot-vault.json').writeAsString('{"schema":1}');
      final vault = Directory('${root.path}/vault');
      workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      await workspace.openVault(
        VaultEntry(id: 'test', name: 'Test', path: vault.path),
        storage: LocalVaultStorage(vault),
      );
      // Sources are Developer tools (CX.3).
      await workspace.setExtensionEnabled('dev', true);
      await workspace.setExtensionEnabled('news', true);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: ExtensionsPage(
          only: 'news',
          workspace: workspace,
          pickDirectory: () async => bot.path,
        ),
      ),
    );
    await tester.runAsync(() async {
      await tester.tap(find.text('Add bot vault'));
      while (workspace.mounts.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await settleUntil(
      tester,
      () => find.byTooltip('Refresh Bot').evaluate().isNotEmpty,
    );
    await _waitIdle(tester, 'Refresh Bot');
    await tester.runAsync(
      () => File('${bot.path}/new.typ').writeAsString('= New item'),
    );
    await tester.runAsync(() async {
      await tester.scrollUntilVisible(
        find.byTooltip('Refresh Bot'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Refresh Bot'));
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (workspace.index?.notesByPath['ext/bot/new.typ'] == null) {
        if (DateTime.now().isAfter(deadline)) {
          throw TimeoutException('new bot item not indexed');
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await File('${bot.path}/bot-vault.json').writeAsString('{"schema":2}');
    });
    await _waitIdle(tester, 'Refresh Bot');
    await tester.runAsync(() async {
      await tester.scrollUntilVisible(
        find.byTooltip('Refresh Bot'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Refresh Bot'));
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (!(workspace.mountWarning ?? '').contains('needs newer Anthorum')) {
        if (DateTime.now().isAfter(deadline)) break;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await _waitIdle(tester, 'Refresh Bot');
    // The persistent warning row, not the transient status line: a
    // background re-index finishing later may overwrite `status`.
    expect(
      find.widgetWithText(ListTile, workspace.mountWarning!),
      findsOneWidget,
    );
    expect(workspace.mountWarning, contains('needs newer Anthorum'));
    expect(workspace.index?.notesByPath['ext/bot/new.typ'], isNull);
    await tester.runAsync(() async {
      await File('${bot.path}/bot-vault.json').writeAsString('{"schema":1}');
      await tester.scrollUntilVisible(
        find.byTooltip('Refresh Bot'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Refresh Bot'));
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (workspace.index?.notesByPath['ext/bot/new.typ'] == null) {
        if (DateTime.now().isAfter(deadline)) {
          throw TimeoutException('bot item not restored');
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
  });

  testWidgets('rejects a bot vault requiring a newer Anthorum', (tester) async {
    // Tall: seven extension switches sit above the Sources section.
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late Directory root;
    late WorkspaceController workspace;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('new-bot-vault');
      await File('${root.path}/bot-vault.json').writeAsString('{"schema":2}');
      final vault = Directory('${root.path}/vault');
      workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      await workspace.openVault(
        VaultEntry(id: 'test', name: 'Test', path: vault.path),
        storage: LocalVaultStorage(vault),
      );
      // Sources are Developer tools (CX.3).
      await workspace.setExtensionEnabled('dev', true);
      await workspace.setExtensionEnabled('news', true);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: ExtensionsPage(
          only: 'news',
          workspace: workspace,
          pickDirectory: () async => root.path,
        ),
      ),
    );
    await tester.runAsync(() => tester.tap(find.text('Add bot vault')));
    await settleUntil(
      tester,
      () => find.textContaining('needs newer Anthorum').evaluate().isNotEmpty,
    );
    expect(find.textContaining('needs newer Anthorum'), findsOneWidget);
    expect(workspace.mounts, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
  });

  testWidgets('adds and removes a folder, showing its indexed notes', (
    tester,
  ) async {
    // Room for the built-in switches above the mounts (News desk).
    tester.view.physicalSize = const Size(2400, 3000);
    addTearDown(tester.view.reset);
    late Directory root;
    late Directory external;
    late File settings;
    late WorkspaceController workspace;
    final pickerCalled = Completer<void>();
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('extensions-page');
      external = await Directory('${root.path}/Reference').create();
      await File('${external.path}/one.typ').writeAsString('= One');
      final vault = Directory('${root.path}/vault');
      settings = File('${vault.path}/_system/settings/mounts.json');
      workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      await workspace.openVault(
        VaultEntry(id: 'test', name: 'Test', path: vault.path),
        storage: LocalVaultStorage(vault),
      );
      // Sources are Developer tools (CX.3).
      await workspace.setExtensionEnabled('dev', true);
      await workspace.setExtensionEnabled('news', true);
      await workspace.refreshIndex(always: true);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: ExtensionsPage(
          only: 'dev',
          workspace: workspace,
          pickDirectory: () async {
            if (!pickerCalled.isCompleted) pickerCalled.complete();
            return external.path;
          },
        ),
      ),
    );
    await tester.runAsync(() async {
      await tester.tap(find.text('Add folder'));
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (workspace.index?.notesByPath['ext/reference/one.typ'] == null) {
        if (DateTime.now().isAfter(deadline)) {
          throw TimeoutException('mounted note was not indexed');
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await settleUntil(
      tester,
      () => find.textContaining('1 pages').evaluate().isNotEmpty,
    );
    await _waitIdle(tester, 'Remove Reference');
    expect(pickerCalled.isCompleted, isTrue);
    expect(workspace.mounts, isNotEmpty);
    expect(find.text('Reference'), findsOneWidget);
    expect(find.textContaining('1 pages'), findsOneWidget);
    expect(
      (jsonDecode(await tester.runAsync(settings.readAsString) as String)
              as List)
          .single['id'],
      'reference',
    );
    await tester.runAsync(() => tester.tap(find.byTooltip('Remove Reference')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(() async {
      await tester.ensureVisible(find.text('Remove'));
      await tester.pump();
      await tester.tap(find.text('Remove'));
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (workspace.mounts.isNotEmpty ||
          workspace.index!.notesByPath.containsKey('ext/reference/one.typ')) {
        if (DateTime.now().isAfter(deadline)) {
          throw TimeoutException('mounted note was not removed');
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pump();
    expect(workspace.mounts, isEmpty);
    await tester.pump();
    expect(
      jsonDecode(await tester.runAsync(settings.readAsString) as String),
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
  }, timeout: const Timeout(Duration(seconds: 120)));
  testWidgets('adds a GitHub repository to mounts settings', (tester) async {
    late Directory root;
    late WorkspaceController workspace;
    final client = _GitHub();
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('github-page');
      final vault = Directory('${root.path}/vault');
      workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        githubClientFactory: (_) => client,
        mountCacheDirectory: Directory('${root.path}/cache'),
      );
      await workspace.openVault(
        VaultEntry(id: 'test', name: 'Test', path: vault.path),
        storage: LocalVaultStorage(vault),
      );
      // Sources are Developer tools (CX.3).
      await workspace.setExtensionEnabled('dev', true);
      await workspace.setExtensionEnabled('news', true);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: ExtensionsPage(workspace: workspace, only: 'dev'),
      ),
    );
    await tester.scrollUntilVisible(
      find.text('Add GitHub repo'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    await tester.runAsync(() => tester.tap(find.text('Add GitHub repo')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField).at(2), 'typst');
    // Not an address, then no network: the dialog stays with what was typed.
    await tester.enterText(find.byType(TextField).at(0), 'repo');
    await tester.tap(find.text('Add'));
    await tester.pump();
    expect(find.textContaining('as owner/name'), findsOneWidget);
    client.offline = true;
    await tester.enterText(find.byType(TextField).at(0), 'owner/repo');
    await tester.runAsync(() => tester.tap(find.text('Add')));
    await settleUntil(
      tester,
      () => find.textContaining('Could not reach').evaluate().isNotEmpty,
    );
    expect(find.text('typst'), findsOneWidget);
    client.offline = false;
    await tester.runAsync(() async {
      await tester.tap(find.text('Add'));
      final file = File('${root.path}/vault/_system/settings/mounts.json');
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (!await file.exists() ||
          workspace.index?.notesByPath['ext/owner-repo/lesson.typ'] == null) {
        if (DateTime.now().isAfter(deadline)) {
          throw TimeoutException('GitHub mount not indexed');
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final source =
          (jsonDecode(await file.readAsString()) as List).single['source'];
      expect(source['repo'], 'owner/repo');
      expect(source['ref'], 'main');
      expect(source['subdir'], 'typst');
    });
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('a new source gets an id of its own', () {
    Mount taken(String id) => Mount(
      id: id,
      name: id,
      source: MountSource(kind: 'folder'),
      push: false,
    );
    expect(mountIdFor('My Notes!', const []), 'my-notes');
    expect(mountIdFor('My Notes', [taken('my-notes')]), 'my-notes-2');
    expect(mountIdFor('???', const []), 'extension');
    expect(mountIdFor('${'a' * 34}-bcd', const []), 'a' * 34);
  });
}

/// Bot vault items load asynchronously; slower CI runners need more than one
/// settle before the list shows them.
Future<void> _pumpUntilText(WidgetTester tester, String text) async {
  for (var i = 0; i < 200 && find.text(text).evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }
}
