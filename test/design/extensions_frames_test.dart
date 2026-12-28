@Tags(['extension'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/github/mount_fetcher.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum/widgets/settings/extensions_browse_page.dart';
import 'package:anthorum/widgets/settings/extensions_page.dart';
import 'package:anthorum/widgets/settings_sheet.dart' show kSettingsRoute;
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        RegistryEntry,
        Mount,
        MountSource,
        mergeRegistries,
        parseExtensionRegistry,
        withAllBuiltins;

import '../support/scan_inspector.dart';
import '../support/temp_dir.dart';
import 'support/frame_digest.dart';
import 'support/frame_spec.dart';
import 'support/screen_compare.dart';

/// Lets real file I/O started in the fake zone finish, frame by frame.
Future<void> _settle(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
}

void main() {
  for (final (frame, only) in [
    ('settings_extensions', null),
    ('extension_settings', 'dev'),
  ]) {
    for (final brightness in Brightness.values) {
      testWidgets('$frame ${brightness.name} frame', (tester) async {
        // Tall: the list shows ten extensions and a pack (CX.2).
        tester.view.physicalSize = const Size(360, 1400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        late Directory root;
        late WorkspaceController workspace;
        await tester.runAsync(() async {
          root = await Directory.systemTemp.createTemp('extensions-frame');
          final storage = LocalVaultStorage(Directory('${root.path}/vault'));
          workspace = WorkspaceController(
            taskScheduler: TaskScheduler(),
            reconcileTasks: (_) async {},
            mountCacheDirectory: Directory('${root.path}/cache'),
            inspector: ScanInspector(),
            extensionInUse: (_) async => false,
          );
          await workspace.openVault(
            VaultEntry(id: 'test', name: 'Test', path: '${root.path}/vault'),
            storage: storage,
          );
          await storage.writeText(
            '_system/modules/my-portuguese.json',
            jsonEncode({
              'id': 'my-portuguese',
              'name': 'Meu português',
              'version': '1',
            }),
          );
          final mount = Mount(
            id: 'field-notes',
            name: 'owner/field-notes',
            source: MountSource(
              kind: 'github',
              repo: 'owner/field-notes',
              ref: 'main',
            ),
            push: false,
          );
          await workspace.addMount(mount);
          if (only != null) {
            await workspace.setExtensionEnabled(only, true);
          } else {
            // Two that show by what the vault holds, one switched off (SIM.4).
            for (final (id, header) in [
              ('kim', 'kind: "person", properties: ("parents": ("ana",))'),
              ('words', 'kind: "note", tags: ("flashcards",)'),
              ('moss', 'kind: "article"'),
            ]) {
              await workspace.vault!.saveNote(
                'notes/$id.typ',
                '#import "/_system/anthorum.typ" as anthorum\n'
                    '#show: anthorum.note.with(id: "$id", title: "$id", '
                    '$header)\n\n= $id\n',
              );
            }
            await workspace.setExtensionEnabled('research', false);
            await workspace.setExtensionEnabled('web', false);
            await workspace.refreshIndex(updateStatus: false, always: true);
          }
          final fetcher = await workspace.mountFetcher;
          final cache = Directory(
            '${fetcher.cache.path}/${mountCacheName(mount)}',
          );
          await cache.create(recursive: true);
          await File('${cache.path}/.tylog-mount.json').writeAsString(
            jsonEncode({
              'sha': '2cfd2a0e5b1c',
              // Local time, not today: the line reads '12 Dec 08:03' anywhere.
              'fetchedAt': '2025-12-12T08:03:00',
              'blobs': {},
            }),
          );
          await tester.pumpWidget(
            MaterialApp(
              theme: anthorumTheme(brightness),
              home: ExtensionsPage(
                workspace: workspace,
                only: only,
                onManagePacks: () async {},
                githubSignIn: (_) => const AppTile(
                  icon: Icons.account_circle_outlined,
                  title: 'Sign in with GitHub',
                ),
              ),
            ),
          );
        });
        // Packs and the source line load on their own: wait for both.
        for (
          var i = 0;
          i < 200 &&
              (only == null
                  ? find.text('Meu português').evaluate().isEmpty
                  : find.textContaining('2cfd2a0').evaluate().isEmpty);
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump();
        }
        final result = compareScreen(
          tester,
          frameDigest(frameSpec(frame, brightness)),
          brightness: brightness,
        );
        expect(result.ok, isTrue, reason: result.toString());
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() async {
          workspace.dispose();
          await deleteTempDir(root);
        });
      });
    }
  }

  for (final brightness in Brightness.values) {
    testWidgets('extensions_get_more ${brightness.name} frame', (tester) async {
      // Tall: the row is at the end of the list.
      tester.view.physicalSize = const Size(360, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: ExtensionsPage(workspace: null, onManagePacks: () async {}),
        ),
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('extensions-get-more')),
      );
      await tester.tap(find.byKey(const ValueKey('extensions-get-more')));
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(frameSpec('extensions_get_more', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
      await tester.pumpWidget(const SizedBox());
    });
  }

  final registry = withAllBuiltins(
    parseExtensionRegistry(File('registry/index.json').readAsStringSync()),
  );

  Future<(Directory, WorkspaceController)> openWorkspace(
    WidgetTester tester,
  ) async {
    late Directory root;
    late WorkspaceController workspace;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('extensions-browse');
      workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        reconcileTasks: (_) async {},
        extensionInUse: (_) async => false,
      );
      await workspace.openVault(
        VaultEntry(id: 'test', name: 'Test', path: '${root.path}/vault'),
        storage: LocalVaultStorage(Directory('${root.path}/vault')),
      );
    });
    return (root, workspace);
  }

  Future<void> closeWorkspace(
    WidgetTester tester,
    Directory root,
    WorkspaceController workspace,
  ) async {
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
  }

  testWidgets('Browse says when the market or a match is missing', (
    tester,
  ) async {
    final (root, workspace) = await openWorkspace(tester);
    Stream<List<RegistryEntry>> offline() async* {
      yield registry;
      throw const SocketException('no network');
    }

    await tester.pumpWidget(
      MaterialApp(
        home: ExtensionsBrowsePage(workspace: workspace, registry: offline()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text("The market can't be reached"), findsOneWidget);
    expect(find.text('Family tree'), findsOneWidget);
    expect(find.text('No matches'), findsNothing);
    await tester.enterText(find.byType(TextField), 'zzzz');
    await tester.pumpAndSettle();
    expect(find.text('No matches'), findsOneWidget);
    await closeWorkspace(tester, root, workspace);
  });

  for (final brightness in Brightness.values) {
    testWidgets('extensions_browse ${brightness.name} frame', (tester) async {
      tester.view.physicalSize = const Size(360, 1300);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (root, workspace) = await openWorkspace(tester);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: ExtensionsBrowsePage(
            workspace: workspace,
            registry: Stream.value(registry),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(frameSpec('extensions_browse', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
      await closeWorkspace(tester, root, workspace);
    });

    testWidgets('extension_detail ${brightness.name} frame', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (root, workspace) = await openWorkspace(tester);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: ExtensionDetailPage(
            entry: registry.firstWhere((e) => e.id == 'family'),
            workspace: workspace,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(frameSpec('extension_detail', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
      await closeWorkspace(tester, root, workspace);
    });
  }

  for (final brightness in Brightness.values) {
    testWidgets('extension_detail_off ${brightness.name} frame', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (root, workspace) = await openWorkspace(tester);
      await tester.runAsync(
        () => workspace.setExtensionEnabled('family', true),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: ExtensionDetailPage(
            entry: registry.firstWhere((e) => e.id == 'family'),
            workspace: workspace,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('extension-remove')));
      await _settle(
        tester,
        // The message comes once the settings file is written.
        () =>
            !workspace.enabledExtensions.value.contains('family') &&
            find.text('Undo').evaluate().isNotEmpty,
      );
      // First frame of the message, then its way in.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(workspace.enabledExtensions.value, isNot(contains('family')));
      final result = compareScreen(
        tester,
        frameDigest(frameSpec('extension_detail_off', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
      await tester.tap(find.text('Undo'));
      await _settle(
        tester,
        () => workspace.enabledExtensions.value.contains('family'),
      );
      await tester.pumpAndSettle();
      expect(workspace.enabledExtensions.value, contains('family'));
      await tester.pump(const Duration(seconds: 5));
      await closeWorkspace(tester, root, workspace);
    });
  }

  testWidgets('Browse lists a market vault first and opens it', (tester) async {
    tester.view.physicalSize = const Size(360, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (root, workspace) = await openWorkspace(tester);
    final market = parseExtensionRegistry(
      jsonEncode({
        'schema': 1,
        'entries': [
          {
            'id': 'made-up-tutorial',
            'kind': 'vault',
            'name': 'Made-up tutorial',
            'category': 'Start here',
            'repo': 'owner/market',
            'tag': 'made-up-tutorial-1.0.0',
            'version': '1.0.0',
            'sha256': 'a' * 64,
          },
        ],
      }),
    );
    final opened = <String>[];
    final pages = _Pages();
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [pages],
        home: ExtensionsBrowsePage(
          workspace: workspace,
          registry: Stream.value(mergeRegistries(registry, market)),
          onInstallPack: (entry) async => opened.add(entry.id),
        ),
      ),
    );
    await tester.pumpAndSettle();
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('Made-up tutorial'), lessThan(top('Family tree')));
    expect(top('Family tree'), lessThan(top('OpenLabTwin')));
    await tester.tap(find.text('Made-up tutorial'));
    await tester.pumpAndSettle();
    expect(find.text('owner/market · 1.0.0'), findsOneWidget);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(opened, ['made-up-tutorial']);
    // The app closes every page whose name starts so; one without a name
    // stayed on top of the vault it had just opened (0.49.0).
    expect(pages.names, ['/', startsWith(kSettingsRoute)]);
    await closeWorkspace(tester, root, workspace);
  });

  testWidgets('a page of an extension is part of Settings', (tester) async {
    tester.view.physicalSize = const Size(360, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (root, workspace) = await openWorkspace(tester);
    final pages = _Pages();
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [pages],
        home: ExtensionsPage(workspace: workspace),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('extensions-family')));
    await tester.pumpAndSettle();
    expect(pages.names, ['/', startsWith(kSettingsRoute)]);
    await closeWorkspace(tester, root, workspace);
  });

  testWidgets('Browse searches; Install switches a built-in on', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (root, workspace) = await openWorkspace(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: ExtensionsBrowsePage(
          workspace: workspace,
          registry: Stream.value(registry),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'loans');
    await tester.pumpAndSettle();
    expect(find.text('OpenLabTwin'), findsOneWidget);
    expect(find.text('Family tree'), findsNothing);
    await tester.tap(find.text('OpenLabTwin'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('extension-install')));
      // Saving goes to disk: wait for the result, not for a fixed time.
      for (
        var i = 0;
        i < 100 && !workspace.enabledExtensions.value.contains('olt');
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    await tester.pumpAndSettle();
    expect(workspace.enabledExtensions.value, contains('olt'));
    expect(find.text('Switch off'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Installed'), findsOneWidget);
    await closeWorkspace(tester, root, workspace);
  });
}

class _Pages extends NavigatorObserver {
  final names = <String?>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      names.add(route.settings.name);
}
