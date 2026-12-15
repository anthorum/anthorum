import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tylog/github/mount_fetcher.dart';
import 'package:tylog/task_scheduler.dart';
import 'package:tylog/vault_registry.dart';
import 'package:tylog/vault_storage.dart';
import 'package:tylog/widgets/constants.dart';
import 'package:tylog/widgets/ds/app_tile.dart';
import 'package:tylog/widgets/settings/extensions_page.dart';
import 'package:tylog/workspace_controller.dart';
import 'package:tylog_core/tylog_core.dart' show Mount, MountSource;

import '../support/temp_dir.dart';
import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// Settings > Extensions against its FigCraft frame (EXT.4): a personal pack,
/// OpenLabTwin off, one GitHub source on one line (made-up repository).
Map<String, Object?> _spec(String frame, Brightness brightness) =>
    (jsonDecode(
              File(
                'design/figcraft/specs/${frame}_${brightness.name}.json',
              ).readAsStringSync(),
            )
            as Map)
        .cast<String, Object?>();

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('settings_extensions ${brightness.name} frame', (tester) async {
      // Tall: the page lists seven extensions before Sources (CX.2).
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
          hasOltSession: () async => false,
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
            theme: tyLogTheme(brightness),
            home: ExtensionsPage(
              workspace: workspace,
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
            (find.textContaining('2cfd2a0').evaluate().isEmpty ||
                find.text('Meu português').evaluate().isEmpty);
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      final result = compareScreen(
        tester,
        frameDigest(_spec('settings_extensions', brightness)),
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
